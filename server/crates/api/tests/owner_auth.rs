use std::{
    env,
    sync::{Arc, Mutex},
};

use argon2::{Argon2, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    extract::connect_info::MockConnectInfo,
    http::{HeaderMap, Method, Request, StatusCode, header},
};
use pos_application::{
    authentication::Result,
    owner_factors::{OwnerFactors, PasskeySetupMail},
};
use pos_infrastructure::{device_auth::PgDeviceAuth, owner_auth::PgOwnerAuth};
use serde_json::{Value, json};
use sqlx::PgPool;
use tower::ServiceExt;
use uuid::Uuid;
use webauthn_authenticator_rs::{WebauthnAuthenticator, softpasskey::SoftPasskey};
use webauthn_rs::prelude::Url;

const ORIGIN: &str = "https://pos.example.test";
const OTHER_ORIGIN: &str = "https://branch.pos.example.test";
const EMAIL: &str = "passkey-owner@example.test";
const PASSWORD: &str = "a synthetic owner login passphrase";
const LOGIN: &str = "/v1/auth/login";
const ENROLL_START: &str = "/v1/auth/mfa/enroll/start";
const ENROLL_FINISH: &str = "/v1/auth/mfa/enroll/complete";
const VERIFY: &str = "/v1/auth/mfa/verify";
const LOGOUT: &str = "/v1/auth/logout";
const ME: &str = "/v1/me";

#[derive(Clone, Default)]
struct Mail(Arc<Mutex<Option<String>>>);

impl PasskeySetupMail for Mail {
    async fn send_setup_code(&self, address: &str, code: &str) -> Result<()> {
        assert_eq!(address, EMAIL);
        self.0.lock().unwrap().replace(code.to_owned());
        Ok(())
    }
}

struct Reply {
    status: StatusCode,
    headers: HeaderMap,
    body: Value,
}

async fn send(
    app: &Router,
    method: Method,
    path: &str,
    origin: Option<&str>,
    cookie: Option<&str>,
    payload: Value,
) -> Reply {
    let mut builder = Request::builder()
        .method(method)
        .uri(path)
        .header(header::CONTENT_TYPE, "application/json");
    if let Some(origin) = origin {
        builder = builder.header(header::ORIGIN, origin);
    }
    if let Some(cookie) = cookie {
        builder = builder.header(header::COOKIE, cookie);
    }
    let reply = app
        .clone()
        .layer(MockConnectInfo(
            "192.0.2.42:42000".parse::<std::net::SocketAddr>().unwrap(),
        ))
        .oneshot(builder.body(Body::from(payload.to_string())).unwrap())
        .await
        .unwrap();
    let (parts, body) = reply.into_parts();
    assert_eq!(parts.headers[header::CACHE_CONTROL], "no-store");
    let body: Value = serde_json::from_slice(&to_bytes(body, 16_384).await.unwrap()).unwrap();
    assert!(Uuid::parse_str(body["request_id"].as_str().unwrap()).is_ok());
    Reply {
        status: parts.status,
        headers: parts.headers,
        body,
    }
}

async fn post(app: &Router, path: &str, payload: Value) -> Reply {
    send(app, Method::POST, path, Some(ORIGIN), None, payload).await
}

async fn password(app: &Router) -> Reply {
    post(app, LOGIN, json!({"email": EMAIL, "password": PASSWORD})).await
}

async fn seed_owner(admin: &PgPool) -> Uuid {
    let user_id = Uuid::new_v4();
    let verifier = Argon2::default()
        .hash_password(PASSWORD.as_bytes())
        .unwrap()
        .to_string();
    sqlx::query("INSERT INTO pos.users (id, normalized_email, status) VALUES ($1, $2, 'ACTIVE')")
        .bind(user_id)
        .bind(EMAIL)
        .execute(admin)
        .await
        .unwrap();
    sqlx::query("INSERT INTO pos.owner_credentials (user_id, password_verifier) VALUES ($1, $2)")
        .bind(user_id)
        .bind(verifier)
        .execute(admin)
        .await
        .unwrap();
    sqlx::query(
        "INSERT INTO pos_private.verified_owner_emails (user_id, delivery_email) VALUES ($1, $2)",
    )
    .bind(user_id)
    .bind(EMAIL)
    .execute(admin)
    .await
    .unwrap();
    user_id
}

