use std::{
    collections::HashMap,
    env,
    net::SocketAddr,
    sync::{Arc, Mutex},
};

use argon2::{
    Argon2,
    password_hash::{PasswordVerifier, phc::PasswordHash},
};
use axum::{
    Router,
    body::{Body, to_bytes},
    extract::connect_info::MockConnectInfo,
    http::{Request, StatusCode, header},
};
use pos_application::owner_enrollment::{EnrollmentError, OwnerEnrollment, VerificationMail};
use pos_infrastructure::owner_enrollment::PgEnrollment;
use serde_json::{Value, json};
use sqlx::postgres::PgPoolOptions;
use tower::ServiceExt;

const REGISTER: &str = "/v1/auth/register";
const VERIFY: &str = "/v1/auth/verify-email";
const PASSWORD: &str = "synthetic passphrase for enrollment";

#[derive(Clone, Default)]
struct CaptureMail(Arc<Mutex<HashMap<String, String>>>);

impl CaptureMail {
    fn take(&self, email: &str) -> String {
        self.0
            .lock()
            .expect("lock verification messages")
            .remove(email)
            .expect("a synthetic verification message was delivered")
    }
}

impl VerificationMail for CaptureMail {
    async fn send_email_proof(&self, email: &str, code: &str) -> Result<(), EnrollmentError> {
        self.0
            .lock()
            .expect("lock verification messages")
            .insert(email.to_owned(), code.to_owned());
        Ok(())
    }
}

async fn post(app: &Router, peer: &str, path: &str, payload: Value) -> (StatusCode, Value) {
    let peer = peer.parse::<SocketAddr>().expect("parse test peer");
    let response = app
        .clone()
        .layer(MockConnectInfo(peer))
        .oneshot(
            Request::post(path)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(payload.to_string()))
                .expect("build test request"),
        )
        .await
        .expect("execute auth route");

    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    if response.status() == StatusCode::TOO_MANY_REQUESTS {
        assert_eq!(response.headers()[header::RETRY_AFTER], "900");
    }
    let status = response.status();
    let body = to_bytes(response.into_body(), 16_384)
        .await
        .expect("read response");
    let envelope: Value = serde_json::from_slice(&body).expect("decode envelope");
    assert!(uuid::Uuid::parse_str(envelope["request_id"].as_str().unwrap()).is_ok());
    (status, envelope)
}

