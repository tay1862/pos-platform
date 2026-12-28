use std::{env, net::SocketAddr};

use argon2::{Algorithm, Argon2, Params, Version, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    extract::connect_info::MockConnectInfo,
    http::{Method, Request, StatusCode, header},
};
use pos_application::authentication::OpaqueToken;
use pos_infrastructure::device_auth::PgDeviceAuth;
use serde_json::{Value, json};
use sqlx::{PgPool, postgres::PgPoolOptions};
use tower::ServiceExt;
use uuid::Uuid;

const TEST_PIN: &str = "516209";
const TEST_PEPPER: [u8; 32] = [17; 32];

struct Fixture {
    tenant: Uuid,
    store: Uuid,
    member: Uuid,
}

impl Fixture {
    async fn create(db: &PgPool) -> Self {
        let fixture = Self {
            tenant: Uuid::new_v4(),
            store: Uuid::new_v4(),
            member: Uuid::new_v4(),
        };
        let user = Uuid::new_v4();
        sqlx::query("INSERT INTO pos.users (id, status) VALUES ($1, 'ACTIVE')")
            .bind(user)
            .execute(db)
            .await
            .unwrap();
        sqlx::query(
            "INSERT INTO pos.tenants (id, name, status) VALUES ($1, 'Synthetic FND', 'ACTIVE')",
        )
        .bind(fixture.tenant)
        .execute(db)
        .await
        .unwrap();
        sqlx::query(
            "INSERT INTO pos.stores (tenant_id, id, name, timezone, day_cutoff, status)
             VALUES ($1, $2, 'Synthetic branch', 'Asia/Vientiane', '05:00', 'ACTIVE')",
        )
        .bind(fixture.tenant)
        .bind(fixture.store)
        .execute(db)
        .await
        .unwrap();
        sqlx::query(
            "INSERT INTO pos.memberships (tenant_id, id, user_id, role, display_name, status)
             VALUES ($1, $2, $3, 'STAFF', 'Synthetic staff', 'ACTIVE')",
        )
        .bind(fixture.tenant)
        .bind(fixture.member)
        .bind(user)
        .execute(db)
        .await
        .unwrap();
        sqlx::query("INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ($1, $2, $3)")
            .bind(fixture.tenant).bind(fixture.store).bind(fixture.member).execute(db).await.unwrap();

        let verifier = Argon2::new_with_secret(
            &TEST_PEPPER,
            Algorithm::Argon2id,
            Version::V0x13,
            Params::default(),
        )
        .unwrap()
        .hash_password(TEST_PIN.as_bytes())
        .unwrap()
        .to_string();
        sqlx::query(
            "INSERT INTO pos.employee_credentials (tenant_id, membership_id, pin_verifier)
             VALUES ($1, $2, $3)",
        )
        .bind(fixture.tenant)
        .bind(fixture.member)
        .bind(verifier)
        .execute(db)
        .await
        .unwrap();
        fixture
    }

    async fn invite(&self, db: &PgPool, valid: bool) -> OpaqueToken {
        let code = OpaqueToken::generate().unwrap();
        sqlx::query(
            "INSERT INTO pos.activation_codes (tenant_id, store_id, id, membership_id, token_hash, expires_at)
             VALUES ($1, $2, $3, $4, $5, now() + CASE WHEN $6 THEN INTERVAL '15 minutes' ELSE INTERVAL '-1 second' END)",
        )
        .bind(self.tenant).bind(self.store).bind(Uuid::new_v4()).bind(self.member)
        .bind(code.hash().as_slice()).bind(valid).execute(db).await.unwrap();
        code
    }
}

async fn request(
    router: &Router,
    method: Method,
    path: &str,
    body: Value,
    access: Option<&str>,
) -> (StatusCode, Value) {
    request_from(router, "192.0.2.13:48002", method, path, body, access).await
}