#[tokio::test]
#[ignore = "requires disposable real PostgreSQL roles from core02_enrollment_postgres.py"]
async fn passkey_requires_mail_then_user_verification_and_issues_only_a_web_cookie() {
    let admin_url = env::var("CORE02_ADMIN_DSN").unwrap();
    let owner_url = env::var("CORE02_OWNER_DSN").unwrap();
    let admin = PgPool::connect(&admin_url).await.unwrap();
    let account = seed_owner(&admin).await;
    let factors = OwnerFactors::new(ORIGIN).unwrap();
    assert!(
        PgOwnerAuth::connect(&admin_url, factors.clone())
            .await
            .is_err()
    );
    let owner = PgOwnerAuth::connect(&owner_url, factors).await.unwrap();
    let restricted = PgPool::connect(&owner_url).await.unwrap();
    assert!(
        sqlx::query("SELECT id FROM pos.tickets")
            .execute(&restricted)
            .await
            .is_err()
    );
    assert!(
        sqlx::query("UPDATE pos.owner_credentials SET password_verifier = NULL")
            .execute(&restricted)
            .await
            .is_err()
    );
    let mail = Mail::default();
    let device = PgDeviceAuth::connect(&env::var("CORE02_DEVICE_DSN").unwrap(), [12; 32])
        .await
        .unwrap();
    let app = pos_api::owner_auth::routes(owner.clone(), mail.clone())
        .merge(pos_api::device_auth::native_routes(device.clone()))
        .merge(pos_api::owner_auth::sessions(Some(device), Some(owner)));

    let login_input = json!({"email": EMAIL, "password": PASSWORD});
    for origin in [None, Some(OTHER_ORIGIN)] {
        let reply = send(&app, Method::POST, LOGIN, origin, None, login_input.clone()).await;
        assert_eq!(reply.status, StatusCode::UNAUTHORIZED);
    }
    let wrong = post(
        &app,
        LOGIN,
        json!({"email": EMAIL, "password":"a wrong passphrase"}),
    )
    .await;
    let unknown = post(
        &app,
        LOGIN,
        json!({"email":"unknown@example.test", "password": PASSWORD}),
    )
    .await;
    assert_eq!(wrong.status, StatusCode::UNAUTHORIZED);
    assert_eq!(unknown.status, wrong.status);
    assert_eq!(unknown.body["error"], wrong.body["error"]);
    assert!(mail.0.lock().unwrap().is_none());

    let setup = password(&app).await;
    assert_eq!(setup.status, StatusCode::OK, "{}", setup.body);
    assert_eq!(setup.body["data"]["status"], "passkey_setup_required");
    assert!(!setup.headers.contains_key(header::SET_COOKIE));
    let code = mail.0.lock().unwrap().take().unwrap();
    assert!(!setup.body.to_string().contains(&code));
    let login = &setup.body["data"]["login"];
    let wrong_code = post(&app, ENROLL_START, json!({"login":login,"code":"bad"})).await;
    assert_eq!(wrong_code.status, StatusCode::UNAUTHORIZED);
    let start = json!({"login":login, "code":code});
    let (first, second) = tokio::join!(
        post(&app, ENROLL_START, start.clone()),
        post(&app, ENROLL_START, start)
    );
    let (accepted, replay) = if first.status == StatusCode::OK {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(accepted.status, StatusCode::OK, "{}", accepted.body);
    assert_eq!(replay.status, StatusCode::UNAUTHORIZED);
    let options = accepted.body["data"]["options"].clone();
    assert_eq!(
        options["publicKey"]["authenticatorSelection"]["userVerification"],
        "required"
    );
    let origin = Url::parse(ORIGIN).unwrap();
    let mut key = SoftPasskey::new(true);
    let credential = key
        .do_registration(origin.clone(), serde_json::from_value(options).unwrap())
        .unwrap();
    let enrollment =
        json!({"registration": accepted.body["data"]["registration"], "credential": credential});
    let complete = post(&app, ENROLL_FINISH, enrollment.clone()).await;
    assert_eq!(complete.status, StatusCode::OK, "{}", complete.body);
    assert_eq!(complete.body["data"]["status"], "passkey_enrolled");
    assert!(!complete.headers.contains_key(header::SET_COOKIE));
    assert_eq!(
        post(&app, ENROLL_FINISH, enrollment).await.status,
        StatusCode::UNAUTHORIZED
    );

    let challenge = password(&app).await;
    assert_eq!(challenge.body["data"]["status"], "mfa_required");
    assert!(!challenge.headers.contains_key(header::SET_COOKIE));
    assert!(mail.0.lock().unwrap().is_none());
    let options = challenge.body["data"]["options"].clone();
    assert_eq!(options["publicKey"]["userVerification"], "required");
    let cross_origin = key
        .do_authentication(
            Url::parse(OTHER_ORIGIN).unwrap(),
            serde_json::from_value(options).unwrap(),
        )
        .unwrap();
    let rejected = post(
        &app,
        VERIFY,
        json!({"login":challenge.body["data"]["login"], "credential":cross_origin}),
    )
    .await;
    assert_eq!(rejected.status, StatusCode::UNAUTHORIZED);
    assert!(!rejected.headers.contains_key(header::SET_COOKIE));

    let challenge = password(&app).await;
    let credential = key
        .do_authentication(
            origin.clone(),
            serde_json::from_value(challenge.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    sqlx::query("UPDATE pos_private.owner_auth_attempts SET expires_at = now() - INTERVAL '1 second' WHERE user_id = $1 AND purpose = 'SIGN_IN'")
        .bind(account).execute(&admin).await.unwrap();
    let expired = post(
        &app,
        VERIFY,
        json!({"login":challenge.body["data"]["login"], "credential":credential}),
    )
    .await;
    assert_eq!(expired.status, StatusCode::UNAUTHORIZED);

    let challenge = password(&app).await;
    let credential = key
        .do_authentication(
            origin,
            serde_json::from_value(challenge.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    let assertion = json!({"login":challenge.body["data"]["login"], "credential":credential});
    let (first, second) = tokio::join!(
        post(&app, VERIFY, assertion.clone()),
        post(&app, VERIFY, assertion)
    );
    let (accepted, replay) = if first.status == StatusCode::OK {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(accepted.status, StatusCode::OK, "{}", accepted.body);
    assert_eq!(replay.status, StatusCode::UNAUTHORIZED);
    assert_eq!(accepted.body["data"], json!({"status":"signed_in"}));
    let header = accepted.headers[header::SET_COOKIE].to_str().unwrap();
    assert!(header.starts_with("__Host-pos-owner="));
    for flag in [
        "Path=/",
        "Secure",
        "HttpOnly",
        "SameSite=Strict",
        "Max-Age=900",
    ] {
        assert!(header.split("; ").any(|part| part == flag));
    }
    let cookie = header.split(';').next().unwrap();
    let identity = send(&app, Method::GET, ME, None, Some(cookie), Value::Null).await;
    assert_eq!(identity.status, StatusCode::OK, "{}", identity.body);
    assert_eq!(
        identity.body["data"],
        json!({"user_id":account,"status":"store_selection_required"})
    );
    for origin in [None, Some(OTHER_ORIGIN)] {
        let csrf = send(
            &app,
            Method::POST,
            LOGOUT,
            origin,
            Some(cookie),
            Value::Null,
        )
        .await;
        assert_eq!(csrf.status, StatusCode::UNAUTHORIZED);
    }
    let revoked = send(
        &app,
        Method::POST,
        LOGOUT,
        Some(ORIGIN),
        Some(cookie),
        Value::Null,
    )
    .await;
    assert_eq!(revoked.status, StatusCode::OK);
    assert!(
        revoked.headers[header::SET_COOKIE]
            .to_str()
            .unwrap()
            .contains("Max-Age=0")
    );
    assert_eq!(
        send(&app, Method::GET, ME, None, Some(cookie), Value::Null)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    let events: Vec<String> = sqlx::query_scalar(
        "SELECT action FROM pos_private.owner_auth_events WHERE user_id = $1 ORDER BY occurred_at",
    )
    .bind(account)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(events, ["PASSKEY_ENROLLED", "SIGNED_IN", "SIGNED_OUT"]);
    assert!(
        sqlx::query("DELETE FROM pos_private.owner_auth_events")
            .execute(&restricted)
            .await
            .is_err()
    );

    for _ in 0..5 {
        let wrong = post(
            &app,
            LOGIN,
            json!({"email":EMAIL, "password":"a wrong passphrase"}),
        )
        .await;
        assert_eq!(wrong.status, StatusCode::UNAUTHORIZED);
    }
    let throttled = password(&app).await;
    assert_eq!(throttled.status, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(throttled.headers[header::RETRY_AFTER], "900");
}
