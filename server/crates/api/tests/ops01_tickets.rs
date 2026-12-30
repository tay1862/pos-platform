use std::{env, time::Duration};

use argon2::{Argon2, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    http::{Method, Request, StatusCode, header},
};
use pos_application::{authentication::OpaqueToken, owner_factors::OwnerFactors};
use pos_infrastructure::{
    authorization::PgAuthorization,
    device_auth::{Activation, DeviceGrant, PgDeviceAuth},
    owner_auth::{LoginStep, PgOwnerAuth},
};
use serde_json::{Value, json};
use sqlx::PgPool;
use tower::ServiceExt;
use uuid::Uuid;
use webauthn_authenticator_rs::{WebauthnAuthenticator, softpasskey::SoftPasskey};
use webauthn_rs::prelude::Url;

#[path = "fin02/checkout.rs"]
mod checkout;
#[path = "ops03/production.rs"]
mod production;

const PEPPER: [u8; 32] = [41; 32];
const OWNER_ORIGIN: &str = "https://tickets.example.test";
const OWNER_EMAIL: &str = "tickets-owner@example.test";
const FIXTURE_PASSWORD: &str = "tickets-local-fixture-password";

fn fixture(number: u32) -> Uuid {
    Uuid::parse_str(&format!("00000000-0000-4000-8000-{number:012}")).unwrap()
}

async fn activate(
    admin: &PgPool,
    auth: &PgDeviceAuth,
    tenant: Uuid,
    store: Uuid,
    member: Uuid,
) -> DeviceGrant {
    let code = OpaqueToken::generate().unwrap();
    sqlx::query(
        "INSERT INTO pos.activation_codes
            (tenant_id,store_id,id,membership_id,token_hash,expires_at)
         VALUES ($1,$2,$3,$4,$5,now() + INTERVAL '15 minutes')",
    )
    .bind(tenant)
    .bind(store)
    .bind(Uuid::new_v4())
    .bind(member)
    .bind(code.hash().as_slice())
    .execute(admin)
    .await
    .unwrap();
    auth.activate(
        Activation {
            code: code.expose_for_delivery().to_string(),
            pin: "516209".to_owned(),
            name: "Synthetic ticket device".to_owned(),
            platform: "android".to_owned(),
        },
        "192.0.2.77".parse().unwrap(),
        Uuid::new_v4(),
    )
    .await
    .unwrap()
}