#[tokio::test]
#[ignore = "requires two disposable PostgreSQL logins provisioned by core02_enrollment_postgres.py"]
async fn owner_email_proof_is_expiring_one_time_and_never_grants_a_session() {
    let admin_url = env::var("CORE02_ADMIN_DSN").expect("disposable admin DSN is required");
    let enrollment_url =
        env::var("CORE02_ENROLLMENT_DSN").expect("scoped enrollment DSN is required");
    let admin = PgPoolOptions::new()
        .max_connections(2)
        .connect(&admin_url)
        .await
        .expect("connect to the disposable database");

    assert!(PgEnrollment::connect(&admin_url).await.is_err());
    let scoped = PgEnrollment::connect(&enrollment_url)
        .await
        .expect("connect with least-privilege enrollment login");
    let scoped_db = PgPoolOptions::new()
        .connect(&enrollment_url)
        .await
        .expect("connect for role checks");
    for table in [
        "pos.owner_credentials",
        "pos.device_sessions",
        "pos.tickets",
    ] {
        let can_read: bool =
            sqlx::query_scalar("SELECT has_any_column_privilege(current_user, $1, 'SELECT')")
                .bind(table)
                .fetch_one(&scoped_db)
                .await
                .expect("check scoped PostgreSQL grants");
        assert!(!can_read, "owner enrollment may not read {table}");
    }

    let capture = CaptureMail::default();
    let app = pos_api::owner_enrollment::routes(OwnerEnrollment::new(scoped, capture.clone()));
    let peer = "192.0.2.10:40001";
    let (status, response) =
        post(&app, peer, REGISTER, json!({"email":" Owner@Example.com "})).await;
    assert_eq!(status, StatusCode::ACCEPTED);
    assert_eq!(response["data"], json!({"status":"verification_required"}));
    let code = capture.take("Owner@Example.com");
    assert!(!response.to_string().contains(&code));
    let stored_length: i32 = sqlx::query_scalar(
        "SELECT octet_length(proof_hash) FROM pos_private.owner_email_proofs
         WHERE normalized_email = 'owner@example.com'",
    )
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(stored_length, 32);
    let before: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.users")
        .fetch_one(&admin)
        .await
        .unwrap();
    assert_eq!(before, 0, "an account needs email proof");

    let (status, _) = post(&app, peer, VERIFY, json!({"code":code, "password":"short"})).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let command = json!({"code":code, "password":PASSWORD});
    let (first, second) = tokio::join!(
        post(&app, peer, VERIFY, command.clone()),
        post(&app, peer, VERIFY, command.clone()),
    );
    let (accepted, rejected) = if first.0 == StatusCode::OK {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(accepted.0, StatusCode::OK);
    assert_eq!(accepted.1["data"], json!({"status":"email_verified"}));
    assert_eq!(rejected.0, StatusCode::BAD_REQUEST);
    assert_eq!(rejected.1["error"]["code"], "INVALID_VERIFICATION");

    let (verifier, version): (String, i64) = sqlx::query_as(
        "SELECT password_verifier, credential_version
         FROM pos.owner_credentials JOIN pos.users ON users.id = user_id
         WHERE normalized_email = 'owner@example.com'",
    )
    .fetch_one(&admin)
    .await
    .unwrap();
    assert!(verifier.starts_with("$argon2id$"));
    assert_eq!(version, 1);
    let delivery_email: String =
        sqlx::query_scalar("SELECT delivery_email FROM pos_private.verified_owner_emails")
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(delivery_email, "Owner@Example.com");
    assert!(
        Argon2::default()
            .verify_password(PASSWORD.as_bytes(), &PasswordHash::new(&verifier).unwrap())
            .is_ok()
    );

    let (status, result) = post(&app, peer, REGISTER, json!({"email":"owner@example.com"})).await;
    assert_eq!(status, StatusCode::ACCEPTED);
    assert_eq!(result["data"], response["data"]);
    let again = capture.take("owner@example.com");
    assert!(code != again, "each email proof must be distinct");
    assert_eq!(
        post(
            &app,
            peer,
            VERIFY,
            json!({"code":again, "password":"a different valid test password"})
        )
        .await
        .0,
        StatusCode::BAD_REQUEST
    );
    let current: String = sqlx::query_scalar("SELECT password_verifier FROM pos.owner_credentials")
        .fetch_one(&admin)
        .await
        .unwrap();
    assert_eq!(current, verifier);

    let email = "expired@example.com";
    assert_eq!(
        post(&app, peer, REGISTER, json!({"email":email})).await.0,
        StatusCode::ACCEPTED
    );
    let expired = capture.take(email);
    sqlx::query(
        "UPDATE pos_private.owner_email_proofs SET expires_at = now() - INTERVAL '1 second'
         WHERE normalized_email = $1",
    )
    .bind(email)
    .execute(&admin)
    .await
    .unwrap();
    assert_eq!(
        post(
            &app,
            peer,
            VERIFY,
            json!({"code":expired, "password":PASSWORD})
        )
        .await
        .0,
        StatusCode::BAD_REQUEST
    );

    for _ in 0..5 {
        assert_eq!(
            post(
                &app,
                peer,
                REGISTER,
                json!({"email":"throttled@example.com"})
            )
            .await
            .0,
            StatusCode::ACCEPTED
        );
    }
    assert_eq!(
        post(
            &app,
            "192.0.2.11:40002",
            REGISTER,
            json!({"email":"throttled@example.com"})
        )
        .await
        .0,
        StatusCode::TOO_MANY_REQUESTS
    );

    let limited_peer = "192.0.2.12:43001";
    for count in 0..30 {
        let email = format!("peer-limit-{count}@example.com");
        assert_eq!(
            post(&app, limited_peer, REGISTER, json!({"email":email}))
                .await
                .0,
            StatusCode::ACCEPTED
        );
    }
    assert_eq!(
        post(
            &app,
            limited_peer,
            REGISTER,
            json!({"email":"peer-limit-final@example.com"})
        )
        .await
        .0,
        StatusCode::TOO_MANY_REQUESTS
    );

    let identities: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.users")
        .fetch_one(&admin)
        .await
        .unwrap();
    let memberships: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.memberships")
        .fetch_one(&admin)
        .await
        .unwrap();
    let device_sessions: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.device_sessions")
        .fetch_one(&admin)
        .await
        .unwrap();
    assert_eq!((identities, memberships, device_sessions), (1, 0, 0));
}