async fn request_from(
    router: &Router,
    peer: &str,
    method: Method,
    path: &str,
    body: Value,
    access: Option<&str>,
) -> (StatusCode, Value) {
    let peer: SocketAddr = peer.parse().unwrap();
    let mut builder = Request::builder()
        .method(method)
        .uri(path)
        .header(header::CONTENT_TYPE, "application/json");
    if let Some(token) = access {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
    }
    let response = router
        .clone()
        .layer(MockConnectInfo(peer))
        .oneshot(builder.body(Body::from(body.to_string())).unwrap())
        .await
        .unwrap();
    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    let status = response.status();
    if status == StatusCode::TOO_MANY_REQUESTS {
        assert!(response.headers().contains_key(header::RETRY_AFTER));
    }
    let payload = to_bytes(response.into_body(), 16_384).await.unwrap();
    let json: Value = serde_json::from_slice(&payload).unwrap();
    assert!(Uuid::parse_str(json["request_id"].as_str().unwrap()).is_ok());
    (status, json)
}

async fn activate(router: &Router, code: &OpaqueToken, pin: &str) -> (StatusCode, Value) {
    let proof = code.expose_for_delivery();
    request(
        router, Method::POST, "/v1/auth/activate",
        json!({"code": proof.as_str(), "pin": pin, "name": "Synthetic handset", "platform": "android"}),
        None,
    ).await
}

