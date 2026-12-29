use std::{
    env,
    sync::{Arc, Mutex},
    time::Duration,
};

use argon2::{Argon2, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    extract::connect_info::MockConnectInfo,
    http::{HeaderMap, Method, Request, StatusCode, header},
};
use pos_application::{
    authentication::{OpaqueToken, Result},
    device_auth::verify_pin,
    owner_factors::{OwnerFactors, PasskeySetupMail, RecoveryMail},
};
use pos_infrastructure::{
    device_auth::PgDeviceAuth, owner_auth::PgOwnerAuth, owner_enrollment::PgEnrollment,
};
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
const SELECT_STORE: &str = "/v1/auth/select-store";
const STORES: &str = "/v1/stores";
const REFRESH: &str = "/v1/auth/refresh";
const ACTIVATE: &str = "/v1/auth/activate";
const ACTIVATION_CODES: &str = "/v1/activation-codes";
const DEVICES: &str = "/v1/devices";
const RECOVERY_CODE: &str = "/v1/auth/recovery/code";
const RECOVERY_START: &str = "/v1/auth/recovery/start";
const RECOVERY_COMPLETE: &str = "/v1/auth/recovery/complete";
const REPLACEMENT_PASSWORD: &str = "a separate synthetic replacement phrase";
const DEVICE_PIN: &str = "516209";
const REPLACEMENT_PIN: &str = "724916";
const RESET_PIN: &str = "/v1/auth/pin/reset";
const DEVICE_PEPPER: [u8; 32] = [12; 32];

#[derive(Clone, Default)]
struct Mail(Arc<Mutex<Option<String>>>, Arc<tokio::sync::Notify>);

impl PasskeySetupMail for Mail {
    async fn send_setup_code(&self, address: &str, code: &str) -> Result<()> {
        assert_eq!(address, EMAIL);
        self.0.lock().unwrap().replace(code.to_owned());
        self.1.notify_one();
        Ok(())
    }
}

impl RecoveryMail for Mail {
    async fn send_recovery_code(&self, address: &str, code: &str) -> Result<()> {
        self.send_setup_code(address, code).await
    }
}

impl Mail {
    async fn receive(&self) -> String {
        tokio::time::timeout(std::time::Duration::from_secs(2), async {
            loop {
                if let Some(code) = self.0.lock().unwrap().take() {
                    return code;
                }
                self.1.notified().await;
            }
        })
        .await
        .expect("receive synthetic mail")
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

async fn seed_store(admin: &PgPool, account: Uuid, role: &str) -> (Uuid, Uuid, Uuid) {
    let (tenant, store, member) = (Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4());
    sqlx::query(
        "INSERT INTO pos.tenants (id, name, status) VALUES ($1, 'Synthetic tenant', 'ACTIVE')",
    )
    .bind(tenant)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO pos.stores (tenant_id, id, name, timezone, day_cutoff, status)
                 VALUES ($1, $2, 'Synthetic store', 'Asia/Vientiane', '00:00', 'ACTIVE')",
    )
    .bind(tenant)
    .bind(store)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO pos.memberships (tenant_id, id, user_id, role, display_name, status)
                 VALUES ($1, $2, $3, $4, 'Synthetic user', 'ACTIVE')",
    )
    .bind(tenant)
    .bind(member)
    .bind(account)
    .bind(role)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ($1, $2, $3)")
        .bind(tenant).bind(store).bind(member).execute(admin).await.unwrap();
    (tenant, store, member)
}

fn read_cookie<'a>(reply: &'a Reply, name: &str, age: Option<i32>) -> &'a str {
    let header = reply
        .headers
        .get_all(header::SET_COOKIE)
        .iter()
        .map(|header| header.to_str().unwrap())
        .find(|header| header.starts_with(name) && header.as_bytes().get(name.len()) == Some(&b'='))
        .expect("expected cookie in response");
    for flag in ["Path=/", "Secure", "HttpOnly", "SameSite=Strict"] {
        assert!(header.split("; ").any(|part| part == flag));
    }
    let max_age = header
        .split("; ")
        .find_map(|part| part.strip_prefix("Max-Age="))
        .unwrap()
        .parse::<i32>()
        .unwrap();
    if let Some(expected) = age {
        assert_eq!(max_age, expected);
    } else {
        assert!((1..=2_592_000).contains(&max_age));
    }
    header.split(';').next().unwrap()
}

async fn seed_employee(admin: &PgPool, tenant: Uuid, store: Uuid, role: &str) -> Uuid {
    let (user, member) = (Uuid::new_v4(), Uuid::new_v4());
    sqlx::query("INSERT INTO pos.users (id, status) VALUES ($1, 'ACTIVE')")
        .bind(user)
        .execute(admin)
        .await
        .unwrap();
    sqlx::query(
        "INSERT INTO pos.memberships (tenant_id, id, user_id, role, display_name, status)
                VALUES ($1, $2, $3, $4, 'Synthetic employee', 'ACTIVE')",
    )
    .bind(tenant)
    .bind(member)
    .bind(user)
    .bind(role)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ($1, $2, $3)")
        .bind(tenant).bind(store).bind(member).execute(admin).await.unwrap();
    member
}