async fn owner_session(admin: &PgPool, auth: &PgOwnerAuth) -> String {
    let verifier = Argon2::default()
        .hash_password(FIXTURE_PASSWORD.as_bytes())
        .unwrap()
        .to_string();
    sqlx::query("UPDATE pos.owner_credentials SET password_verifier = $2 WHERE user_id = $1")
        .bind(fixture(910))
        .bind(verifier)
        .execute(admin)
        .await
        .unwrap();
    let peer = "192.0.2.78".parse().unwrap();
    let origin = Url::parse(OWNER_ORIGIN).unwrap();
    let mut key = SoftPasskey::new(true);
    let LoginStep::Setup { login, code, .. } = auth
        .login(OWNER_EMAIL, FIXTURE_PASSWORD.to_owned(), peer)
        .await
        .unwrap()
    else {
        panic!("expected passkey setup");
    };
    let (registration, options) = auth
        .start_enrollment(
            &login.expose_for_delivery(),
            &code.expose_for_delivery(),
            peer,
        )
        .await
        .unwrap();
    let credential = key.do_registration(origin.clone(), options).unwrap();
    auth.finish_enrollment(
        &registration.expose_for_delivery(),
        &credential,
        peer,
        Uuid::new_v4(),
    )
    .await
    .unwrap();
    let LoginStep::SignIn { login, options } = auth
        .login(OWNER_EMAIL, FIXTURE_PASSWORD.to_owned(), peer)
        .await
        .unwrap()
    else {
        panic!("expected passkey sign-in");
    };
    let credential = key.do_authentication(origin, options).unwrap();
    let grant = auth
        .verify(
            &login.expose_for_delivery(),
            &credential,
            peer,
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let access = grant.access.expose_for_delivery();
    auth.select_store(&access, fixture(901), fixture(903), Uuid::new_v4())
        .await
        .unwrap();
    access.to_string()
}

#[derive(Clone)]
enum Session {
    Owner { access: String, origin: bool },
    Native(String),
}

async fn send(
    app: &Router,
    session: &Session,
    method: Method,
    path: &str,
    input: Option<&Value>,
    idempotency_key: Option<&str>,
) -> (StatusCode, Value) {
    let mut request = Request::builder().method(method).uri(path);
    match session {
        Session::Owner { access, origin } => {
            request = request.header(header::COOKIE, format!("__Host-pos-owner={access}"));
            if *origin {
                request = request.header(header::ORIGIN, OWNER_ORIGIN);
            }
        }
        Session::Native(access) => {
            request = request.header(header::AUTHORIZATION, format!("Bearer {access}"));
        }
    }
    if let Some(key) = idempotency_key {
        request = request.header("idempotency-key", key);
    }
    let body = match input {
        Some(input) => {
            request = request.header(header::CONTENT_TYPE, "application/json");
            Body::from(input.to_string())
        }
        None => Body::empty(),
    };
    let response = app
        .clone()
        .oneshot(request.body(body).unwrap())
        .await
        .unwrap();
    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    let status = response.status();
    let body = to_bytes(response.into_body(), 262_144).await.unwrap();
    (status, serde_json::from_slice(&body).unwrap())
}

#[track_caller]
fn expect_status(response: (StatusCode, Value), expected: StatusCode) -> Value {
    assert_eq!(response.0, expected, "{}", response.1);
    assert!(Uuid::parse_str(response.1["request_id"].as_str().unwrap()).is_ok());
    response.1
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL from ops01_tickets_postgres.py"]
async fn named_tickets_atomic_rounds_concurrency_rename_replay_and_scope() {
    let admin = PgPool::connect(&env::var("OPS01_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("OPS01_DEVICE_DSN").unwrap(), PEPPER)
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("OPS01_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let owner_auth = PgOwnerAuth::connect(
        &env::var("OPS01_OWNER_DSN").unwrap(),
        OwnerFactors::new(OWNER_ORIGIN).unwrap(),
    )
    .await
    .unwrap();
    let app = Router::new()
        .merge(pos_api::catalog::routes(
            auth.clone(),
            Some(device.clone()),
            Some(owner_auth.clone()),
        ))
        .merge(pos_api::approvals::routes(
            auth.clone(),
            Some(device.clone()),
            Some(owner_auth.clone()),
        ))
        .merge(pos_api::registers::routes(
            auth.clone(),
            Some(device.clone()),
            Some(owner_auth.clone()),
        ))
        .merge(pos_api::tickets::routes(
            auth,
            Some(device.clone()),
            Some(owner_auth.clone()),
        ))
        .merge(pos_api::owner_auth::sessions(
            Some(device.clone()),
            Some(owner_auth.clone()),
        ));

    // Seed fixtures match ops01_tickets_postgres.py offset 901.
    let tenant = fixture(901);
    let _foreign_tenant = fixture(902);
    let store_a = fixture(903);
    let store_b = fixture(904);
    let _foreign_store = fixture(905);
    let staff_a_member = fixture(907);
    let kitchen_member = fixture(909);
    let staff_b_member = fixture(928);
    let narrow_member = fixture(930);
    let wings = fixture(918);
    let sold_out = fixture(919);
    let counter = fixture(920);
    let mod_extra = fixture(924);
    let unrouted = fixture(931);
    let station_a = fixture(912);
    let tax = fixture(917);
    let category = fixture(915);

    let staff_a = Session::Native(
        activate(&admin, &device, tenant, store_a, staff_a_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let staff_a2 = Session::Native(
        activate(&admin, &device, tenant, store_a, staff_a_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let staff_b = Session::Native(
        activate(&admin, &device, tenant, store_b, staff_b_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let kitchen = Session::Native(
        activate(&admin, &device, tenant, store_a, kitchen_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let narrowed = Session::Native(
        activate(&admin, &device, tenant, store_a, narrow_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let owner_token = owner_session(&admin, &owner_auth).await;
    let owner = Session::Owner {
        access: owner_token.clone(),
        origin: true,
    };
    let owner_no_origin = Session::Owner {
        access: owner_token,
        origin: false,
    };

    let snap_a = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let cat_ver = snap_a["data"]["catalog_version"].as_i64().unwrap();
    let route_ver = snap_a["data"]["routing_version"].as_i64().unwrap();
    let cat_ver_2 = cat_ver + 2;
    let snap_b = expect_status(
        send(
            &app,
            &staff_b,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let cat_ver_b = snap_b["data"]["catalog_version"].as_i64().unwrap();
    let route_ver_b = snap_b["data"]["routing_version"].as_i64().unwrap();

    // TKT-01: Failed create commits zero tickets.
    let bad_cases = vec![
        (
            StatusCode::CONFLICT,
            "PRICE_CHANGED",
            json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "Failed Price",
                "catalog_version": cat_ver,
                "items": [{
                    "product_id": wings,
                    "quantity": 1,
                    "expected_unit_price_lak": 35000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": [mod_extra]
                }]
            }),
        ),
        (
            StatusCode::CONFLICT,
            "ROUTE_CHANGED",
            json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "Failed Route",
                "catalog_version": cat_ver,
                "items": [{
                    "product_id": unrouted,
                    "quantity": 1,
                    "expected_unit_price_lak": 15000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": []
                }]
            }),
        ),
        (
            StatusCode::CONFLICT,
            "PRODUCT_UNAVAILABLE",
            json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "Failed SoldOut",
                "catalog_version": cat_ver,
                "items": [{
                    "product_id": sold_out,
                    "quantity": 1,
                    "expected_unit_price_lak": 20000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": []
                }]
            }),
        ),
        (
            StatusCode::UNPROCESSABLE_ENTITY,
            "BUSINESS_RULE_VIOLATION",
            json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "Failed Modifier",
                "catalog_version": cat_ver,
                "items": [{
                    "product_id": wings,
                    "quantity": 1,
                    "expected_unit_price_lak": 35000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": []
                }]
            }),
        ),
    ];
    for (expected_status, expected_code, payload) in bad_cases {
        let body = expect_status(
            send(
                &app,
                &staff_a,
                Method::POST,
                "/v1/tickets",
                Some(&payload),
                None,
            )
            .await,
            expected_status,
        );
        assert_eq!(body["error"]["code"], expected_code, "{body}");
    }
    let ticket_count: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.tickets WHERE (tenant_id, store_id) = ($1, $2)",
    )
    .bind(tenant)
    .bind(store_a)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(ticket_count, 0, "failed create must leave zero tickets");

    // Mismatched Idempotency-Key header returns 400.
    let mismatch_cmd = Uuid::new_v4();
    let other_key = Uuid::new_v4().to_string();
    let mismatch_body = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&json!({
                "command_id": mismatch_cmd,
                "ticket_id": Uuid::new_v4(),
                "name": "Header Mismatch",
                "catalog_version": cat_ver,
                "items": [{
                    "product_id": counter,
                    "quantity": 1,
                    "expected_unit_price_lak": 10000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": []
                }]
            })),
            Some(&other_key),
        )
        .await,
        StatusCode::BAD_REQUEST,
    );
    assert_eq!(mismatch_body["error"]["code"], "INVALID_REQUEST");

    // TKT-01: Atomic create with Lao name + modifier + no-production counter item.
    let ticket_id = Uuid::parse_str("11111111-1111-4111-8111-1111111101ab").unwrap();
    let create_cmd = Uuid::new_v4();
    let create_payload = json!({
        "command_id": create_cmd,
        "ticket_id": ticket_id,
        "name": "  ສາລາ 05  ",
        "catalog_version": cat_ver,
        "items": [
            {
                "product_id": wings,
                "quantity": 2,
                "expected_unit_price_lak": 37000,
                "expected_route_version": route_ver,
                "modifier_option_ids": [mod_extra],
                "note": " ບໍ່ເອົາເຜັດ "
            },
            {
                "product_id": counter,
                "quantity": 1,
                "expected_unit_price_lak": 10000,
                "expected_route_version": route_ver,
                "modifier_option_ids": []
            }
        ]
    });
    let cmd_str = create_cmd.to_string();
    let created = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&create_payload),
            Some(&cmd_str),
        )
        .await,
        StatusCode::CREATED,
    );
    let data = &created["data"];
    assert_eq!(data["status"], "committed");
    assert_eq!(data["ticket_id"], ticket_id.to_string());
    assert_eq!(data["short_id"], "#01AB");
    assert_eq!(data["name"], "ສາລາ 05");
    assert_eq!(data["ticket_version"], 1);
    assert_eq!(data["round_no"], 1);
    assert_eq!(data["added_unit_count"], 3);
    assert_eq!(data["production_jobs_created"], 2);
    assert_eq!(data["added_total_lak"], 84000);
    assert_eq!(data["ticket_total_lak"], 84000);
    assert_eq!(data["lines"][0]["station_id"], station_a.to_string());
    assert!(data["lines"][1]["station_id"].is_null());

    // SYN-02: Exact replay returns identical receipt with no extra event or row.
    let replayed = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&create_payload),
            Some(&cmd_str),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(replayed["data"], created["data"]);
    let event_count: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.store_event_stream WHERE (tenant_id, store_id, aggregate_id) = ($1, $2, $3)",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(ticket_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(event_count, 1);

    // SYN-02: Reused command_id with changed payload conflicts; different store/actor conflicts.
    let mut altered = create_payload.clone();
    altered["name"] = json!("Different");
    let conflict = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&altered),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(conflict["error"]["code"], "IDEMPOTENCY_CONFLICT");

    let cross_store_payload = json!({
        "command_id": create_cmd,
        "ticket_id": Uuid::new_v4(),
        "name": "Store B Ticket",
        "catalog_version": cat_ver_b,
        "items": [{
            "product_id": wings,
            "quantity": 1,
            "expected_unit_price_lak": 32000,
            "expected_route_version": route_ver_b,
            "modifier_option_ids": [mod_extra]
        }]
    });
    let cross_store_conflict = expect_status(
        send(
            &app,
            &staff_b,
            Method::POST,
            "/v1/tickets",
            Some(&cross_store_payload),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(
        cross_store_conflict["error"]["code"],
        "IDEMPOTENCY_CONFLICT"
    );
    let store_b_tickets: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.tickets WHERE (tenant_id, store_id) = ($1, $2)",
    )
    .bind(tenant)
    .bind(store_b)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(
        store_b_tickets, 0,
        "cross-store idempotency conflict must roll back store_b ticket"
    );

    // Duplicate active name warning returns existing ticket details; allow_duplicate_name permits it.
    let dup_payload = json!({
        "command_id": Uuid::new_v4(),
        "ticket_id": Uuid::new_v4(),
        "name": "ສາລາ 05",
        "catalog_version": cat_ver,
        "items": [{
            "product_id": counter,
            "quantity": 1,
            "expected_unit_price_lak": 10000,
            "expected_route_version": route_ver,
            "modifier_option_ids": []
        }]
    });
    let dup_res = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&dup_payload),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(dup_res["error"]["code"], "DUPLICATE_TICKET_NAME");
    assert_eq!(
        dup_res["error"]["details"][0]["existing_ticket_id"],
        ticket_id.to_string()
    );
    assert_eq!(dup_res["error"]["details"][0]["existing_short_id"], "#01AB");

    // Concurrent duplicate-name creates: exactly one 201 and one 409 DUPLICATE_TICKET_NAME.
    let race_name = "VIP Race";
    let r1 = json!({
        "command_id": Uuid::new_v4(),
        "ticket_id": Uuid::new_v4(),
        "name": race_name,
        "catalog_version": cat_ver,
        "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
    });
    let r2 = json!({
        "command_id": Uuid::new_v4(),
        "ticket_id": Uuid::new_v4(),
        "name": "  vip race ",
        "catalog_version": cat_ver,
        "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
    });
    let (res1, res2) = tokio::join!(
        send(&app, &staff_a, Method::POST, "/v1/tickets", Some(&r1), None),
        send(
            &app,
            &staff_a2,
            Method::POST,
            "/v1/tickets",
            Some(&r2),
            None
        ),
    );
    let statuses = [res1.0, res2.0];
    assert!(
        statuses.contains(&StatusCode::CREATED) && statuses.contains(&StatusCode::CONFLICT),
        "expected one 201 and one 409, got {statuses:?}"
    );
    let conflict_body = if res1.0 == StatusCode::CONFLICT {
        res1.1
    } else {
        res2.1
    };
    assert_eq!(conflict_body["error"]["code"], "DUPLICATE_TICKET_NAME");

    // Explicit allow_duplicate_name succeeds and disambiguates by short_id.
    let dup_allowed_id = Uuid::parse_str("22222222-2222-4222-8222-2222222201ac").unwrap();
    let dup_allowed = json!({
        "command_id": Uuid::new_v4(),
        "ticket_id": dup_allowed_id,
        "name": "ສາລາ 05",
        "allow_duplicate_name": true,
        "catalog_version": cat_ver,
        "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
    });
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&dup_allowed),
            None,
        )
        .await,
        StatusCode::CREATED,
    );

    // Search by Lao name and by short_id suffix.
    let list_by_short = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/tickets?query=%2301ab",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        list_by_short["data"]["tickets"].as_array().unwrap().len(),
        1
    );
    assert_eq!(
        list_by_short["data"]["tickets"][0]["ticket_id"],
        ticket_id.to_string()
    );

    // Set bill_requested=true and run two concurrent appends from expected_version=1 (SYN-01).
    sqlx::query("UPDATE pos.tickets SET bill_requested = true WHERE (tenant_id, store_id, id) = ($1, $2, $3)")
        .bind(tenant)
        .bind(store_a)
        .bind(ticket_id)
        .execute(&admin)
        .await
        .unwrap();
    let a1 = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "catalog_version": cat_ver,
        "items": [{ "product_id": counter, "quantity": 2, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
    });
    let a2 = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "catalog_version": cat_ver,
        "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
    });
    let rounds_path = format!("/v1/tickets/{ticket_id}/rounds");
    let (ar1, ar2) = tokio::join!(
        send(&app, &staff_a, Method::POST, &rounds_path, Some(&a1), None,),
        send(&app, &staff_a2, Method::POST, &rounds_path, Some(&a2), None,),
    );
    let av1 = expect_status(ar1, StatusCode::OK);
    let av2 = expect_status(ar2, StatusCode::OK);
    assert_eq!(av1["data"]["bill_requested"], false);
    assert_eq!(av2["data"]["bill_requested"], false);
    let mut round_nos = vec![
        av1["data"]["round_no"].as_i64().unwrap(),
        av2["data"]["round_no"].as_i64().unwrap(),
    ];
    round_nos.sort();
    assert_eq!(round_nos, vec![2, 3]);
    let detail_after_append = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{ticket_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(detail_after_append["data"]["version"], 3);
    assert_eq!(detail_after_append["data"]["gross_total_lak"], 114000);
    assert_eq!(detail_after_append["data"]["active_unit_count"], 6);
    assert_eq!(detail_after_append["data"]["bill_requested"], false);

    // ADM-02: Change branch price and tax profile; round 1 snapshot stays immutable.
    let price_edit = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "data": { "kind": "override", "price_lak": 40000 }
    });
    expect_status(
        send(
            &app,
            &owner,
            Method::PUT,
            &format!("/v1/products/{wings}/store-price"),
            Some(&price_edit),
            None,
        )
        .await,
        StatusCode::OK,
    );
    let tax_edit = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "data": { "name": "Updated tax", "rate_bps": 1000, "inclusive": true, "rounding_policy": "synthetic_half_up" }
    });
    expect_status(
        send(
            &app,
            &owner,
            Method::PATCH,
            &format!("/v1/tax-profiles/{tax}"),
            Some(&tax_edit),
            None,
        )
        .await,
        StatusCode::OK,
    );
    let snap_a2 = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(snap_a2["data"]["catalog_version"], cat_ver_2);
    let stale_after_price = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 3,
                "catalog_version": cat_ver_2,
                "items": [{
                    "product_id": wings,
                    "quantity": 1,
                    "expected_unit_price_lak": 37000,
                    "expected_route_version": route_ver,
                    "modifier_option_ids": [mod_extra]
                }]
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(stale_after_price["error"]["code"], "PRICE_CHANGED");
    let detail_immutable = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{ticket_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let wings_line = detail_immutable["data"]["rounds"][0]["lines"]
        .as_array()
        .unwrap()
        .iter()
        .find(|line| line["product_id"] == wings.to_string())
        .expect("wings line present in round 1");
    assert_eq!(wings_line["unit_price_lak"], 37000);
    assert_eq!(wings_line["tax_snapshot"]["rate_bps"], 700);
    assert_eq!(detail_immutable["data"]["gross_total_lak"], 114000);

    // TKT-03: Rename requires exact expected_version and emits ticket.renamed.
    let stale_rename = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rename"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 1,
                "name": "Stale Rename"
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(stale_rename["error"]["code"], "VERSION_CONFLICT");

    let rename_cmd = Uuid::new_v4();
    let rename_payload = json!({
        "command_id": rename_cmd,
        "expected_version": 3,
        "name": "VIP Window"
    });
    let renamed = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rename"),
            Some(&rename_payload),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(renamed["data"]["name"], "VIP Window");
    assert_eq!(renamed["data"]["ticket_version"], 4);
    assert_eq!(renamed["data"]["ticket_id"], ticket_id.to_string());
    let renamed_replay = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rename"),
            Some(&rename_payload),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(renamed_replay["data"], renamed["data"]);

    // Stale append from version 3 after intervening rename (version 4) MUST fail!
    let stale_after_rename = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 3,
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(stale_after_rename["error"]["code"], "VERSION_CONFLICT");

    // Stale append from version 4 after CHECKOUT returns TICKET_LOCKED; after CLOSED returns VERSION_CONFLICT.
    sqlx::query(
        "UPDATE pos.tickets SET status = 'CHECKOUT' WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(ticket_id)
    .execute(&admin)
    .await
    .unwrap();
    let locked = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 4,
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(locked["error"]["code"], "TICKET_LOCKED");

    // Close ticket; append returns VERSION_CONFLICT and its name can be reused freely.
    sqlx::query("UPDATE pos.tickets SET status = 'CLOSED', closed_at = now() WHERE (tenant_id, store_id, id) = ($1, $2, $3)")
        .bind(tenant)
        .bind(store_a)
        .bind(ticket_id)
        .execute(&admin)
        .await
        .unwrap();
    let closed_append = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{ticket_id}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 4,
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(closed_append["error"]["code"], "VERSION_CONFLICT");

    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "VIP Window",
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CREATED,
    );

    // Stale append blocked when ticket_adjustments exist on the ticket.
    let adj_ticket = Uuid::new_v4();
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": adj_ticket,
                "name": "Adjusted Ticket",
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{adj_ticket}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 1,
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::OK,
    );
    sqlx::query(
        "INSERT INTO pos.ticket_adjustments (tenant_id, store_id, id, origin_ticket_id, kind, amount, policy_snapshot, actor_id)
         VALUES ($1, $2, $3, $4, 'DISCOUNT', 1000, '{}'::jsonb, $5)",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(Uuid::new_v4())
    .bind(adj_ticket)
    .bind(staff_a_member)
    .execute(&admin)
    .await
    .unwrap();
    let stale_after_adj = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{adj_ticket}/rounds"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 1,
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(stale_after_adj["error"]["code"], "VERSION_CONFLICT");

    // SEC-01 & SEC-02: Kitchen denied on every ticket/preset endpoint; Staff narrowed denied create; cross-store 404.
    let kitchen_checks = [
        (Method::GET, "/v1/tickets".to_owned(), None),
        (Method::GET, format!("/v1/tickets/{ticket_id}"), None),
        (
            Method::POST,
            "/v1/tickets".to_owned(),
            Some(dup_payload.clone()),
        ),
        (
            Method::POST,
            format!("/v1/tickets/{ticket_id}/rounds"),
            Some(a1),
        ),
        (
            Method::POST,
            format!("/v1/tickets/{ticket_id}/rename"),
            Some(rename_payload),
        ),
        (Method::GET, "/v1/ticket-name-presets".to_owned(), None),
    ];
    for (method, path, body) in kitchen_checks {
        let res = expect_status(
            send(&app, &kitchen, method, &path, body.as_ref(), None).await,
            StatusCode::FORBIDDEN,
        );
        assert_eq!(res["error"]["code"], "PERMISSION_DENIED");
    }
    let narrowed_create = expect_status(
        send(
            &app,
            &narrowed,
            Method::POST,
            "/v1/tickets",
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "ticket_id": Uuid::new_v4(),
                "name": "Denied",
                "catalog_version": cat_ver_2,
                "items": [{ "product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000, "expected_route_version": route_ver, "modifier_option_ids": [] }]
            })),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(narrowed_create["error"]["code"], "PERMISSION_DENIED");
    let cross_store_get = expect_status(
        send(
            &app,
            &staff_b,
            Method::GET,
            &format!("/v1/tickets/{ticket_id}"),
            None,
            None,
        )
        .await,
        StatusCode::NOT_FOUND,
    );
    assert_eq!(cross_store_get["error"]["code"], "RESOURCE_NOT_FOUND");

    // Verify all emitted ticket events carry strictly OWNER/STAFF audience and zero Kitchen audience.
    let bad_audiences: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.store_event_stream
         WHERE tenant_id = $1 AND store_id = $2
           AND event_type IN ('ticket.created', 'ticket.updated', 'ticket.renamed')
           AND audience <> '{\"roles\":[\"OWNER\",\"STAFF\"],\"capability\":\"ticket.read_all\"}'::jsonb",
    )
    .bind(tenant)
    .bind(store_a)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(bad_audiences, 0);

    // Presets: Owner creates/updates (Origin required); Staff reads active-only; Kitchen denied.
    let preset_id = Uuid::new_v4();
    let preset_create_cmd = Uuid::new_v4();
    let preset_create = json!({
        "command_id": preset_create_cmd,
        "id": preset_id,
        "name": "ສາລາ 01",
        "sort_order": 1,
        "active": true
    });
    expect_status(
        send(
            &app,
            &owner_no_origin,
            Method::POST,
            "/v1/ticket-name-presets",
            Some(&preset_create),
            None,
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/ticket-name-presets",
            Some(&preset_create),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let preset_created = expect_status(
        send(
            &app,
            &owner,
            Method::POST,
            "/v1/ticket-name-presets",
            Some(&preset_create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(preset_created["data"]["version"], 1);
    let preset_replay = expect_status(
        send(
            &app,
            &owner,
            Method::POST,
            "/v1/ticket-name-presets",
            Some(&preset_create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(preset_replay["data"], preset_created["data"]);

    // Duplicate preset name fails with 409 DUPLICATE_TICKET_NAME.
    let dup_preset = expect_status(
        send(
            &app,
            &owner,
            Method::POST,
            "/v1/ticket-name-presets",
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "id": Uuid::new_v4(),
                "name": "  ສາລາ 01 ",
                "sort_order": 2,
                "active": true
            })),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(dup_preset["error"]["code"], "DUPLICATE_TICKET_NAME");

    // Deactivate preset; Staff active-only list hides it and include_inactive=true is 403 for Staff.
    let preset_updated = expect_status(
        send(
            &app,
            &owner,
            Method::PATCH,
            &format!("/v1/ticket-name-presets/{preset_id}"),
            Some(&json!({
                "command_id": Uuid::new_v4(),
                "expected_version": 1,
                "name": "ສາລາ 01 (Closed)",
                "sort_order": 5,
                "active": false
            })),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(preset_updated["data"]["version"], 2);
    assert_eq!(preset_updated["data"]["active"], false);

    let staff_presets = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/ticket-name-presets",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(staff_presets["data"].as_array().unwrap().len(), 0);
    expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/ticket-name-presets?include_inactive=true",
            None,
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let owner_presets = expect_status(
        send(
            &app,
            &owner,
            Method::GET,
            "/v1/ticket-name-presets?include_inactive=true",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(owner_presets["data"].as_array().unwrap().len(), 1);

    // Silence unused fixture lint warning cleanly while confirming category fixture exists.
    assert!(!category.is_nil());
    let outbox_count: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.outbox_events o
         JOIN pos.store_event_stream e
           ON (e.tenant_id, e.store_id, e.event_id) = (o.tenant_id, o.store_id, o.event_id)
         WHERE o.tenant_id = $1 AND o.store_id = $2
           AND e.event_type IN ('ticket.created', 'ticket.updated', 'ticket.renamed')
           AND o.consumer = 'store_notifications'",
    )
    .bind(tenant)
    .bind(store_a)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert!(
        outbox_count >= 7,
        "expected >= 7 ticket outbox events, got {outbox_count}"
    );

    // Ensure pagination works cleanly with limit=2 and after cursor.
    let page1 = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/tickets?status=all&limit=2",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(page1["data"]["tickets"].as_array().unwrap().len(), 2);
    let next_cursor = page1["data"]["next"].as_str().unwrap();
    let page2 = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets?status=all&limit=2&after={next_cursor}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let page2_ids: Vec<&str> = page2["data"]["tickets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["ticket_id"].as_str().unwrap())
        .collect();
    assert!(!page2_ids.contains(&next_cursor));
    assert!(!page2_ids.is_empty());

    let current_catalog = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let append_during_read = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "catalog_version": current_catalog["data"]["catalog_version"],
        "items": [{
            "product_id": counter,
            "quantity": 1,
            "expected_unit_price_lak": 10000,
            "expected_route_version": current_catalog["data"]["routing_version"],
            "modifier_option_ids": []
        }]
    });
    assert_consistent_ticket_read(&app, &admin, &staff_a, dup_allowed_id, &append_during_read)
        .await;

    let latest_change: String = sqlx::query_scalar(
        "SELECT to_char(committed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
         FROM pos.store_event_stream
         WHERE (tenant_id, store_id, aggregate_id) = ($1, $2, $3)
         ORDER BY aggregate_version DESC, cursor DESC LIMIT 1",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(dup_allowed_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    let changed = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/tickets?query=%2301ac",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let first = &changed["data"]["tickets"][0];
    assert_eq!(first["ticket_id"], dup_allowed_id.to_string());
    assert_eq!(first["version"], 2);
    assert_eq!(first["last_changed_at"], latest_change);

    let colliding_id = Uuid::parse_str("33333333-3333-4333-8333-3333333301ac").unwrap();
    let mut colliding_create = dup_allowed.clone();
    colliding_create["command_id"] = json!(Uuid::new_v4());
    colliding_create["ticket_id"] = json!(colliding_id);
    colliding_create["catalog_version"] = current_catalog["data"]["catalog_version"].clone();
    let collision = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&colliding_create),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(collision["error"]["code"], "DUPLICATE_TICKET_NAME");
    assert_eq!(
        collision["error"]["details"][0]["existing_short_id"],
        "#01AC"
    );

    colliding_create["command_id"] = json!(Uuid::new_v4());
    colliding_create["name"] = json!("Different Active Label");
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&colliding_create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let colliding_rename = json!({
        "command_id": Uuid::new_v4(),
        "expected_version": 1,
        "name": dup_allowed["name"],
        "allow_duplicate_name": true
    });
    let rename_rejected = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{colliding_id}/rename"),
            Some(&colliding_rename),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(rename_rejected["error"]["code"], "DUPLICATE_TICKET_NAME");
    println!("PASS list exposes the last committed ticket change and duplicate names disambiguate");

    println!(
        "PASS OPS-01 atomic tickets, concurrent appends, rename, replay, presets, immutability and scope"
    );

    production::verify(production::Fixture {
        app: &app,
        admin: &admin,
        device: &device,
        owner: &owner,
        owner_no_origin: &owner_no_origin,
        staff: &staff_a,
        other_staff: &staff_b,
        unassigned_kitchen: &kitchen,
    })
    .await;

    // TKT-09: actual bill request, exact retry, role/store fences, conflicting
    // concurrent requests, and subsequent append invalidation.
    // OPS-03 revokes the earlier Kitchen membership epoch. Use a fresh valid
    // Kitchen session to prove the role denial rather than a stale-session 401.
    let current_kitchen = Session::Native(
        activate(&admin, &device, tenant, store_a, kitchen_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let bill_path = format!("/v1/tickets/{colliding_id}/bill-request");
    let bill = json!({"command_id": Uuid::new_v4(), "expected_version": 1});
    expect_status(
        send(
            &app,
            &current_kitchen,
            Method::POST,
            &bill_path,
            Some(&bill),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        send(&app, &staff_b, Method::POST, &bill_path, Some(&bill), None).await,
        StatusCode::NOT_FOUND,
    );
    let before = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{colliding_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(before["data"]["version"], 1);
    assert_eq!(before["data"]["bill_requested"], false);
    let second_bill = json!({"command_id": Uuid::new_v4(), "expected_version": 1});
    let (first, second) = tokio::join!(
        send(&app, &staff_a, Method::POST, &bill_path, Some(&bill), None),
        send(
            &app,
            &staff_a2,
            Method::POST,
            &bill_path,
            Some(&second_bill),
            None
        ),
    );
    let (winner_payload, winner, loser) = if first.0 == StatusCode::OK {
        (&bill, first, second)
    } else {
        (&second_bill, second, first)
    };
    let committed = expect_status(winner, StatusCode::OK);
    let rejected = expect_status(loser, StatusCode::CONFLICT);
    assert_eq!(rejected["error"]["code"], "VERSION_CONFLICT");
    assert_eq!(committed["data"]["ticket_version"], 2);
    assert_eq!(committed["data"]["bill_requested"], true);
    let replay = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &bill_path,
            Some(winner_payload),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(replay["data"], committed["data"]);
    let changed_payload =
        json!({"command_id": winner_payload["command_id"], "expected_version": 2});
    let mismatch = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &bill_path,
            Some(&changed_payload),
            None,
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(mismatch["error"]["code"], "IDEMPOTENCY_CONFLICT");
    let count: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.store_event_stream e
         JOIN pos.outbox_events o ON (o.tenant_id, o.store_id, o.event_id) = (e.tenant_id, e.store_id, e.event_id)
         WHERE (e.tenant_id, e.store_id, e.aggregate_id) = ($1, $2, $3)
           AND e.event_type = 'ticket.updated' AND e.payload->>'change' = 'bill_requested'",
    ).bind(tenant).bind(store_a).bind(colliding_id).fetch_one(&admin).await.unwrap();
    assert_eq!(count, 1);
    let after = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{colliding_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(after["data"]["bill_requested"], true);
    assert_eq!(
        after["data"]["gross_total_lak"],
        before["data"]["gross_total_lak"]
    );
    assert_eq!(
        after["data"]["active_unit_count"],
        before["data"]["active_unit_count"]
    );
    let catalog = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let append = json!({
        "command_id": Uuid::new_v4(), "expected_version": 2,
        "catalog_version": catalog["data"]["catalog_version"],
        "items": [{"product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000,
        "expected_route_version": catalog["data"]["routing_version"], "modifier_option_ids": []}]
    });
    let appended = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{colliding_id}/rounds"),
            Some(&append),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(appended["data"]["ticket_version"], 3);
    assert_eq!(appended["data"]["bill_requested"], false);
    let retry = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &bill_path,
            Some(winner_payload),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(retry["data"], committed["data"]);
    let current = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{colliding_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(current["data"]["bill_requested"], false);
    assert_eq!(current["data"]["version"], 3);
    println!(
        "PASS TKT-09 bill flag, same-version race, exact replay, audience, append invalidation"
    );
    // TKT-08: Owner full void preserves served job history and cancels outstanding jobs.
    let void_id = Uuid::new_v4();
    let create = json!({
        "command_id": Uuid::new_v4(), "ticket_id": void_id,
        "name": "Synthetic void flow", "catalog_version": catalog["data"]["catalog_version"],
        "items": [
            {"product_id": wings, "quantity": 3, "expected_unit_price_lak": 42000,
             "expected_route_version": catalog["data"]["routing_version"], "modifier_option_ids": [mod_extra]},
            {"product_id": counter, "quantity": 1, "expected_unit_price_lak": 10000,
             "expected_route_version": catalog["data"]["routing_version"], "modifier_option_ids": []}
        ]
    });
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let job_ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT j.id FROM pos.production_jobs j JOIN pos.order_units u
         ON (u.tenant_id,u.store_id,u.id)=(j.tenant_id,j.store_id,j.order_unit_id)
         WHERE (u.tenant_id,u.store_id,u.current_ticket_id)=($1,$2,$3) ORDER BY j.id",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(void_id)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(job_ids.len(), 3);
    for (job, version, action) in [
        (job_ids[0], 1, "start"),
        (job_ids[0], 2, "ready"),
        (job_ids[0], 3, "served"),
        (job_ids[1], 1, "start"),
    ] {
        let job_command = json!({"command_id": Uuid::new_v4(), "expected_version": version});
        expect_status(
            send(
                &app,
                &owner,
                Method::POST,
                &format!("/v1/jobs/{job}/{action}"),
                Some(&job_command),
                None,
            )
            .await,
            StatusCode::OK,
        );
    }
    let path = format!("/v1/tickets/{void_id}/void");
    let payload = json!({"command_id": Uuid::new_v4(), "expected_version": 1, "confirmed": true, "reason": " ຍົກເລີກ QA "});
    expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&payload), None).await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        send(
            &app,
            &owner_no_origin,
            Method::POST,
            &path,
            Some(&payload),
            None,
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let unconfirmed = json!({"command_id": Uuid::new_v4(), "expected_version": 1, "confirmed": false, "reason": "QA"});
    expect_status(
        send(&app, &owner, Method::POST, &path, Some(&unconfirmed), None).await,
        StatusCode::BAD_REQUEST,
    );
    let stale = json!({"command_id": Uuid::new_v4(), "expected_version": 2, "confirmed": true, "reason": "QA"});
    expect_status(
        send(&app, &owner, Method::POST, &path, Some(&stale), None).await,
        StatusCode::CONFLICT,
    );
    let voided = expect_status(
        send(&app, &owner, Method::POST, &path, Some(&payload), None).await,
        StatusCode::OK,
    );
    assert_eq!(voided["data"]["ticket_status"], "VOIDED");
    assert_eq!(voided["data"]["voided_unit_count"], 4);
    assert_eq!(voided["data"]["cancelled_job_count"], 2);
    let replayed = expect_status(
        send(&app, &owner, Method::POST, &path, Some(&payload), None).await,
        StatusCode::OK,
    );
    assert_eq!(replayed["data"], voided["data"]);
    let states: Vec<(Uuid, String, i64)> = sqlx::query_as(
        "SELECT id,status,version FROM pos.production_jobs WHERE id=ANY($1) ORDER BY id",
    )
    .bind(&job_ids)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(
        states,
        vec![
            (job_ids[0], "SERVED".to_owned(), 4),
            (job_ids[1], "CANCELLED".to_owned(), 3),
            (job_ids[2], "CANCELLED".to_owned(), 2)
        ]
    );
    let units: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.order_units WHERE (tenant_id,store_id,current_ticket_id)=($1,$2,$3)
         AND voided_at IS NOT NULL AND void_reason='ຍົກເລີກ QA'"
    ).bind(tenant).bind(store_a).bind(void_id).fetch_one(&admin).await.unwrap();
    assert_eq!(units, 4);
    let payments: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.payments WHERE (tenant_id,store_id,ticket_id)=($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(void_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(payments, 0);
    let cancellation_events: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM pos.production_events WHERE job_id=ANY($1) AND to_status='CANCELLED' AND reason='ຍົກເລີກ QA'"
    ).bind(&job_ids).fetch_one(&admin).await.unwrap();
    assert_eq!(cancellation_events, 2);
    let detail = expect_status(
        send(
            &app,
            &owner,
            Method::GET,
            &format!("/v1/tickets/{void_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(detail["data"]["status"], "VOIDED");
    assert_eq!(detail["data"]["active_unit_count"], 0);
    assert_eq!(detail["data"]["gross_total_lak"], 0);
    println!(
        "PASS TKT-08 confirmed Owner void, retained served history, two cancelled jobs, stable units, no money"
    );
    // TKT-07: cancel waiting and counter-only units, then exact mixed
    // started/counter approval consumed atomically with the unit writes.
    let cancel_id = Uuid::new_v4();
    let create = json!({
        "command_id": Uuid::new_v4(), "ticket_id": cancel_id,
        "name": "Synthetic cancellation flow", "catalog_version": catalog["data"]["catalog_version"],
        "items": [
            {"product_id": wings, "quantity": 2, "expected_unit_price_lak": 42000,
             "expected_route_version": catalog["data"]["routing_version"], "modifier_option_ids": [mod_extra]},
            {"product_id": counter, "quantity": 2, "expected_unit_price_lak": 10000,
             "expected_route_version": catalog["data"]["routing_version"], "modifier_option_ids": []}
        ]
    });
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let selected: Vec<(Uuid,Option<Uuid>,Option<i64>)> = sqlx::query_as(
        "SELECT u.id,j.id,j.version FROM pos.order_units u LEFT JOIN pos.production_jobs j
         ON (u.tenant_id,u.store_id,u.id)=(j.tenant_id,j.store_id,j.order_unit_id)
         WHERE (u.tenant_id,u.store_id,u.current_ticket_id)=($1,$2,$3) ORDER BY j.id NULLS LAST,u.id"
    ).bind(tenant).bind(store_a).bind(cancel_id).fetch_all(&admin).await.unwrap();
    assert_eq!(selected.len(), 4);
    let unit = |row: (Uuid, Option<Uuid>, Option<i64>)| json!({"unit_id": row.0, "job_id": row.1, "job_version": row.2});
    let path = format!("/v1/tickets/{cancel_id}/cancel-units");
    let waiting_payload = json!({"command_id": Uuid::new_v4(), "expected_version": 1,
        "reason": "Waiting cancellation", "units": [unit(selected[0]),unit(selected[2])]});
    expect_status(
        send(
            &app,
            &current_kitchen,
            Method::POST,
            &path,
            Some(&waiting_payload),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let waiting = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &path,
            Some(&waiting_payload),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(waiting["data"]["cancelled_job_count"], 1);
    assert_eq!(waiting["data"]["waiting_gross_lak"], 52000);
    assert!(waiting["data"]["started_gross_lak"].is_null());
    assert_eq!(waiting["data"]["ticket_version"], 2);
    let start_job = selected[1].1.unwrap();
    expect_status(
        send(
            &app,
            &owner,
            Method::POST,
            &format!("/v1/jobs/{start_job}/start"),
            Some(&json!({"command_id": Uuid::new_v4(), "expected_version": 1})),
            None,
        )
        .await,
        StatusCode::OK,
    );
    let started = (selected[1].0, selected[1].1, Some(2));
    let operation = json!({"target_id": cancel_id, "target_version":2, "reason":"Started mixed cancellation",
        "units":[unit(started),unit(selected[3])]});
    let mut request = json!({"command_id": Uuid::new_v4(),"expected_version":2,
        "reason":operation["reason"],"units":operation["units"]});
    let denied = expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&request), None).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(denied["error"]["code"], "APPROVAL_EXPIRED");
    let approved = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/approvals",
            Some(&json!({"command_id":Uuid::new_v4(),"operation":operation})),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let approval_id = approved["data"]["approval_id"].as_str().unwrap();
    let approvals = expect_status(
        send(&app, &owner, Method::GET, "/v1/approvals", None, None).await,
        StatusCode::OK,
    );
    let approval = approvals["data"]["approvals"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["approval_id"] == approval_id)
        .expect("Owner sees exact approval");
    expect_status(send(&app,&owner,Method::POST,&format!("/v1/approvals/{approval_id}/decision"),
        Some(&json!({"command_id":Uuid::new_v4(),"payload_hash":approval["payload_hash"],"decision":"approve"})),None).await,StatusCode::OK);
    request["approval_id"] = json!(approval_id);
    let mut wrong = request.clone();
    wrong["command_id"] = json!(Uuid::new_v4());
    wrong["reason"] = json!("Different reason");
    expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&wrong), None).await,
        StatusCode::CONFLICT,
    );
    // Fault after approval consumption must roll back the approval, the unit
    // changes, job transitions, audit and stream together.
    sqlx::raw_sql(
        "CREATE FUNCTION public.qa_reject_cancel_event() RETURNS trigger
         LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'synthetic cancel stream failure'; END $$;
         CREATE TRIGGER qa_reject_cancel_event BEFORE INSERT ON pos.store_event_stream FOR EACH ROW
         WHEN (NEW.event_type = 'ticket.updated' AND NEW.payload->>'change' = 'units_cancelled')
         EXECUTE FUNCTION public.qa_reject_cancel_event()",
    )
    .execute(&admin)
    .await
    .unwrap();
    expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&request), None).await,
        StatusCode::SERVICE_UNAVAILABLE,
    );
    sqlx::raw_sql(
        "DROP TRIGGER qa_reject_cancel_event ON pos.store_event_stream;
        DROP FUNCTION public.qa_reject_cancel_event()",
    )
    .execute(&admin)
    .await
    .unwrap();
    let still_approved: String =
        sqlx::query_scalar("SELECT status FROM pos.approval_requests WHERE id=$1")
            .bind(Uuid::parse_str(approval_id).unwrap())
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(still_approved, "APPROVED");
    let unchanged: (String, i64) =
        sqlx::query_as("SELECT status,version FROM pos.production_jobs WHERE id=$1")
            .bind(start_job)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(unchanged, ("PREPARING".to_owned(), 2));
    println!("PASS TKT-07 failed stream write rolls back consumed approval and business state");
    let cancelled = expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&request), None).await,
        StatusCode::OK,
    );
    assert_eq!(cancelled["data"]["ticket_version"], 3);
    assert_eq!(cancelled["data"]["waiting_gross_lak"], 10000);
    assert_eq!(cancelled["data"]["started_gross_lak"], 42000);
    let replay = expect_status(
        send(&app, &staff_a, Method::POST, &path, Some(&request), None).await,
        StatusCode::OK,
    );
    assert_eq!(replay["data"], cancelled["data"]);
    let status: String = sqlx::query_scalar("SELECT status FROM pos.approval_requests WHERE id=$1")
        .bind(Uuid::parse_str(approval_id).unwrap())
        .fetch_one(&admin)
        .await
        .unwrap();
    assert_eq!(status, "CONSUMED");
    let detail = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            &format!("/v1/tickets/{cancel_id}"),
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(detail["data"]["status"], "OPEN");
    assert_eq!(detail["data"]["active_unit_count"], 0);
    println!(
        "PASS TKT-07 waiting and mixed started/counter approval, exact replay and retained OPEN ticket"
    );
    // A live Start and a waiting cancellation on the same job version cannot both commit.
    let race_id = Uuid::new_v4();
    let race_create = json!({"command_id":Uuid::new_v4(), "ticket_id":race_id, "name":"Synthetic start/cancel race",
        "catalog_version":catalog["data"]["catalog_version"],"items":[{
        "product_id":wings,"quantity":1,"expected_unit_price_lak":42000,
        "expected_route_version":catalog["data"]["routing_version"],"modifier_option_ids":[mod_extra]}]});
    let created = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&race_create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let unit_id =
        Uuid::parse_str(created["data"]["lines"][0]["unit_ids"][0].as_str().unwrap()).unwrap();
    let job: Uuid = sqlx::query_scalar(
        "SELECT id FROM pos.production_jobs WHERE (tenant_id,store_id,order_unit_id)=($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store_a)
    .bind(unit_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    let race_cancel = json!({"command_id":Uuid::new_v4(),"expected_version":1,"reason":"Waiting race",
        "units":[{"unit_id":unit_id,"job_id":job,"job_version":1}]});
    let race_start = json!({"command_id":Uuid::new_v4(),"expected_version":1});
    let start_path = format!("/v1/jobs/{job}/start");
    let cancel_path = format!("/v1/tickets/{race_id}/cancel-units");
    let (a, b) = tokio::join!(
        send(
            &app,
            &owner,
            Method::POST,
            &start_path,
            Some(&race_start),
            None
        ),
        send(
            &app,
            &staff_a,
            Method::POST,
            &cancel_path,
            Some(&race_cancel),
            None
        ),
    );
    assert!(
        matches!(
            (a.0, b.0),
            (StatusCode::OK, StatusCode::CONFLICT) | (StatusCode::CONFLICT, StatusCode::OK)
        ),
        "start/cancel race: {:?} {:?}",
        a,
        b
    );
    let state: (String, i64) =
        sqlx::query_as("SELECT status,version FROM pos.production_jobs WHERE id=$1")
            .bind(job)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(
        state.0,
        if a.0 == StatusCode::OK {
            "PREPARING"
        } else {
            "CANCELLED"
        }
    );
    assert_eq!(state.1, 2);
    println!(
        "PASS TKT-07 concurrent Start versus waiting cancellation commits exactly one transition"
    );
    // TKT-04/05: freeze one-kip tax rounding and a prior DISCOUNT;
    // transfer actual unit/job IDs, append new units, then merge without repricing.
    let tax_product = Uuid::new_v4();
    let tax_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.tax_profiles (tenant_id,id,name,rate_bps,inclusive,rounding_policy)
        VALUES ($1,$2,'QA 50 percent',5000,false,'group_half_up')",
    )
    .bind(tenant)
    .bind(tax_id)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price,tax_profile_id)
        VALUES ($1,$2,$3,'One kip QA','qa-one-kip',1,$4)")
        .bind(tenant).bind(tax_product).bind(category).bind(tax_id).execute(&admin).await.unwrap();
    let catalog = expect_status(
        send(
            &app,
            &staff_a,
            Method::GET,
            "/v1/catalog/snapshot",
            None,
            None,
        )
        .await,
        StatusCode::OK,
    );
    let source_id = Uuid::new_v4();
    let target_id = Uuid::new_v4();
    let source_create = json!({"command_id":Uuid::new_v4(),"ticket_id":source_id,"name":"QA transfer source",
        "catalog_version":catalog["data"]["catalog_version"],"items":[
        {"product_id":tax_product,"quantity":2,"expected_unit_price_lak":1,
          "expected_route_version":catalog["data"]["routing_version"],"modifier_option_ids":[]},
        {"product_id":counter,"quantity":1,"expected_unit_price_lak":10000,
          "expected_route_version":catalog["data"]["routing_version"],"modifier_option_ids":[]}]});
    let created = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets",
            Some(&source_create),
            None,
        )
        .await,
        StatusCode::CREATED,
    );
    let tax_units: Vec<Uuid> =
        serde_json::from_value(created["data"]["lines"][0]["unit_ids"].clone()).unwrap();
    let counter_unit =
        Uuid::parse_str(created["data"]["lines"][1]["unit_ids"][0].as_str().unwrap()).unwrap();
    let discount = Uuid::new_v4();
    sqlx::query("INSERT INTO pos.ticket_adjustments (tenant_id,store_id,id,origin_ticket_id,kind,amount,policy_snapshot,actor_id)
        VALUES ($1,$2,$3,$4,'DISCOUNT',1000,$5,$6)")
        .bind(tenant).bind(store_a).bind(discount).bind(source_id).bind(json!({"kind":"fixed","amount_lak":1000})).bind(staff_a_member)
        .execute(&admin).await.unwrap();
    sqlx::query("INSERT INTO pos.unit_adjustments (tenant_id,store_id,adjustment_id,order_unit_id,allocated_amount)
        VALUES ($1,$2,$3,$4,1000)").bind(tenant).bind(store_a).bind(discount).bind(counter_unit).execute(&admin).await.unwrap();
    let jobs_before: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT id,order_unit_id FROM pos.production_jobs WHERE order_unit_id=ANY($1) ORDER BY id",
    )
    .bind(&tax_units)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(jobs_before.len(), 2);
    let split_path = format!("/v1/tickets/{source_id}/split");
    let split = json!({"command_id":Uuid::new_v4(),"expected_version":1,"target_id":target_id,"target_name":"QA transfer target","unit_ids":[tax_units[0]]});
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &split_path,
            Some(&split),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let mut all = split.clone();
    all["command_id"] = json!(Uuid::new_v4());
    all["unit_ids"] = json!([tax_units[0], tax_units[1], counter_unit]);
    expect_status(
        send(&app, &owner, Method::POST, &split_path, Some(&all), None).await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    // A late event failure must not leave frozen amounts, a target ticket, or transferred units.
    sqlx::raw_sql(
        "CREATE FUNCTION public.qa_reject_split_event() RETURNS trigger
         LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'synthetic split stream failure'; END $$;
         CREATE TRIGGER qa_reject_split_event BEFORE INSERT ON pos.store_event_stream FOR EACH ROW
         WHEN (NEW.event_type = 'ticket.split') EXECUTE FUNCTION public.qa_reject_split_event()",
    )
    .execute(&admin)
    .await
    .unwrap();
    expect_status(
        send(&app, &owner, Method::POST, &split_path, Some(&split), None).await,
        StatusCode::SERVICE_UNAVAILABLE,
    );
    sqlx::raw_sql(
        "DROP TRIGGER qa_reject_split_event ON pos.store_event_stream;
        DROP FUNCTION public.qa_reject_split_event()",
    )
    .execute(&admin)
    .await
    .unwrap();
    let frozen_count:i64=sqlx::query_scalar("SELECT COUNT(*) FROM pos.ticket_adjustments WHERE origin_ticket_id=$1 AND kind='UNIT_QUOTE_V1'")
        .bind(source_id).fetch_one(&admin).await.unwrap();
    let target_exists: bool =
        sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM pos.tickets WHERE id=$1)")
            .bind(target_id)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(frozen_count, 0);
    assert!(!target_exists);
    let still_source: Uuid =
        sqlx::query_scalar("SELECT current_ticket_id FROM pos.order_units WHERE id=$1")
            .bind(tax_units[0])
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(still_source, source_id);
    println!("PASS TKT-05 forced stream failure rolls back allocation freeze, target and transfer");
    let receipt = expect_status(
        send(&app, &owner, Method::POST, &split_path, Some(&split), None).await,
        StatusCode::OK,
    );
    assert_eq!(receipt["data"]["source_version"], 2);
    assert_eq!(receipt["data"]["target_version"], 1);
    let sum = |key: &str| {
        receipt["data"]["source_amounts"][key].as_i64().unwrap()
            + receipt["data"]["target_amounts"][key].as_i64().unwrap()
    };
    assert_eq!(sum("gross_lak"), 10002);
    assert_eq!(sum("discount_lak"), 1000);
    assert_eq!(sum("tax_lak"), 1);
    assert_eq!(sum("total_due_lak"), 9003);
    let replay = expect_status(
        send(&app, &owner, Method::POST, &split_path, Some(&split), None).await,
        StatusCode::OK,
    );
    assert_eq!(receipt["data"], replay["data"]);
    let current_target: Uuid =
        sqlx::query_scalar("SELECT current_ticket_id FROM pos.order_units WHERE id=$1")
            .bind(tax_units[0])
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(current_target, target_id);
    let frozen_before:Vec<(Uuid,Value)>=sqlx::query_as("SELECT ua.order_unit_id,a.policy_snapshot FROM pos.ticket_adjustments a
        JOIN pos.unit_adjustments ua ON (ua.tenant_id,ua.store_id,ua.adjustment_id)=(a.tenant_id,a.store_id,a.id)
        WHERE a.kind='UNIT_QUOTE_V1' AND ua.order_unit_id=ANY($1) ORDER BY ua.order_unit_id")
        .bind(vec![tax_units[0],tax_units[1],counter_unit]).fetch_all(&admin).await.unwrap();
    assert_eq!(frozen_before.len(), 3);
    let station_move: (Value,Value) = sqlx::query_as(
        "SELECT payload,audience FROM pos.store_event_stream WHERE event_type='production.ticket_units_transferred'
        AND payload->>'to_ticket_id' = $1"
    ).bind(target_id.to_string()).fetch_one(&admin).await.unwrap();
    assert_eq!(station_move.0["unit_ids"], json!([tax_units[0]]));
    assert_eq!(station_move.0["name"], "QA transfer target");
    assert!(station_move.0.get("discount_lak").is_none());
    assert!(station_move.0.get("tax_lak").is_none());
    assert_eq!(station_move.1["station_id"], json!(station_a));
    let duplicate_freeze = sqlx::query("INSERT INTO pos.ticket_adjustments
        (tenant_id,store_id,id,origin_ticket_id,kind,amount,policy_snapshot,actor_id)
        SELECT tenant_id,store_id,gen_random_uuid(),origin_ticket_id,kind,amount,policy_snapshot,actor_id
        FROM pos.ticket_adjustments WHERE origin_ticket_id=$1 AND kind='UNIT_QUOTE_V1' LIMIT 1")
        .bind(source_id).execute(&admin).await;
    assert!(
        duplicate_freeze.is_err(),
        "database must reject a duplicate original freeze"
    );
    // New round uses only new tax rounding; existing split rounding remainder is retained.
    let append = json!({"command_id":Uuid::new_v4(),"expected_version":2,"catalog_version":catalog["data"]["catalog_version"],
        "items":[{"product_id":tax_product,"quantity":1,"expected_unit_price_lak":1,
          "expected_route_version":catalog["data"]["routing_version"],"modifier_option_ids":[]}]});
    let appended = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{source_id}/rounds"),
            Some(&append),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(appended["data"]["ticket_version"], 3);
    // A split-created target owns no original round: its first own append has round_no=1.
    let mut target_append = append.clone();
    target_append["command_id"] = json!(Uuid::new_v4());
    target_append["expected_version"] = json!(1);
    let target_round = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            &format!("/v1/tickets/{target_id}/rounds"),
            Some(&target_append),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(target_round["data"]["round_no"], 1);
    assert_eq!(target_round["data"]["ticket_version"], 2);
    let merge = json!({"command_id":Uuid::new_v4(),"source_id":target_id,"source_version":2,
        "target_id":source_id,"target_version":3});
    expect_status(
        send(
            &app,
            &staff_b,
            Method::POST,
            "/v1/tickets/merge",
            Some(&merge),
            None,
        )
        .await,
        StatusCode::NOT_FOUND,
    );
    let merged = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets/merge",
            Some(&merge),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(merged["data"]["source_status"], "MERGED");
    assert_eq!(merged["data"]["target_version"], 4);
    assert_eq!(merged["data"]["target_amounts"]["gross_lak"], 10004);
    assert_eq!(merged["data"]["target_amounts"]["discount_lak"], 1000);
    assert_eq!(merged["data"]["target_amounts"]["tax_lak"], 3);
    assert_eq!(merged["data"]["target_amounts"]["total_due_lak"], 9007);
    let jobs_after: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT id,order_unit_id FROM pos.production_jobs WHERE order_unit_id=ANY($1) ORDER BY id",
    )
    .bind(&tax_units)
    .fetch_all(&admin)
    .await
    .unwrap();
    assert_eq!(jobs_before, jobs_after);
    let frozen_after:Vec<(Uuid,Value)>=sqlx::query_as("SELECT ua.order_unit_id,a.policy_snapshot FROM pos.ticket_adjustments a
        JOIN pos.unit_adjustments ua ON (ua.tenant_id,ua.store_id,ua.adjustment_id)=(a.tenant_id,a.store_id,a.id)
        WHERE a.kind='UNIT_QUOTE_V1' AND ua.order_unit_id=ANY($1) ORDER BY ua.order_unit_id")
        .bind(vec![tax_units[0],tax_units[1],counter_unit]).fetch_all(&admin).await.unwrap();
    assert_eq!(frozen_before, frozen_after);
    let merged_replay = expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets/merge",
            Some(&merge),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(merged["data"], merged_replay["data"]);
    let transfer_count: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM pos.ticket_transfer_units WHERE order_unit_id=$1")
            .bind(tax_units[0])
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(transfer_count, 2);
    // Existing malformed legacy DISCOUNT fixture cannot silently lose value.
    let incompatible = json!({"command_id":Uuid::new_v4(),"source_id":adj_ticket,"source_version":2,
        "target_id":source_id,"target_version":4});
    expect_status(
        send(
            &app,
            &staff_a,
            Method::POST,
            "/v1/tickets/merge",
            Some(&incompatible),
            None,
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    // Competing splits from the same version: one transfer or conflict, never both.
    let split_race1 = json!({"command_id":Uuid::new_v4(),"expected_version":4,"target_id":Uuid::new_v4(),
        "target_name":"QA split race A","unit_ids":[tax_units[0]]});
    let split_race2 = json!({"command_id":Uuid::new_v4(),"expected_version":4,"target_id":Uuid::new_v4(),
        "target_name":"QA split race B","unit_ids":[tax_units[1]]});
    let (one, two) = tokio::join!(
        send(
            &app,
            &owner,
            Method::POST,
            &split_path,
            Some(&split_race1),
            None
        ),
        send(
            &app,
            &owner,
            Method::POST,
            &split_path,
            Some(&split_race2),
            None
        ),
    );
    assert!(
        matches!(
            (one.0, two.0),
            (StatusCode::OK, StatusCode::CONFLICT) | (StatusCode::CONFLICT, StatusCode::OK)
        ),
        "split race: {:?} {:?}",
        one,
        two
    );
    println!("PASS TKT-05 concurrent splits accept exactly one current version");
    println!(
        "PASS TKT-04/05 split, appended new tax, merge, exact kip/discount conservation, stable jobs and immutable allocation"
    );
    let split_winner = if one.0 == StatusCode::OK {
        &one.1
    } else {
        &two.1
    };
    // OPS-03 invalidated the original Kitchen session. A fresh activation
    // demonstrates FIN-02 finance denial for a current Kitchen identity.
    let checkout_kitchen = Session::Native(
        activate(&admin, &device, tenant, store_a, kitchen_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    checkout::exercise(checkout::Fixture {
        app: &app,
        admin: &admin,
        device: &device,
        owner: &owner,
        kitchen: &checkout_kitchen,
        ticket: source_id,
        split: &split_winner["data"],
        append: &append,
    })
    .await;
}

async fn assert_consistent_ticket_read(
    app: &Router,
    admin: &PgPool,
    session: &Session,
    ticket_id: Uuid,
    append: &Value,
) {
    let mut gate = admin.begin().await.unwrap();
    sqlx::query("LOCK TABLE pos.production_jobs IN ACCESS EXCLUSIVE MODE")
        .execute(gate.as_mut())
        .await
        .unwrap();
    let ticket_path = format!("/v1/tickets/{ticket_id}");
    let rounds_path = format!("{ticket_path}/rounds");

    let read = send(app, session, Method::GET, &ticket_path, None, None);
    let write = async {
        // Pause the reader at its first job-summary query. This append uses a counter-only item.
        tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                let reading: bool = sqlx::query_scalar(
                    "SELECT EXISTS (
                         SELECT 1 FROM pg_locks
                         WHERE relation = 'pos.production_jobs'::regclass
                           AND mode = 'AccessShareLock' AND NOT granted
                     )",
                )
                .fetch_one(admin)
                .await
                .unwrap();
                if reading {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("ticket read reached the production summary");
        let response = tokio::time::timeout(
            Duration::from_secs(10),
            send(app, session, Method::POST, &rounds_path, Some(append), None),
        )
        .await
        .expect("append completed while the detail read waited");
        let committed = expect_status(response, StatusCode::OK);
        assert_eq!(committed["data"]["ticket_version"], 2);
        gate.rollback().await.unwrap();
    };

    let (response, ()) = tokio::join!(read, write);
    let body = expect_status(response, StatusCode::OK);
    let ticket = &body["data"];
    let observed = (
        ticket["version"].as_u64().unwrap(),
        ticket["rounds"].as_array().unwrap().len(),
        ticket["active_unit_count"].as_u64().unwrap(),
        ticket["gross_total_lak"].as_u64().unwrap(),
    );
    assert!(
        matches!(observed, (1, 1, 1, 10_000) | (2, 2, 2, 20_000)),
        "mixed ticket snapshot (version, rounds, units, gross) {observed:?}"
    );
    println!("PASS ticket detail stays consistent across a concurrent append {observed:?}");
}