#[tokio::test]
#[ignore = "requires a disposable PostgreSQL database from core02_enrollment_postgres.py"]
async fn native_device_pin_activation_rotation_and_revocation() {
    let admin_url = env::var("CORE02_ADMIN_DSN").unwrap();
    let device_url = env::var("CORE02_DEVICE_DSN").unwrap();
    let db = PgPoolOptions::new().connect(&admin_url).await.unwrap();
    assert!(
        PgDeviceAuth::connect(&admin_url, TEST_PEPPER)
            .await
            .is_err()
    );
    let auth = PgDeviceAuth::connect(&device_url, TEST_PEPPER)
        .await
        .expect("device auth role");
    let scoped = PgPoolOptions::new().connect(&device_url).await.unwrap();
    for relation in ["pos.tickets", "pos.owner_credentials"] {
        let can_read: bool =
            sqlx::query_scalar("SELECT has_any_column_privilege(current_user, $1, 'SELECT')")
                .bind(relation)
                .fetch_one(&scoped)
                .await
                .unwrap();
        assert!(!can_read);
    }
    let fixture = Fixture::create(&db).await;
    let routes = pos_api::device_auth::routes(auth);

    let expired = fixture.invite(&db, false).await;
    assert_eq!(
        activate(&routes, &expired, TEST_PIN).await.0,
        StatusCode::UNAUTHORIZED
    );
    let code = fixture.invite(&db, true).await;
    for _ in 0..4 {
        assert_eq!(
            activate(&routes, &code, "716209").await.0,
            StatusCode::UNAUTHORIZED
        );
    }
    assert_eq!(
        activate(&routes, &code, "716209").await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    assert_eq!(
        activate(&routes, &code, TEST_PIN).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    sqlx::query("UPDATE pos.employee_credentials SET locked_until = now() - INTERVAL '1 second' WHERE membership_id = $1")
        .bind(fixture.member).execute(&db).await.unwrap();

    let (first, second) = tokio::join!(
        activate(&routes, &code, TEST_PIN),
        activate(&routes, &code, TEST_PIN)
    );
    let (accepted, rejected) = if first.0 == StatusCode::CREATED {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(accepted.0, StatusCode::CREATED, "activation must work");
    assert_eq!(
        rejected.0,
        StatusCode::UNAUTHORIZED,
        "activation code is single use"
    );
    let device = &accepted.1["data"];
    let access = device["access_token"].as_str().unwrap();
    let refresh = device["refresh_token"].as_str().unwrap();
    assert!(device["expires_in"].as_i64().unwrap() <= 900);
    let (status, identity) =
        request(&routes, Method::GET, "/v1/me", Value::Null, Some(access)).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(identity["data"]["role"], "STAFF");
    assert_eq!(identity["data"]["tenant_id"], fixture.tenant.to_string());
    assert_eq!(identity["data"]["store_id"], fixture.store.to_string());

    let (bad_pin, _) = request(
        &routes,
        Method::POST,
        "/v1/auth/pin/verify",
        json!({"pin":"716209"}),
        Some(access),
    )
    .await;
    assert_eq!(bad_pin, StatusCode::UNAUTHORIZED);
    let (good_pin, pin_status) = request(
        &routes,
        Method::POST,
        "/v1/auth/pin/verify",
        json!({"pin":TEST_PIN}),
        Some(access),
    )
    .await;
    assert_eq!(good_pin, StatusCode::OK);
    assert_eq!(pin_status["data"]["status"], "pin_verified");

    let (status, rotated) = request(
        &routes,
        Method::POST,
        "/v1/auth/refresh",
        json!({"refresh_token":refresh}),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let new_access = rotated["data"]["access_token"].as_str().unwrap();
    let new_refresh = rotated["data"]["refresh_token"].as_str().unwrap();
    assert!(refresh != new_refresh, "refresh token must rotate");
    assert_eq!(
        request(&routes, Method::GET, "/v1/me", Value::Null, Some(access))
            .await
            .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        request(
            &routes,
            Method::GET,
            "/v1/me",
            Value::Null,
            Some(new_access)
        )
        .await
        .0,
        StatusCode::OK
    );
    let kept_absolute_deadline: i64 = sqlx::query_scalar(
        "SELECT count(DISTINCT expires_at) FROM pos.device_sessions WHERE membership_id = $1",
    )
    .bind(fixture.member)
    .fetch_one(&db)
    .await
    .unwrap();
    assert_eq!(kept_absolute_deadline, 1);

    assert_eq!(
        request(
            &routes,
            Method::POST,
            "/v1/auth/refresh",
            json!({"refresh_token":refresh}),
            None
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        request(
            &routes,
            Method::GET,
            "/v1/me",
            Value::Null,
            Some(new_access)
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        request(
            &routes,
            Method::POST,
            "/v1/auth/refresh",
            json!({"refresh_token":new_refresh}),
            None
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );

    let next_code = fixture.invite(&db, true).await;
    let (status, next) = activate(&routes, &next_code, TEST_PIN).await;
    assert_eq!(status, StatusCode::CREATED);
    let next_access = next["data"]["access_token"].as_str().unwrap();
    let (logged_out, _) = request(
        &routes,
        Method::POST,
        "/v1/auth/logout",
        Value::Null,
        Some(next_access),
    )
    .await;
    assert_eq!(logged_out, StatusCode::OK);
    assert_eq!(
        request(
            &routes,
            Method::GET,
            "/v1/me",
            Value::Null,
            Some(next_access)
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );

    let final_code = fixture.invite(&db, true).await;
    let (status, final_device) = activate(&routes, &final_code, TEST_PIN).await;
    assert_eq!(status, StatusCode::CREATED);
    let device_id = Uuid::parse_str(
        final_device["data"]["identity"]["device_id"]
            .as_str()
            .unwrap(),
    )
    .unwrap();
    let final_access = final_device["data"]["access_token"].as_str().unwrap();
    let final_refresh = final_device["data"]["refresh_token"].as_str().unwrap();
    sqlx::query("UPDATE pos.devices SET status = 'REVOKED', revoked_at = now() WHERE id = $1")
        .bind(device_id)
        .execute(&db)
        .await
        .unwrap();
    assert_eq!(
        request(
            &routes,
            Method::GET,
            "/v1/me",
            Value::Null,
            Some(final_access)
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        request(
            &routes,
            Method::POST,
            "/v1/auth/refresh",
            json!({"refresh_token":final_refresh}),
            None
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );

    let audit: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.audit_events
         WHERE actor_id = $1 AND action IN ('device.activated', 'device.refresh_reused', 'device.logout')",
    ).bind(fixture.member).fetch_one(&db).await.unwrap();
    assert_eq!(audit, 5);
}

#[tokio::test]
#[ignore = "requires a disposable PostgreSQL database from core02_enrollment_postgres.py"]
async fn pin_verification_limits_are_independent_by_device_and_peer_and_shared_by_membership() {
    let db = PgPool::connect(&env::var("CORE02_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let auth = PgDeviceAuth::connect(&env::var("CORE02_DEVICE_DSN").unwrap(), TEST_PEPPER)
        .await
        .unwrap();
    let routes = pos_api::device_auth::routes(auth);
    let fixture = Fixture::create(&db).await;
    let (first, handset) = activate(&routes, &fixture.invite(&db, true).await, TEST_PIN).await;
    let (second, other) = activate(&routes, &fixture.invite(&db, true).await, TEST_PIN).await;
    assert_eq!((first, second), (StatusCode::CREATED, StatusCode::CREATED));
    let other_access = other["data"]["access_token"].as_str().unwrap();
    let first_access = handset["data"]["access_token"].as_str().unwrap();
    let peer_a = "198.51.100.14:48002";
    let peer_b = "198.51.100.15:48002";
    let verify = |peer, access, pin| {
        request_from(
            &routes,
            peer,
            Method::POST,
            "/v1/auth/pin/verify",
            json!({"pin":pin}),
            Some(access),
        )
    };

    for _ in 0..20 {
        assert_eq!(
            verify(peer_a, first_access, TEST_PIN).await.0,
            StatusCode::OK
        );
    }
    let (status, rotated) = request_from(
        &routes,
        peer_b,
        Method::POST,
        "/v1/auth/refresh",
        json!({"refresh_token":handset["data"]["refresh_token"]}),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let current_access = rotated["data"]["access_token"].as_str().unwrap();
    assert_eq!(
        verify(peer_b, current_access, TEST_PIN).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    assert_eq!(
        verify(peer_b, other_access, TEST_PIN).await.0,
        StatusCode::OK
    );

    let device_id =
        Uuid::parse_str(handset["data"]["identity"]["device_id"].as_str().unwrap()).unwrap();
    sqlx::query(
        "UPDATE pos_private.device_pin_limits SET window_end = now() - INTERVAL '1 second'
                 WHERE (tenant_id, store_id, device_id) = ($1, $2, $3)",
    )
    .bind(fixture.tenant)
    .bind(fixture.store)
    .bind(device_id)
    .execute(&db)
    .await
    .unwrap();
    assert_eq!(
        verify(peer_b, current_access, TEST_PIN).await.0,
        StatusCode::OK
    );

    // Exercise the peer boundary without depleting unrelated users' test counters.
    let changed = sqlx::query(
        "UPDATE pos_private.device_auth_peer_limits SET attempts = 59
                 WHERE subject_hash = sha256(convert_to('198.51.100.15', 'UTF8'))",
    )
    .execute(&db)
    .await
    .unwrap();
    assert_eq!(changed.rows_affected(), 1);
    assert_eq!(
        verify(peer_b, other_access, TEST_PIN).await.0,
        StatusCode::OK
    );
    assert_eq!(
        verify(peer_b, other_access, TEST_PIN).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    let peer_c = "198.51.100.16:48002";
    assert_eq!(
        verify(peer_c, other_access, TEST_PIN).await.0,
        StatusCode::OK
    );

    for (peer, access) in [(peer_a, current_access), (peer_c, other_access)]
        .into_iter()
        .cycle()
        .take(4)
    {
        assert_eq!(
            verify(peer, access, "716209").await.0,
            StatusCode::UNAUTHORIZED
        );
    }
    assert_eq!(
        verify(peer_a, current_access, "716209").await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    assert_eq!(
        verify(peer_c, other_access, TEST_PIN).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
}