async fn bearer_identity(app: &Router, access: &str) -> StatusCode {
    app.clone()
        .oneshot(
            Request::get(ME)
                .header(header::AUTHORIZATION, format!("Bearer {access}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap()
        .status()
}

async fn exercise_pin_recovery(
    app: &Router,
    admin: &PgPool,
    access: &str,
    scope: (Uuid, Uuid, Uuid),
    employee: Uuid,
    prior: &Reply,
) -> Reply {
    let (tenant, store, owner_member) = scope;
    let issue = || {
        send(
            app,
            Method::POST,
            ACTIVATION_CODES,
            Some(ORIGIN),
            Some(access),
            json!({"membership_id":employee}),
        )
    };
    let old_invitation = issue().await;
    assert_eq!(
        old_invitation.status,
        StatusCode::CREATED,
        "{}",
        old_invitation.body
    );
    let old_code = &old_invitation.body["data"]["code"];
    let activate = |code: &Value, pin| {
        send(
            app,
            Method::POST,
            ACTIVATE,
            None,
            None,
            json!({"code":code,"pin":pin,"platform":"android","name":"Synthetic second handset"}),
        )
    };
    for failed in 1..=5 {
        let outcome = activate(old_code, REPLACEMENT_PIN).await;
        if failed < 5 {
            assert_eq!(outcome.status, StatusCode::UNAUTHORIZED);
        } else {
            assert_eq!(outcome.status, StatusCode::TOO_MANY_REQUESTS);
        }
    }

    let other_store = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.stores (tenant_id, id, name, timezone, day_cutoff, status)
                VALUES ($1, $2, 'Second branch', 'Asia/Vientiane', '00:00', 'ACTIVE')",
    )
    .bind(tenant)
    .bind(other_store)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ($1, $2, $3)")
        .bind(tenant).bind(other_store).bind(employee).execute(admin).await.unwrap();
    let command_id = Uuid::new_v4();
    let reset = |target, origin| {
        send(
            app,
            Method::POST,
            RESET_PIN,
            origin,
            Some(access),
            json!({"membership_id":target,"command_id":command_id}),
        )
    };
    assert_eq!(
        reset(employee, Some(OTHER_ORIGIN)).await.status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        reset(employee, Some(ORIGIN)).await.status,
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        bearer_identity(app, prior.body["data"]["access_token"].as_str().unwrap()).await,
        StatusCode::OK
    );
    sqlx::query("INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ($1, $2, $3)")
        .bind(tenant).bind(other_store).bind(owner_member).execute(admin).await.unwrap();
    let cleared = reset(employee, Some(ORIGIN)).await;
    assert_eq!(cleared.status, StatusCode::OK, "{}", cleared.body);
    let credential: (i64, Option<String>, i32, bool) = sqlx::query_as(
        "SELECT credential_version, pin_verifier, failed_attempts, locked_until IS NULL FROM pos.employee_credentials
         WHERE (tenant_id, membership_id) = ($1, $2)",
    ).bind(tenant).bind(employee).fetch_one(admin).await.unwrap();
    assert_eq!(credential, (2, None, 0, true));
    assert_eq!(
        bearer_identity(app, prior.body["data"]["access_token"].as_str().unwrap()).await,
        StatusCode::UNAUTHORIZED
    );
    let refresh = json!({"refresh_token":prior.body["data"]["refresh_token"]});
    assert_eq!(
        send(app, Method::POST, REFRESH, None, None, refresh)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        activate(old_code, DEVICE_PIN).await.status,
        StatusCode::UNAUTHORIZED
    );
    let reopened = issue().await;
    assert_eq!(reopened.status, StatusCode::CREATED, "{}", reopened.body);
    let replacement = activate(&reopened.body["data"]["code"], REPLACEMENT_PIN).await;
    assert_eq!(
        replacement.status,
        StatusCode::CREATED,
        "{}",
        replacement.body
    );
    assert_eq!(reset(employee, Some(ORIGIN)).await.status, StatusCode::OK);
    let other_employee = seed_employee(admin, tenant, store, "STAFF").await;
    assert_eq!(
        reset(other_employee, Some(ORIGIN)).await.status,
        StatusCode::CONFLICT
    );
    sqlx::query(
        "DELETE FROM pos.store_memberships WHERE (tenant_id, store_id, membership_id) = ($1, $2, $3)",
    )
    .bind(tenant)
    .bind(other_store)
    .bind(owner_member)
    .execute(admin)
    .await
    .unwrap();
    assert_eq!(
        reset(employee, Some(ORIGIN)).await.status,
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        bearer_identity(
            app,
            replacement.body["data"]["access_token"].as_str().unwrap()
        )
        .await,
        StatusCode::OK
    );
    let resets: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE tenant_id = $1 AND target_id = $2 AND action = 'EMPLOYEE_PIN_RESET'")
        .bind(tenant).bind(employee).fetch_one(admin).await.unwrap();
    assert_eq!(resets, 1);
    replacement
}

async fn exercise_devices(
    app: &Router,
    admin: &PgPool,
    access: &str,
    tenant: Uuid,
    store: Uuid,
    owner_member: Uuid,
    foreign: (Uuid, Uuid),
) -> Uuid {
    let member = seed_employee(admin, tenant, store, "STAFF").await;
    let outsider = seed_employee(admin, foreign.0, foreign.1, "STAFF").await;
    let foreign_device = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.devices (tenant_id, store_id, id, membership_id, name, platform, status)
                 VALUES ($1, $2, $3, $4, 'Hidden handset', 'ios', 'ACTIVE')",
    )
    .bind(foreign.0)
    .bind(foreign.1)
    .bind(foreign_device)
    .bind(outsider)
    .execute(admin)
    .await
    .unwrap();
    let issue = |target, origin| {
        send(
            app,
            Method::POST,
            ACTIVATION_CODES,
            origin,
            Some(access),
            json!({"membership_id":target}),
        )
    };
    assert_eq!(
        issue(member, Some(OTHER_ORIGIN)).await.status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        issue(outsider, Some(ORIGIN)).await.status,
        StatusCode::FORBIDDEN
    );
    let invitation = issue(member, Some(ORIGIN)).await;
    assert_eq!(
        invitation.status,
        StatusCode::CREATED,
        "{}",
        invitation.body
    );
    assert_eq!(invitation.body["data"]["expires_in"], 900);
    let code = invitation.body["data"]["code"].as_str().unwrap();
    let enrollment =
        json!({"code":code, "pin":DEVICE_PIN, "platform":"android", "name":"Synthetic handset"});
    let activated = send(app, Method::POST, ACTIVATE, None, None, enrollment.clone()).await;
    assert_eq!(activated.status, StatusCode::CREATED, "{}", activated.body);
    let identity = &activated.body["data"]["identity"];
    assert_eq!(identity["membership_id"], json!(member));
    assert_eq!(identity["store_id"], json!(store));
    assert_eq!(
        send(app, Method::POST, ACTIVATE, None, None, enrollment)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    let verifier: String = sqlx::query_scalar("SELECT pin_verifier FROM pos.employee_credentials WHERE (tenant_id, membership_id) = ($1, $2)")
        .bind(tenant).bind(member).fetch_one(admin).await.unwrap();
    assert_ne!(verifier, DEVICE_PIN);
    assert!(verify_pin(DEVICE_PIN, &verifier, &DEVICE_PEPPER).unwrap());
    let native_db = PgPool::connect(&env::var("CORE02_DEVICE_DSN").unwrap())
        .await
        .unwrap();
    let denied = sqlx::query("UPDATE pos.employee_credentials SET pin_verifier = NULL WHERE (tenant_id, membership_id) = ($1, $2)")
        .bind(tenant).bind(member).execute(&native_db).await.unwrap_err();
    assert_eq!(
        denied
            .as_database_error()
            .and_then(|error| error.code())
            .as_deref(),
        Some("42501")
    );

    let installation = activated.body["data"]["access_token"].as_str().unwrap();
    assert_eq!(bearer_identity(app, installation).await, StatusCode::OK);
    let list = send(
        app,
        Method::GET,
        "/v1/devices?limit=1",
        None,
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(list.status, StatusCode::OK, "{}", list.body);
    let devices = list.body["data"]["devices"].as_array().unwrap();
    assert_eq!(devices.len(), 1);
    assert_eq!(devices[0]["id"], identity["device_id"]);
    assert_eq!(list.body["data"]["next"], Value::Null);
    let hidden = format!("{DEVICES}/{foreign_device}/revoke");
    assert_eq!(
        send(
            app,
            Method::POST,
            &hidden,
            Some(ORIGIN),
            Some(access),
            Value::Null
        )
        .await
        .status,
        StatusCode::FORBIDDEN
    );
    let activated = exercise_pin_recovery(
        app,
        admin,
        access,
        (tenant, store, owner_member),
        member,
        &activated,
    )
    .await;
    let device_id = Uuid::parse_str(
        activated.body["data"]["identity"]["device_id"]
            .as_str()
            .unwrap(),
    )
    .unwrap();
    let installation = activated.body["data"]["access_token"].as_str().unwrap();
    let revoke = format!("{DEVICES}/{device_id}/revoke");
    for _ in 0..2 {
        let reply = send(
            app,
            Method::POST,
            &revoke,
            Some(ORIGIN),
            Some(access),
            Value::Null,
        )
        .await;
        assert_eq!(reply.status, StatusCode::OK, "{}", reply.body);
        assert_eq!(reply.body["data"]["status"], "device_revoked");
    }
    assert_eq!(
        bearer_identity(app, installation).await,
        StatusCode::UNAUTHORIZED
    );
    let native_refresh = json!({"refresh_token": activated.body["data"]["refresh_token"]});
    assert_eq!(
        send(app, Method::POST, REFRESH, None, None, native_refresh)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    let revoked_sessions: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.device_sessions WHERE device_id = $1 AND revoked_at IS NOT NULL",
    )
    .bind(device_id)
    .fetch_one(admin)
    .await
    .unwrap();
    assert_eq!(revoked_sessions, 1);
    let kitchen = seed_employee(admin, tenant, store, "KITCHEN").await;
    let kitchen_invite = issue(kitchen, Some(ORIGIN)).await;
    assert_eq!(
        kitchen_invite.status,
        StatusCode::CREATED,
        "{}",
        kitchen_invite.body
    );
    let kitchen_login = send(app, Method::POST, ACTIVATE, None, None, json!({
        "code":kitchen_invite.body["data"]["code"], "pin":DEVICE_PIN, "platform":"ios", "name":"Synthetic kitchen device",
    })).await;
    assert_eq!(kitchen_login.status, StatusCode::CREATED);
    assert_eq!(kitchen_login.body["data"]["identity"]["role"], "KITCHEN");
    let events: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE tenant_id = $1 AND action IN ('DEVICE_ACTIVATION_ISSUED', 'DEVICE_REVOKED')")
        .bind(tenant).fetch_one(admin).await.unwrap();
    assert_eq!(events, 5);
    member
}

async fn exercise_scope_and_rotation(app: &Router, admin: &PgPool, user: Uuid, signed_in: &Reply) {
    let access = read_cookie(signed_in, "__Host-pos-owner", Some(900));
    let refresh = read_cookie(signed_in, "__Host-pos-owner-refresh", Some(2_592_000));
    let initial = send(app, Method::GET, ME, None, Some(access), Value::Null).await;
    assert_eq!(
        initial.body["data"],
        json!({"user_id": user, "status": "store_selection_required"})
    );
    let (tenant, store, member) = seed_store(admin, user, "OWNER").await;
    let (other_tenant, other_store, _) = seed_store(admin, user, "STAFF").await;
    exercise_store_choices(app, admin, user, access, (tenant, store)).await;
    exercise_expiry_during_selection(app, admin, access, (tenant, store)).await;
    for (candidate_tenant, candidate_store) in [(other_tenant, other_store), (tenant, other_store)]
    {
        let denied = send(
            app,
            Method::POST,
            SELECT_STORE,
            Some(ORIGIN),
            Some(access),
            json!({"tenant_id":candidate_tenant,"store_id":candidate_store}),
        )
        .await;
        assert_eq!(denied.status, StatusCode::FORBIDDEN, "{}", denied.body);
    }
    let selection = json!({"tenant_id":tenant,"store_id":store});
    let csrf = send(
        app,
        Method::POST,
        SELECT_STORE,
        Some(OTHER_ORIGIN),
        Some(access),
        selection.clone(),
    )
    .await;
    assert_eq!(csrf.status, StatusCode::UNAUTHORIZED);
    let selected = send(
        app,
        Method::POST,
        SELECT_STORE,
        Some(ORIGIN),
        Some(access),
        selection,
    )
    .await;
    assert_eq!(selected.status, StatusCode::OK, "{}", selected.body);
    let scope = json!({"status":"store_selected","user_id":user,"tenant_id":tenant,"store_id":store,
                      "membership_id":member,"permission_epoch":1,"role":"OWNER"});
    assert_eq!(selected.body["data"], scope);
    sqlx::query("UPDATE pos.memberships SET auth_version = 2 WHERE tenant_id = $1 AND id = $2")
        .bind(tenant)
        .bind(member)
        .execute(admin)
        .await
        .unwrap();
    let employee = exercise_devices(
        app,
        admin,
        access,
        tenant,
        store,
        member,
        (other_tenant, other_store),
    )
    .await;
    sqlx::query("UPDATE pos_private.owner_web_families SET created_at = now() - INTERVAL '6 minutes' WHERE user_id = $1")
        .bind(user).execute(admin).await.unwrap();
    let stale = send(
        app,
        Method::POST,
        ACTIVATION_CODES,
        Some(ORIGIN),
        Some(access),
        json!({"membership_id":employee}),
    )
    .await;
    assert_eq!(stale.status, StatusCode::FORBIDDEN, "{}", stale.body);
    assert_eq!(stale.body["error"]["code"], "REAUTHENTICATION_REQUIRED");
    let mut current_scope = scope;
    current_scope["permission_epoch"] = json!(2);
    assert_eq!(
        send(app, Method::GET, ME, None, Some(access), Value::Null)
            .await
            .body["data"],
        current_scope
    );
    sqlx::query("UPDATE pos.stores SET status = 'INACTIVE' WHERE tenant_id = $1 AND id = $2")
        .bind(tenant)
        .bind(store)
        .execute(admin)
        .await
        .unwrap();
    assert_eq!(
        send(app, Method::GET, ME, None, Some(access), Value::Null)
            .await
            .body["data"],
        initial.body["data"]
    );
    sqlx::query("UPDATE pos.stores SET status = 'ACTIVE' WHERE tenant_id = $1 AND id = $2")
        .bind(tenant)
        .bind(store)
        .execute(admin)
        .await
        .unwrap();

    let absolute_expiry: String = sqlx::query_scalar(
        "SELECT expires_at::text FROM pos_private.owner_web_families WHERE user_id = $1",
    )
    .bind(user)
    .fetch_one(admin)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE pos_private.owner_web_sessions SET created_at = now() - INTERVAL '16 minutes',
        expires_at = now() - INTERVAL '1 minute' WHERE user_id = $1",
    )
    .bind(user)
    .execute(admin)
    .await
    .unwrap();
    assert_eq!(
        send(app, Method::GET, ME, None, Some(access), Value::Null)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    assert_stale_access_clears(app, access).await;
    assert_stale_access_clears(app, "__Host-pos-owner=malformed-test-value").await;
    for origin in [None, Some(OTHER_ORIGIN)] {
        assert_eq!(
            send(
                app,
                Method::POST,
                REFRESH,
                origin,
                Some(refresh),
                Value::Null
            )
            .await
            .status,
            StatusCode::UNAUTHORIZED
        );
    }
    let rotated = send(
        app,
        Method::POST,
        REFRESH,
        Some(ORIGIN),
        Some(refresh),
        Value::Null,
    )
    .await;
    assert_eq!(rotated.status, StatusCode::OK, "{}", rotated.body);
    assert_eq!(rotated.body["data"], json!({"status":"refreshed"}));
    let current_access = read_cookie(&rotated, "__Host-pos-owner", Some(900));
    let current_refresh = read_cookie(&rotated, "__Host-pos-owner-refresh", None);
    assert_ne!(access, current_access);
    assert_ne!(refresh, current_refresh);
    let old_hash = OpaqueToken::parse(access.split_once('=').unwrap().1)
        .unwrap()
        .hash();
    sqlx::query("UPDATE pos_private.owner_web_sessions SET expires_at = now() + INTERVAL '10 minutes' WHERE token_hash = $1")
        .bind(old_hash.as_slice()).execute(admin).await.unwrap();
    assert_stale_access_clears(app, access).await;
    let expiry_after_rotation: String = sqlx::query_scalar(
        "SELECT expires_at::text FROM pos_private.owner_web_families WHERE user_id = $1",
    )
    .bind(user)
    .fetch_one(admin)
    .await
    .unwrap();
    assert_eq!(expiry_after_rotation, absolute_expiry);
    let reidentified = send(
        app,
        Method::GET,
        ME,
        None,
        Some(current_access),
        Value::Null,
    )
    .await;
    assert_eq!(reidentified.body["data"], current_scope);
    println!("PASS stale lone Owner access cookies clear and preserve the current session family");

    let still_stale = send(
        app,
        Method::POST,
        ACTIVATION_CODES,
        Some(ORIGIN),
        Some(current_access),
        json!({"membership_id":employee}),
    )
    .await;
    assert_eq!(
        still_stale.body["error"]["code"],
        "REAUTHENTICATION_REQUIRED"
    );
    let same_refresh = || {
        send(
            app,
            Method::POST,
            REFRESH,
            Some(ORIGIN),
            Some(current_refresh),
            Value::Null,
        )
    };
    let (first, second) = tokio::join!(same_refresh(), same_refresh());
    let (won, reused) = if first.status == StatusCode::OK {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(won.status, StatusCode::OK, "{}", won.body);
    assert_eq!(reused.status, StatusCode::UNAUTHORIZED);
    let after_race = read_cookie(&won, "__Host-pos-owner", Some(900));
    assert_eq!(
        send(app, Method::GET, ME, None, Some(after_race), Value::Null)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
}

async fn assert_stale_access_clears(app: &Router, access: &str) {
    let denied = send(
        app,
        Method::POST,
        LOGOUT,
        Some(OTHER_ORIGIN),
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(denied.status, StatusCode::UNAUTHORIZED);
    assert!(!denied.headers.contains_key(header::SET_COOKIE));

    let cleared = send(
        app,
        Method::POST,
        LOGOUT,
        Some(ORIGIN),
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(cleared.status, StatusCode::OK, "{}", cleared.body);
    assert_eq!(cleared.body["data"], json!({"status":"logged_out"}));
    assert_eq!(
        read_cookie(&cleared, "__Host-pos-owner", Some(0)),
        "__Host-pos-owner="
    );
    assert_eq!(
        read_cookie(&cleared, "__Host-pos-owner-refresh", Some(0)),
        "__Host-pos-owner-refresh="
    );
}

async fn exercise_expiry_during_selection(
    app: &Router,
    admin: &PgPool,
    access: &str,
    target: (Uuid, Uuid),
) {
    let token = OpaqueToken::parse(access.split_once('=').unwrap().1).unwrap();
    let hash = token.hash();
    let expiry: String = sqlx::query_scalar(
        "SELECT expires_at::text FROM pos_private.owner_web_sessions WHERE token_hash = $1",
    )
    .bind(hash.as_slice())
    .fetch_one(admin)
    .await
    .unwrap();
    let mut blocker = admin.begin().await.unwrap();
    sqlx::query(
        "SELECT id FROM pos_private.owner_web_families
         WHERE id = (SELECT family_id FROM pos_private.owner_web_sessions WHERE token_hash = $1)
         FOR UPDATE",
    )
    .bind(hash.as_slice())
    .execute(blocker.as_mut())
    .await
    .unwrap();
    let select = send(
        app,
        Method::POST,
        SELECT_STORE,
        Some(ORIGIN),
        Some(access),
        json!({"tenant_id":target.0,"store_id":target.1}),
    );
    let expire_after_waiting = async {
        tokio::time::timeout(Duration::from_secs(4), async {
            loop {
                let waiting: bool = sqlx::query_scalar(
                    "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE datname = current_database()
                     AND wait_event_type = 'Lock' AND query = $1)",
                )
                .bind("SELECT id FROM pos_private.owner_web_families WHERE id = $1 FOR UPDATE")
                .fetch_one(admin)
                .await
                .unwrap();
                if waiting {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .expect("selection waited on its session family lock");
        sqlx::query(
            "UPDATE pos_private.owner_web_sessions SET expires_at = clock_timestamp()
             WHERE token_hash = $1",
        )
        .bind(hash.as_slice())
        .execute(blocker.as_mut())
        .await
        .unwrap();
        blocker.commit().await.unwrap();
    };
    let (reply, ()) = tokio::join!(select, expire_after_waiting);
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "{}", reply.body);

    sqlx::query(
        "UPDATE pos_private.owner_web_sessions SET expires_at = $2::text::timestamptz
         WHERE token_hash = $1",
    )
    .bind(hash.as_slice())
    .bind(expiry)
    .execute(admin)
    .await
    .unwrap();
    let identity = send(app, Method::GET, ME, None, Some(access), Value::Null).await;
    assert_eq!(identity.status, StatusCode::OK, "{}", identity.body);
    assert_eq!(identity.body["data"]["status"], "store_selection_required");
    println!("PASS Owner selection rejects session expiry during PostgreSQL family lock wait");
}

async fn exercise_store_choices(
    app: &Router,
    admin: &PgPool,
    user: Uuid,
    access: &str,
    first: (Uuid, Uuid),
) {
    let (second_tenant, second_store, _) = seed_store(admin, user, "OWNER").await;
    let (inactive_tenant, inactive_store, _) = seed_store(admin, user, "OWNER").await;
    sqlx::query("UPDATE pos.stores SET status = 'INACTIVE' WHERE (tenant_id,id) = ($1,$2)")
        .bind(inactive_tenant)
        .bind(inactive_store)
        .execute(admin)
        .await
        .unwrap();
    assert_eq!(
        send(app, Method::GET, STORES, None, None, Value::Null)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        send(
            app,
            Method::GET,
            STORES,
            Some(OTHER_ORIGIN),
            Some(access),
            Value::Null
        )
        .await
        .status,
        StatusCode::UNAUTHORIZED
    );
    let incomplete = format!("{STORES}?after_tenant_id={}", first.0);
    assert_eq!(
        send(
            app,
            Method::GET,
            &incomplete,
            None,
            Some(access),
            Value::Null
        )
        .await
        .status,
        StatusCode::BAD_REQUEST
    );
    let mut expected = [first, (second_tenant, second_store)];
    expected.sort_unstable();
    let page = send(
        app,
        Method::GET,
        "/v1/stores?limit=1",
        None,
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(page.status, StatusCode::OK, "{}", page.body);
    let (tenant_id, store_id) = expected[0];
    assert_eq!(
        page.body["data"],
        json!({
            "items":[{"tenant_id":tenant_id,"store_id":store_id,
                      "tenant_name":"Synthetic tenant","store_name":"Synthetic store"}],
            "next":{"tenant_id":tenant_id,"store_id":store_id},
        })
    );
    let next = format!("{STORES}?limit=1&after_tenant_id={tenant_id}&after_store_id={store_id}");
    let remaining = send(app, Method::GET, &next, None, Some(access), Value::Null).await;
    assert_eq!(remaining.status, StatusCode::OK, "{}", remaining.body);
    assert_eq!(
        remaining.body["data"]["items"][0]["store_id"],
        json!(expected[1].1)
    );
    assert_eq!(remaining.body["data"]["items"].as_array().unwrap().len(), 1);
    assert_eq!(remaining.body["data"]["next"], Value::Null);
}

async fn owner_sign_in(app: &Router, key: &mut SoftPasskey, password: &str) -> Reply {
    let challenge = post(app, LOGIN, json!({"email":EMAIL,"password":password})).await;
    assert_eq!(challenge.status, StatusCode::OK, "{}", challenge.body);
    let assertion = key
        .do_authentication(
            Url::parse(ORIGIN).unwrap(),
            serde_json::from_value(challenge.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    post(
        app,
        VERIFY,
        json!({"login":challenge.body["data"]["login"],"credential":assertion}),
    )
    .await
}

async fn expire_recovery(admin: &PgPool, handle: &str) {
    let hash = OpaqueToken::parse(handle).unwrap().hash();
    let changed = sqlx::query("UPDATE pos_private.owner_recovery_attempts SET expires_at = now() - INTERVAL '1 second' WHERE handle_hash = $1")
        .bind(hash.as_slice()).execute(admin).await.unwrap();
    assert_eq!(changed.rows_affected(), 1);
}

async fn exercise_recovery(
    app: &Router,
    admin: &PgPool,
    mail: &Mail,
    owner: Uuid,
    key: &mut SoftPasskey,
) {
    let memberships =
        "SELECT tenant_id,id FROM pos.memberships WHERE user_id = $1 ORDER BY tenant_id,id";
    let prior_memberships: Vec<(Uuid, Uuid)> = sqlx::query_as(memberships)
        .bind(owner)
        .fetch_all(admin)
        .await
        .unwrap();
    sqlx::query("UPDATE pos_private.owner_auth_limits SET window_end = now() - INTERVAL '1 second' WHERE kind = 'login_email'")
        .execute(admin).await.unwrap();
    let original = owner_sign_in(app, key, PASSWORD).await;
    assert_eq!(original.status, StatusCode::OK, "{}", original.body);
    let access = read_cookie(&original, "__Host-pos-owner", Some(900));
    let refresh = read_cookie(&original, "__Host-pos-owner-refresh", None);
    let csrf = send(
        app,
        Method::POST,
        RECOVERY_CODE,
        Some(OTHER_ORIGIN),
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(csrf.status, StatusCode::UNAUTHORIZED);
    let generated = send(
        app,
        Method::POST,
        RECOVERY_CODE,
        Some(ORIGIN),
        Some(access),
        Value::Null,
    )
    .await;
    assert_eq!(generated.status, StatusCode::OK, "{}", generated.body);
    let backup = generated.body["data"]["recovery_code"].as_str().unwrap();
    let unknown = post(
        app,
        RECOVERY_START,
        json!({"email":"unlisted@example.test","recovery_code":backup}),
    )
    .await;
    let wrong = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":"not correct"}),
    )
    .await;
    for rejected in [unknown, wrong] {
        assert_eq!(rejected.status, StatusCode::ACCEPTED);
        assert_eq!(rejected.body["data"]["status"], "recovery_requested");
        assert_eq!(
            rejected.body["data"]["recovery"].as_str().unwrap().len(),
            43
        );
        assert!(mail.0.lock().unwrap().is_none());
    }
    let expired_begin = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":backup}),
    )
    .await;
    let expired_handle = expired_begin.body["data"]["recovery"].as_str().unwrap();
    let expired_proof = mail.receive().await;
    expire_recovery(admin, expired_handle).await;
    let expired_mail = post(
        app,
        RECOVERY_COMPLETE,
        json!({
            "step":"prepare","recovery":expired_handle,"email_code":expired_proof,
        }),
    )
    .await;
    assert_eq!(expired_mail.status, StatusCode::UNAUTHORIZED);

    let expired_registration = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":backup}),
    )
    .await;
    let proof = mail.receive().await;
    let registration = post(app, RECOVERY_COMPLETE, json!({
        "step":"prepare","recovery":expired_registration.body["data"]["recovery"],"email_code":proof,
    })).await;
    assert_eq!(registration.status, StatusCode::OK, "{}", registration.body);
    let challenge = registration.body["data"]["registration"].as_str().unwrap();
    expire_recovery(admin, challenge).await;
    let key = SoftPasskey::new(true)
        .do_registration(
            Url::parse(ORIGIN).unwrap(),
            serde_json::from_value(registration.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    let expired_passkey = post(app, RECOVERY_COMPLETE, json!({
        "step":"replace","registration":challenge,"credential":key,"password": REPLACEMENT_PASSWORD,
    })).await;
    assert_eq!(expired_passkey.status, StatusCode::UNAUTHORIZED);

    let requested = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":backup}),
    )
    .await;
    assert_eq!(requested.status, StatusCode::ACCEPTED);
    let proof = mail.receive().await;
    assert!(!requested.body.to_string().contains(&proof));
    let handle = &requested.body["data"]["recovery"];
    let wrong = post(
        app,
        RECOVERY_COMPLETE,
        json!({"step":"prepare","recovery":handle,"email_code":"wrong"}),
    )
    .await;
    assert_eq!(wrong.status, StatusCode::UNAUTHORIZED);
    let prepare = json!({"step":"prepare","recovery":handle,"email_code":proof});
    let continued = post(app, RECOVERY_COMPLETE, prepare.clone()).await;
    assert_eq!(continued.status, StatusCode::OK, "{}", continued.body);
    assert_eq!(
        post(app, RECOVERY_COMPLETE, prepare).await.status,
        StatusCode::UNAUTHORIZED
    );
    assert!(!continued.headers.contains_key(header::SET_COOKIE));

    let mut replacement = SoftPasskey::new(true);
    let credential = replacement
        .do_registration(
            Url::parse(ORIGIN).unwrap(),
            serde_json::from_value(continued.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    let change = json!({"step":"replace","registration":continued.body["data"]["registration"],
                        "credential":credential,"password":REPLACEMENT_PASSWORD});
    let (first, second) = tokio::join!(
        post(app, RECOVERY_COMPLETE, change.clone()),
        post(app, RECOVERY_COMPLETE, change)
    );
    let (restored, replayed) = if first.status == StatusCode::OK {
        (first, second)
    } else {
        (second, first)
    };
    assert_eq!(restored.status, StatusCode::OK, "{}", restored.body);
    assert_eq!(replayed.status, StatusCode::UNAUTHORIZED);
    assert_eq!(restored.body["data"]["status"], "recovered");
    assert_ne!(restored.body["data"]["recovery_code"], backup);
    assert_eq!(
        read_cookie(&restored, "__Host-pos-owner", Some(0)),
        "__Host-pos-owner="
    );
    assert_eq!(
        read_cookie(&restored, "__Host-pos-owner-refresh", Some(0)),
        "__Host-pos-owner-refresh="
    );
    assert_eq!(
        send(app, Method::GET, ME, None, Some(access), Value::Null)
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        send(
            app,
            Method::POST,
            REFRESH,
            Some(ORIGIN),
            Some(refresh),
            Value::Null
        )
        .await
        .status,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        post(app, LOGIN, json!({"email":EMAIL,"password":PASSWORD}))
            .await
            .status,
        StatusCode::UNAUTHORIZED
    );
    let old = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":backup}),
    )
    .await;
    assert_eq!(old.status, StatusCode::ACCEPTED);
    assert!(mail.0.lock().unwrap().is_none());
    let limited = post(
        app,
        RECOVERY_START,
        json!({"email":EMAIL,"recovery_code":backup}),
    )
    .await;
    assert_eq!(limited.status, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(limited.headers[header::RETRY_AFTER], "900");
    let reset = owner_sign_in(app, &mut replacement, REPLACEMENT_PASSWORD).await;
    assert_eq!(reset.status, StatusCode::OK, "{}", reset.body);
    let new_access = read_cookie(&reset, "__Host-pos-owner", Some(900));
    let identity = send(app, Method::GET, ME, None, Some(new_access), Value::Null).await;
    assert_eq!(identity.body["data"]["user_id"], json!(owner));
    let version: i64 = sqlx::query_scalar(
        "SELECT credential_version FROM pos.owner_credentials WHERE user_id = $1",
    )
    .bind(owner)
    .fetch_one(admin)
    .await
    .unwrap();
    let retained_memberships: Vec<(Uuid, Uuid)> = sqlx::query_as(memberships)
        .bind(owner)
        .fetch_all(admin)
        .await
        .unwrap();
    assert_eq!(version, 2);
    assert_eq!(retained_memberships, prior_memberships);
    let recovered: i64 = sqlx::query_scalar("SELECT count(*) FROM pos_private.owner_auth_events WHERE user_id = $1 AND action = 'RECOVERY_COMPLETED'")
        .bind(owner).fetch_one(admin).await.unwrap();
    assert_eq!(recovered, 1);
}

#[tokio::test]
#[ignore = "requires disposable real PostgreSQL roles from core02_enrollment_postgres.py"]
async fn auth_startup_rejects_mixed_roles_and_direct_sensitive_column_grants() {
    let [
        mixed_enrollment,
        enrollment_column,
        device_column,
        owner_column,
    ] = [
        "CORE02_MIXED_ENROLLMENT_DSN",
        "CORE02_ENROLLMENT_COLUMN_DSN",
        "CORE02_DEVICE_COLUMN_DSN",
        "CORE02_OWNER_COLUMN_DSN",
    ]
    .map(|key| env::var(key).expect("misconfigured test DSN must be provisioned"));
    for login in [
        &mixed_enrollment,
        &enrollment_column,
        &device_column,
        &owner_column,
    ] {
        PgPool::connect(login)
            .await
            .expect("the misconfigured login still connects to PostgreSQL");
    }
    assert!(PgEnrollment::connect(&mixed_enrollment).await.is_err());
    assert!(PgEnrollment::connect(&enrollment_column).await.is_err());
    assert!(
        PgDeviceAuth::connect(&device_column, DEVICE_PEPPER)
            .await
            .is_err()
    );
    let factors = OwnerFactors::new(ORIGIN).unwrap();
    assert!(PgOwnerAuth::connect(&owner_column, factors).await.is_err());
}

#[tokio::test]
#[ignore = "requires disposable real PostgreSQL roles from core02_enrollment_postgres.py"]
async fn owner_passkey_sessions_devices_and_two_proof_recovery() {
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
    assert!(
        sqlx::query("SELECT pin_verifier FROM pos.employee_credentials")
            .execute(&restricted)
            .await
            .is_err()
    );
    let mail = Mail::default();
    let device = PgDeviceAuth::connect(&env::var("CORE02_DEVICE_DSN").unwrap(), DEVICE_PEPPER)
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
    exercise_scope_and_rotation(&app, &admin, account, &accepted).await;

    let challenge = password(&app).await;
    let credential = key
        .do_authentication(
            Url::parse(ORIGIN).unwrap(),
            serde_json::from_value(challenge.body["data"]["options"].clone()).unwrap(),
        )
        .unwrap();
    let second_session = post(
        &app,
        VERIFY,
        json!({"login":challenge.body["data"]["login"],"credential":credential}),
    )
    .await;
    assert_eq!(
        second_session.status,
        StatusCode::OK,
        "{}",
        second_session.body
    );
    read_cookie(&second_session, "__Host-pos-owner-refresh", Some(2_592_000));
    let header = second_session.headers[header::SET_COOKIE].to_str().unwrap();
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
    assert_stale_access_clears(&app, cookie).await;
    let events: Vec<String> = sqlx::query_scalar(
        "SELECT action FROM pos_private.owner_auth_events WHERE user_id = $1 ORDER BY occurred_at",
    )
    .bind(account)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(
        events,
        [
            "PASSKEY_ENROLLED",
            "SIGNED_IN",
            "STORE_SELECTED",
            "SESSION_ROTATED",
            "SESSION_ROTATED",
            "REFRESH_REUSED",
            "SIGNED_IN",
            "SIGNED_OUT",
        ]
    );
    assert!(
        sqlx::query("DELETE FROM pos_private.owner_auth_events")
            .execute(&restricted)
            .await
            .is_err()
    );

    for _ in 0..4 {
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

    exercise_recovery(&app, &admin, &mail, account, &mut key).await;
}
