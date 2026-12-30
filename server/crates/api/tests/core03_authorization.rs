use std::{env, time::Duration};

use argon2::{Argon2, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    http::{Method, Request, StatusCode, header},
};
use pos_application::{
    approval::ExactCancellation,
    authentication::{AuthError, OpaqueToken},
    authorization::{Capability, Decision},
    owner_factors::OwnerFactors,
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor, Target, approvals::ApprovalError},
    device_auth::{Activation, DeviceGrant, PgDeviceAuth},
    owner_auth::{LoginStep, PgOwnerAuth},
};
use serde_json::{Value, json};
use sqlx::{PgPool, Postgres, Transaction};
use tower::ServiceExt;
use uuid::Uuid;
use webauthn_authenticator_rs::{WebauthnAuthenticator, softpasskey::SoftPasskey};
use webauthn_rs::prelude::Url;

const TEST_PIN: &str = "516209";
const TEST_PEPPER: [u8; 32] = [23; 32];

async fn activate(
    db: &PgPool,
    auth: &PgDeviceAuth,
    tenant: Uuid,
    store: Uuid,
    member: Uuid,
) -> DeviceGrant {
    let code = OpaqueToken::generate().unwrap();
    sqlx::query(
        "INSERT INTO pos.activation_codes (tenant_id, store_id, id, membership_id, token_hash, expires_at)
         VALUES ($1, $2, $3, $4, $5, now() + INTERVAL '15 minutes')",
    )
    .bind(tenant).bind(store).bind(Uuid::new_v4()).bind(member).bind(code.hash().as_slice())
    .execute(db).await.unwrap();
    auth.activate(
        Activation {
            code: code.expose_for_delivery().to_string(),
            pin: TEST_PIN.to_owned(),
            name: "Synthetic CORE-03 device".to_owned(),
            platform: "android".to_owned(),
        },
        "192.0.2.30".parse().unwrap(),
        Uuid::new_v4(),
    )
    .await
    .unwrap()
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL roles from core03_authorization_postgres.py"]
async fn current_staff_grants_kitchen_scope_and_permission_epoch() {
    let admin_url = env::var("CORE03_ADMIN_DSN").unwrap();
    let admin = PgPool::connect(&admin_url).await.unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE03_DEVICE_DSN").unwrap(), TEST_PEPPER)
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE03_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    assert!(PgAuthorization::connect(&admin_url).await.is_err());
    let [
        tenant,
        branch_a,
        branch_b,
        staff_user,
        kitchen_user,
        staff,
        kitchen,
        station_a,
        station_b,
        printer,
    ] = std::array::from_fn(|_| Uuid::new_v4());
    sqlx::query(
        "INSERT INTO pos.tenants (id, name, status) VALUES ($1, 'Synthetic tenant', 'ACTIVE')",
    )
    .bind(tenant)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO pos.stores (tenant_id,id,name,timezone,day_cutoff,status) VALUES
           ($1,$2,'First branch','Asia/Vientiane','00:00','ACTIVE'),
           ($1,$3,'Second branch','Asia/Vientiane','00:00','ACTIVE')",
    )
    .bind(tenant)
    .bind(branch_a)
    .bind(branch_b)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.users (id,status) VALUES ($1,'ACTIVE'),($2,'ACTIVE')")
        .bind(staff_user)
        .bind(kitchen_user)
        .execute(&admin)
        .await
        .unwrap();
    sqlx::query(
        "INSERT INTO pos.memberships (tenant_id,id,user_id,role,display_name,status) VALUES
           ($1,$2,$3,'STAFF','Synthetic staff','ACTIVE'),
           ($1,$4,$5,'KITCHEN','Synthetic kitchen','ACTIVE')",
    )
    .bind(tenant)
    .bind(staff)
    .bind(staff_user)
    .bind(kitchen)
    .bind(kitchen_user)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO pos.store_memberships (tenant_id,store_id,membership_id) VALUES ($1,$2,$4),($1,$3,$4),($1,$2,$5)",
    ).bind(tenant).bind(branch_a).bind(branch_b).bind(staff).bind(kitchen).execute(&admin).await.unwrap();
    sqlx::query(
        "INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active) VALUES
           ($1,$2,$3,'Kitchen','kitchen',600,true,true),($1,$4,$5,'Cafe','cafe',600,true,true)",
    ).bind(tenant).bind(branch_a).bind(station_a).bind(branch_b).bind(station_b)
        .execute(&admin).await.unwrap();
    sqlx::query(
        "INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id) VALUES ($1,$2,$3,$4)",
    ).bind(tenant).bind(branch_a).bind(station_a).bind(kitchen).execute(&admin).await.unwrap();
    sqlx::query(
        "INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit) VALUES
           ($1,$4,$2,NULL,'payment.collect',true,50000),
           ($1,$5,$2,$3,'payment.collect',false,NULL),
           ($1,$6,$2,NULL,'payment.refund',true,NULL)",
    ).bind(tenant).bind(staff).bind(branch_a).bind(Uuid::new_v4()).bind(Uuid::new_v4()).bind(Uuid::new_v4())
        .execute(&admin).await.unwrap();
    sqlx::query(
        "INSERT INTO pos.printers (tenant_id,store_id,id,name,transport,profile,paper_width_mm,capability,active)
         VALUES ($1,$2,$3,'Synthetic printer','lan','qa',80,'{}',true)",
    ).bind(tenant).bind(branch_a).bind(printer).execute(&admin).await.unwrap();

    let local = activate(&admin, &device, tenant, branch_a, staff).await;
    let remote = activate(&admin, &device, tenant, branch_b, staff).await;
    let cook = activate(&admin, &device, tenant, branch_a, kitchen).await;
    let legacy = OpaqueToken::generate().unwrap();
    sqlx::query(
        "INSERT INTO pos.device_sessions (tenant_id,store_id,id,device_id,membership_id,refresh_token_hash,family_id,expires_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,now() + INTERVAL '15 minutes')",
    ).bind(tenant).bind(branch_a).bind(Uuid::new_v4()).bind(local.identity.device_id)
        .bind(staff).bind(legacy.hash().as_slice()).bind(Uuid::new_v4()).execute(&admin).await.unwrap();
    assert!(matches!(
        device
            .refresh(
                &legacy.expose_for_delivery(),
                "192.0.2.30".parse().unwrap(),
                Uuid::new_v4(),
            )
            .await,
        Err(AuthError::Rejected)
    ));
    sqlx::query(
        "INSERT INTO pos.printer_bindings (tenant_id,store_id,device_id,printer_id,connection_config,active)
         VALUES ($1,$2,$3,$4,'{}',true)",
    )
    .bind(tenant).bind(branch_a).bind(cook.identity.device_id).bind(printer)
    .execute(&admin).await.unwrap();

    let mut a = auth
        .begin(StoreActor::from_device(&local.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        a.check(Capability::TicketCreate, Target::Store, None)
            .await
            .unwrap(),
        Decision::Allowed
    );
    assert_eq!(
        a.check(Capability::TicketCancelStarted, Target::Store, None)
            .await
            .unwrap(),
        Decision::OwnerApprovalRequired
    );
    assert_eq!(
        a.check(Capability::PaymentCollect, Target::Store, Some(1))
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    assert_eq!(
        a.check(Capability::PaymentRefund, Target::Store, Some(1))
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    a.commit().await.unwrap();

    let mut b = auth
        .begin(StoreActor::from_device(&remote.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        b.check(Capability::PaymentCollect, Target::Store, Some(50_000))
            .await
            .unwrap(),
        Decision::Allowed
    );
    assert_eq!(
        b.check(Capability::PaymentCollect, Target::Store, Some(50_001))
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    b.commit().await.unwrap();

    let mut kds = auth
        .begin(StoreActor::from_device(&cook.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        kds.check(Capability::ProductionRead, Target::Station(station_a), None)
            .await
            .unwrap(),
        Decision::Allowed
    );
    assert_eq!(
        kds.check(Capability::ProductionRead, Target::Station(station_b), None)
            .await
            .unwrap(),
        Decision::StationDenied
    );
    assert_eq!(
        kds.check(Capability::ReceiptRead, Target::Station(station_a), None)
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    let slip = || Target::ProductionSlip {
        station_id: station_a,
        printer_id: printer,
    };
    assert_eq!(
        kds.check(Capability::PrinterUse, slip(), None)
            .await
            .unwrap(),
        Decision::Allowed
    );
    sqlx::query("UPDATE pos.printer_bindings SET active = false WHERE (tenant_id,store_id,printer_id) = ($1,$2,$3)")
        .bind(tenant).bind(branch_a).bind(printer).execute(&admin).await.unwrap();
    assert_eq!(
        kds.check(Capability::PrinterUse, slip(), None)
            .await
            .unwrap(),
        Decision::StationDenied
    );
    kds.commit().await.unwrap();

    sqlx::query(
        "INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed)
         VALUES ($1,$2,$3,$4,'ticket.create',false)",
    )
    .bind(tenant).bind(Uuid::new_v4()).bind(staff).bind(branch_a).execute(&admin).await.unwrap();
    assert!(matches!(
        auth.begin(StoreActor::from_device(&local.identity).unwrap())
            .await,
        Err(AuthError::Rejected)
    ));
    assert!(matches!(
        device.identify(&local.access.expose_for_delivery()).await,
        Err(AuthError::Rejected)
    ));
    let refreshed = device
        .refresh(
            &local.refresh.expose_for_delivery(),
            "192.0.2.30".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(refreshed.identity.device_id, local.identity.device_id);
    assert_eq!(
        refreshed.identity.permission_epoch,
        local.identity.permission_epoch + 1
    );
    let mut a = auth
        .begin(StoreActor::from_device(&refreshed.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        a.check(Capability::TicketCreate, Target::Store, None)
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    a.commit().await.unwrap();

    sqlx::query("UPDATE pos.memberships SET role = 'KITCHEN' WHERE (tenant_id,id) = ($1,$2)")
        .bind(tenant)
        .bind(staff)
        .execute(&admin)
        .await
        .unwrap();
    assert!(matches!(
        device
            .identify(&refreshed.access.expose_for_delivery())
            .await,
        Err(AuthError::Rejected)
    ));
    let reassigned = device
        .refresh(
            &refreshed.refresh.expose_for_delivery(),
            "192.0.2.30".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(reassigned.identity.role, "KITCHEN");
    assert_eq!(
        reassigned.identity.permission_epoch,
        refreshed.identity.permission_epoch + 1
    );
    assert_eq!(reassigned.identity.device_id, refreshed.identity.device_id);

    for status in ["INACTIVE", "ACTIVE"] {
        sqlx::query("UPDATE pos.memberships SET status = $3 WHERE (tenant_id,id) = ($1,$2)")
            .bind(tenant)
            .bind(staff)
            .bind(status)
            .execute(&admin)
            .await
            .unwrap();
    }
    assert!(matches!(
        device
            .refresh(
                &reassigned.refresh.expose_for_delivery(),
                "192.0.2.30".parse().unwrap(),
                Uuid::new_v4(),
            )
            .await,
        Err(AuthError::Rejected)
    ));
}

const APPROVAL_ORIGIN: &str = "https://pos.example.test";
const APPROVALS: &str = "/v1/approvals";
const OWNER_EMAIL: &str = "core03-owner@example.test";
const OWNER_PASSWORD: &str = "synthetic approval owner password";

fn approval_fixture(number: u32) -> Uuid {
    Uuid::parse_str(&format!("00000000-0000-4000-8000-{number:012}")).unwrap()
}

#[derive(Clone, Copy)]
enum Session<'a> {
    Native(&'a str),
    Owner(&'a str),
}

async fn approval_http(
    app: &Router,
    method: Method,
    path: &str,
    session: Session<'_>,
    origin: Option<&str>,
    payload: Value,
) -> (StatusCode, Value) {
    let mut builder = Request::builder()
        .method(method)
        .uri(path)
        .header(header::CONTENT_TYPE, "application/json");
    builder = match session {
        Session::Native(access) => {
            builder.header(header::AUTHORIZATION, format!("Bearer {access}"))
        }
        Session::Owner(access) => {
            builder.header(header::COOKIE, format!("__Host-pos-owner={access}"))
        }
    };
    if let Some(origin) = origin {
        builder = builder.header(header::ORIGIN, origin);
    }
    let response = app
        .clone()
        .oneshot(builder.body(Body::from(payload.to_string())).unwrap())
        .await
        .unwrap();
    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    let status = response.status();
    let body =
        serde_json::from_slice(&to_bytes(response.into_body(), 32_768).await.unwrap()).unwrap();
    (status, body)
}

async fn approval_owner_sign_in(
    admin: &PgPool,
    owner: &PgOwnerAuth,
    account: Uuid,
    email: &str,
    tenant: Uuid,
    store: Uuid,
) -> String {
    let verifier = Argon2::default()
        .hash_password(OWNER_PASSWORD.as_bytes())
        .unwrap()
        .to_string();
    sqlx::query("UPDATE pos.owner_credentials SET password_verifier = $2 WHERE user_id = $1")
        .bind(account)
        .bind(verifier)
        .execute(admin)
        .await
        .unwrap();
    let origin = Url::parse(APPROVAL_ORIGIN).unwrap();
    let peer = "192.0.2.31".parse().unwrap();
    let mut key = SoftPasskey::new(true);
    let LoginStep::Setup { login, code, .. } = owner
        .login(email, OWNER_PASSWORD.to_owned(), peer)
        .await
        .unwrap()
    else {
        panic!("expected passkey setup");
    };
    let (registration, options) = owner
        .start_enrollment(
            &login.expose_for_delivery(),
            &code.expose_for_delivery(),
            peer,
        )
        .await
        .unwrap();
    let credential = key.do_registration(origin.clone(), options).unwrap();
    owner
        .finish_enrollment(
            &registration.expose_for_delivery(),
            &credential,
            peer,
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let LoginStep::SignIn { login, options } = owner
        .login(email, OWNER_PASSWORD.to_owned(), peer)
        .await
        .unwrap()
    else {
        panic!("expected passkey sign-in");
    };
    let credential = key.do_authentication(origin, options).unwrap();
    let grant = owner
        .verify(
            &login.expose_for_delivery(),
            &credential,
            peer,
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let access = grant.access.expose_for_delivery();
    owner
        .select_store(&access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    access.to_string()
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL roles from core03_authorization_postgres.py"]
async fn exact_started_cancellation_approval_checks_scope_mfa_versions_expiry_and_single_use() {
    let admin = PgPool::connect(&env::var("CORE03_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE03_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE03_DEVICE_DSN").unwrap(), TEST_PEPPER)
        .await
        .unwrap();
    let owner = PgOwnerAuth::connect(
        &env::var("CORE03_OWNER_DSN").unwrap(),
        OwnerFactors::new(APPROVAL_ORIGIN).unwrap(),
    )
    .await
    .unwrap();
    let (tenant, store, ticket) = (
        approval_fixture(401),
        approval_fixture(402),
        approval_fixture(414),
    );
    let requester = activate(&admin, &device, tenant, store, approval_fixture(406)).await;
    let other = activate(&admin, &device, tenant, store, approval_fixture(408)).await;
    let cook = activate(&admin, &device, tenant, store, approval_fixture(410)).await;
    let requester_access = requester.access.expose_for_delivery();
    let other_access = other.access.expose_for_delivery();
    let cook_access = cook.access.expose_for_delivery();
    let owner_access = approval_owner_sign_in(
        &admin,
        &owner,
        approval_fixture(403),
        OWNER_EMAIL,
        tenant,
        store,
    )
    .await;
    let app = pos_api::approvals::routes(auth.clone(), Some(device), Some(owner.clone()));
    let employee = Session::Native(&requester_access);
    let peer_employee = Session::Native(&other_access);
    let browser = Session::Owner(&owner_access);
    let origin = Some(APPROVAL_ORIGIN);
    let approval_id = Uuid::new_v4();
    let operation = json!({
        "target_id":ticket,"target_version":1,"reason":"ລູກຄ້າຂໍຍົກເລີກ",
        "units":[{"unit_id":approval_fixture(418),"job_id":approval_fixture(419),"job_version":1}],
    });
    let request = |command| json!({"command_id":command,"operation":operation});
    let (status, data) = approval_http(
        &app,
        Method::POST,
        APPROVALS,
        employee,
        None,
        request(approval_id),
    )
    .await;
    assert_eq!(status, StatusCode::CREATED, "{data}");
    assert_eq!(data["data"]["approval_id"], json!(approval_id));
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            employee,
            None,
            request(approval_id)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    let mut changed = request(approval_id);
    changed["operation"]["reason"] = json!("Different reason");
    let (status, response) =
        approval_http(&app, Method::POST, APPROVALS, employee, None, changed).await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(response["error"]["code"], "IDEMPOTENCY_CONFLICT");
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            Session::Native(&cook_access),
            None,
            request(Uuid::new_v4())
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );
    let (_, data) = approval_http(
        &app,
        Method::GET,
        APPROVALS,
        peer_employee,
        None,
        Value::Null,
    )
    .await;
    assert_eq!(data["data"]["approvals"], json!([]));

    let (status, data) =
        approval_http(&app, Method::GET, APPROVALS, browser, None, Value::Null).await;
    assert_eq!(status, StatusCode::OK, "{data}");
    let detail = &data["data"]["approvals"][0];
    assert_eq!(detail["details"]["affected_gross_lak"], 25_000);
    assert_eq!(
        detail["details"]["affected_units"][0]["unit_id"],
        json!(approval_fixture(418))
    );
    let hash = detail["payload_hash"].as_str().unwrap();
    let decision = |command, hash: &str| json!({"command_id":command,"payload_hash":hash,"decision":"approve"});
    let path = format!("{APPROVALS}/{approval_id}/decision");
    let command = Uuid::new_v4();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            &path,
            browser,
            Some("https://branch.pos.example.test"),
            decision(command, hash)
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            &path,
            browser,
            origin,
            decision(command, &"0".repeat(64))
        )
        .await
        .0,
        StatusCode::NOT_FOUND
    );

    owner
        .select_store(&owner_access, tenant, approval_fixture(420), Uuid::new_v4())
        .await
        .unwrap();
    let (_, data) = approval_http(&app, Method::GET, APPROVALS, browser, None, Value::Null).await;
    assert_eq!(data["data"]["approvals"], json!([]));
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            &path,
            browser,
            origin,
            decision(command, hash)
        )
        .await
        .0,
        StatusCode::NOT_FOUND
    );
    owner
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let owner_hash = OpaqueToken::parse(&owner_access).unwrap().hash();
    sqlx::query(
        "UPDATE pos_private.owner_web_families SET created_at = now() - INTERVAL '6 minutes'
         WHERE id = (SELECT family_id FROM pos_private.owner_web_sessions WHERE token_hash = $1)",
    )
    .bind(owner_hash.as_slice())
    .execute(&admin)
    .await
    .unwrap();
    let (status, reauth) = approval_http(
        &app,
        Method::POST,
        &path,
        browser,
        origin,
        decision(command, hash),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_eq!(reauth["error"]["code"], "REAUTHENTICATION_REQUIRED");
    sqlx::query(
        "UPDATE pos_private.owner_web_families SET created_at = now()
         WHERE id = (SELECT family_id FROM pos_private.owner_web_sessions WHERE token_hash = $1)",
    )
    .bind(owner_hash.as_slice())
    .execute(&admin)
    .await
    .unwrap();
    for _ in 0..2 {
        let (status, response) = approval_http(
            &app,
            Method::POST,
            &path,
            browser,
            origin,
            decision(command, hash),
        )
        .await;
        assert_eq!(status, StatusCode::OK, "{response}");
    }

    let expiring = Uuid::new_v4();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            employee,
            None,
            request(expiring)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    let expiry_path = format!("{APPROVALS}/{expiring}/decision");
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            &expiry_path,
            browser,
            origin,
            decision(Uuid::new_v4(), hash)
        )
        .await
        .0,
        StatusCode::OK
    );
    sqlx::query(
        "UPDATE pos.approval_requests SET expires_at = now() - INTERVAL '1 second' WHERE id = $1",
    )
    .bind(expiring)
    .execute(&admin)
    .await
    .unwrap();

    let denied = Uuid::new_v4();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            employee,
            None,
            request(denied)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    let denied_path = format!("{APPROVALS}/{denied}/decision");
    let denied_command = Uuid::new_v4();
    let mut deny = decision(denied_command, hash);
    deny["decision"] = json!("deny");
    assert_eq!(
        approval_http(&app, Method::POST, &denied_path, browser, origin, deny)
            .await
            .0,
        StatusCode::OK
    );
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            &denied_path,
            browser,
            origin,
            decision(denied_command, hash)
        )
        .await
        .0,
        StatusCode::CONFLICT
    );

    let stale = Uuid::new_v4();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            employee,
            None,
            request(stale)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    let exact = ExactCancellation::new(serde_json::from_value(operation.clone()).unwrap()).unwrap();
    let mut wrong = operation;
    wrong["reason"] = json!("Different reason");
    let wrong = ExactCancellation::new(serde_json::from_value(wrong).unwrap()).unwrap();

    let mut wrong_actor = auth
        .begin(StoreActor::from_device(&other.identity).unwrap())
        .await
        .unwrap();
    assert!(matches!(
        wrong_actor
            .consume_cancellation_approval(approval_id, &exact, Uuid::new_v4())
            .await,
        Err(ApprovalError::ApprovalUnavailable)
    ));
    drop(wrong_actor);
    let mut scoped = auth
        .begin(StoreActor::from_device(&requester.identity).unwrap())
        .await
        .unwrap();
    for (approval, input) in [(approval_id, &wrong), (expiring, &exact), (denied, &exact)] {
        assert!(matches!(
            scoped
                .consume_cancellation_approval(approval, input, Uuid::new_v4())
                .await,
            Err(ApprovalError::ApprovalUnavailable)
        ));
    }
    scoped
        .consume_cancellation_approval(approval_id, &exact, Uuid::new_v4())
        .await
        .unwrap();
    drop(scoped);
    let apply = || async {
        let mut committed = auth
            .begin(StoreActor::from_device(&requester.identity).unwrap())
            .await
            .unwrap();
        committed
            .consume_cancellation_approval(approval_id, &exact, Uuid::new_v4())
            .await?;
        assert!(matches!(
            committed
                .consume_cancellation_approval(approval_id, &exact, Uuid::new_v4())
                .await,
            Err(ApprovalError::ApprovalUnavailable)
        ));
        sqlx::query("UPDATE pos.tickets SET version = version + 1 WHERE (tenant_id,store_id,id) = ($1,$2,$3)")
            .bind(tenant).bind(store).bind(ticket).execute(committed.connection()).await.unwrap();
        committed.commit().await.unwrap();
        Ok::<_, ApprovalError>(())
    };
    let (first, second) = tokio::join!(apply(), apply());
    assert!(matches!(
        (first, second),
        (Ok(()), Err(ApprovalError::VersionConflict))
            | (Err(ApprovalError::VersionConflict), Ok(()))
    ));
    let stale_path = format!("{APPROVALS}/{stale}/decision");
    let (status, stale_target) = approval_http(
        &app,
        Method::POST,
        &stale_path,
        browser,
        origin,
        decision(Uuid::new_v4(), hash),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(stale_target["error"]["code"], "VERSION_CONFLICT");
    let withdrawn = Uuid::new_v4();
    let mut next = serde_json::to_value(exact.request()).unwrap();
    next["target_version"] = json!(2);
    let (status, receipt) = approval_http(
        &app,
        Method::POST,
        APPROVALS,
        employee,
        None,
        json!({"command_id":withdrawn,"operation":next}),
    )
    .await;
    assert_eq!(status, StatusCode::CREATED, "{receipt}");
    let (_, data) = approval_http(&app, Method::GET, APPROVALS, browser, None, Value::Null).await;
    let new_hash = data["data"]["approvals"]
        .as_array()
        .unwrap()
        .iter()
        .find(|entry| entry["approval_id"] == json!(withdrawn))
        .unwrap()["payload_hash"]
        .as_str()
        .unwrap();
    sqlx::query(
        "INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed)
         VALUES ($1,$2,$3,$4,'ticket.cancel_started',false)",
    ).bind(tenant).bind(Uuid::new_v4()).bind(approval_fixture(406)).bind(store)
        .execute(&admin).await.unwrap();
    let withdrawn_path = format!("{APPROVALS}/{withdrawn}/decision");
    let (status, withdrawn_result) = approval_http(
        &app,
        Method::POST,
        &withdrawn_path,
        browser,
        origin,
        decision(Uuid::new_v4(), new_hash),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(withdrawn_result["error"]["code"], "APPROVAL_EXPIRED");
    let transitions: Vec<String> = sqlx::query_scalar(
        "SELECT action FROM pos.audit_events WHERE target_id = $1 AND target_type = 'APPROVAL' ORDER BY action",
    ).bind(approval_id).fetch_all(&admin).await.unwrap();
    assert_eq!(
        transitions,
        [
            "approval.approved",
            "approval.consumed",
            "approval.requested"
        ]
    );
}

async fn hold_ticket(
    admin: &PgPool,
    tenant: Uuid,
    store: Uuid,
    ticket: Uuid,
) -> (Transaction<'static, Postgres>, i32) {
    let mut tx = admin.begin().await.unwrap();
    let pid = sqlx::query_scalar(
        "SELECT pg_backend_pid() FROM pos.tickets WHERE (tenant_id,store_id,id) = ($1,$2,$3) FOR UPDATE",
    )
    .bind(tenant).bind(store).bind(ticket).fetch_one(tx.as_mut()).await.unwrap();
    (tx, pid)
}

async fn wait_for_ticket_blocker(admin: &PgPool, blocker: i32) {
    tokio::time::timeout(Duration::from_secs(8), async {
        loop {
            let waiting: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid)))",
            )
            .bind(blocker).fetch_one(admin).await.unwrap();
            if waiting {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    })
    .await
    .expect("the approval reached the ticket lock");
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL roles from core03_authorization_postgres.py"]
async fn cancellation_approval_locks_jobs_in_production_order() {
    let admin = PgPool::connect(&env::var("CORE03_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE03_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE03_DEVICE_DSN").unwrap(), TEST_PEPPER)
        .await
        .unwrap();
    let tenant = approval_fixture(601);
    let store = approval_fixture(602);
    let staff = approval_fixture(606);
    let kitchen = approval_fixture(610);
    let station = approval_fixture(611);
    let ticket = approval_fixture(614);
    let first_unit = approval_fixture(618);
    let second_unit = approval_fixture(622);
    let low_job = approval_fixture(619);
    let high_job = approval_fixture(623);
    sqlx::query(
        "INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id)
         VALUES ($1,$2,$3,$4)",
    )
    .bind(tenant)
    .bind(store)
    .bind(station)
    .bind(kitchen)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE pos.production_jobs SET status = 'PREPARING', started_at = GREATEST(now(), queued_at)
         WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
    ).bind(tenant).bind(store).bind(low_job).execute(&admin).await.unwrap();
    let staff_grant = activate(&admin, &device, tenant, store, staff).await;
    let kitchen_grant = activate(&admin, &device, tenant, store, kitchen).await;
    let staff_access = staff_grant.access.expose_for_delivery();
    let kitchen_access = kitchen_grant.access.expose_for_delivery();
    let app = pos_api::approvals::routes(auth.clone(), Some(device.clone()), None)
        .merge(pos_api::tickets::routes(auth, Some(device), None));

    // Verify that an approval waiting for the first job leaves later job rows available.
    let mut gate = admin.begin().await.unwrap();
    let blocker: i32 = sqlx::query_scalar(
        "SELECT pg_backend_pid() FROM pos.production_jobs WHERE (tenant_id,store_id,id) = ($1,$2,$3) FOR UPDATE",
    ).bind(tenant).bind(store).bind(low_job).fetch_one(gate.as_mut()).await.unwrap();
    let command = Uuid::new_v4();
    let request = approval_http(
        &app,
        Method::POST,
        APPROVALS,
        Session::Native(&staff_access),
        None,
        json!({"command_id": command, "operation": {"target_id": ticket, "target_version": 1,
            "reason": "Synthetic production handoff",
            "units": [{"unit_id": first_unit, "job_id": high_job, "job_version": 1},
                      {"unit_id": second_unit, "job_id": low_job, "job_version": 1}]}}),
    );
    let release = async {
        wait_for_ticket_blocker(&admin, blocker).await;
        let free: Uuid = sqlx::query_scalar(
            "SELECT id FROM pos.production_jobs WHERE (tenant_id,store_id,id) = ($1,$2,$3) FOR UPDATE NOWAIT",
        ).bind(tenant).bind(store).bind(high_job).fetch_one(&admin).await.unwrap();
        assert_eq!(free, high_job);
        gate.rollback().await.unwrap();
    };
    let ((status, approval), ()) = tokio::join!(request, release);
    assert_eq!(status, StatusCode::CREATED, "{approval}");
    let details: Value =
        sqlx::query_scalar("SELECT cancellation FROM pos.approval_requests WHERE id = $1")
            .bind(command)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(details["affected_units"][0]["unit_id"], json!(first_unit));
    assert_eq!(details["affected_units"][1]["unit_id"], json!(second_unit));

    let (status, jobs) = approval_http(&app, Method::POST, "/v1/jobs/batch-transition",
        Session::Native(&kitchen_access), None, json!({"command_id": Uuid::new_v4(), "action": "ready",
            "jobs": [{"job_id": high_job, "expected_version": 1}, {"job_id": low_job, "expected_version": 1}]})).await;
    assert_eq!(status, StatusCode::OK, "{jobs}");
    assert!(
        jobs["data"]["jobs"]
            .as_array()
            .unwrap()
            .iter()
            .all(|job| job["status"] == "READY" && job["version"] == 2)
    );
    println!(
        "PASS CORE-03 approvals share the OPS-03 job lock order and retain unit-ordered details"
    );
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL roles from core03_authorization_postgres.py"]
async fn approval_rechecks_locked_amount_details_and_authority_after_waits() {
    let admin = PgPool::connect(&env::var("CORE03_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE03_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE03_DEVICE_DSN").unwrap(), TEST_PEPPER)
        .await
        .unwrap();
    let owner = PgOwnerAuth::connect(
        &env::var("CORE03_OWNER_DSN").unwrap(),
        OwnerFactors::new(APPROVAL_ORIGIN).unwrap(),
    )
    .await
    .unwrap();
    let (tenant, store, member, ticket) = (
        approval_fixture(501),
        approval_fixture(502),
        approval_fixture(506),
        approval_fixture(514),
    );
    sqlx::query(
        "INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit)
         VALUES ($1,$2,$4,$5,'ticket.cancel_started',true,25000),
                ($1,$3,$4,$5,'ticket.cancel_waiting',false,NULL)",
    ).bind(tenant).bind(Uuid::new_v4()).bind(Uuid::new_v4()).bind(member).bind(store)
        .execute(&admin).await.unwrap();
    let first = activate(&admin, &device, tenant, store, member).await;
    let first_access = first.access.expose_for_delivery();
    let owner_access = approval_owner_sign_in(
        &admin,
        &owner,
        approval_fixture(503),
        "core03-concurrency-owner@example.test",
        tenant,
        store,
    )
    .await;
    let app = pos_api::approvals::routes(auth.clone(), Some(device.clone()), Some(owner.clone()));
    let origin = Some(APPROVAL_ORIGIN);
    let browser = Session::Owner(&owner_access);
    let started = json!({
        "target_id":ticket,"target_version":1,"reason":"Synthetic exact cancellation",
        "units":[{"unit_id":approval_fixture(518),"job_id":approval_fixture(519),"job_version":1}]
    });
    let mut mixed = started.clone();
    mixed["units"].as_array_mut().unwrap().push(json!({
        "unit_id":approval_fixture(522),"job_id":approval_fixture(523),"job_version":1
    }));
    let request = |command, operation: &Value| json!({"command_id":command,"operation":operation});
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            Session::Native(&first_access),
            None,
            request(Uuid::new_v4(), &started)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            Session::Native(&first_access),
            None,
            request(Uuid::new_v4(), &mixed)
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );

    let set_cap = |cap: i64| {
        sqlx::query("UPDATE pos.employee_permissions SET amount_limit = $3
                     WHERE (tenant_id,membership_id) = ($1,$2) AND permission_key = 'ticket.cancel_started'")
            .bind(tenant).bind(member).bind(cap).execute(&admin)
    };
    set_cap(24_999).await.unwrap();
    let narrowed = device
        .refresh(
            &first.refresh.expose_for_delivery(),
            "192.0.2.30".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            Session::Native(&narrowed.access.expose_for_delivery()),
            None,
            request(Uuid::new_v4(), &started)
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );
    set_cap(25_000).await.unwrap();
    sqlx::query("UPDATE pos.employee_permissions SET allowed = true, amount_limit = 15000
                 WHERE (tenant_id,membership_id) = ($1,$2) AND permission_key = 'ticket.cancel_waiting'")
        .bind(tenant).bind(member).execute(&admin).await.unwrap();
    let enabled = device
        .refresh(
            &narrowed.refresh.expose_for_delivery(),
            "192.0.2.30".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let approval_id = Uuid::new_v4();
    assert_eq!(
        approval_http(
            &app,
            Method::POST,
            APPROVALS,
            Session::Native(&enabled.access.expose_for_delivery()),
            None,
            request(approval_id, &mixed)
        )
        .await
        .0,
        StatusCode::CREATED
    );
    let (_, list) = approval_http(&app, Method::GET, APPROVALS, browser, None, Value::Null).await;
    let row = list["data"]["approvals"]
        .as_array()
        .unwrap()
        .iter()
        .find(|entry| entry["approval_id"] == json!(approval_id))
        .unwrap();
    assert_eq!(row["details"]["affected_gross_lak"], 40_000);
    let approval_hash = row["payload_hash"].as_str().unwrap();
    let path = format!("{APPROVALS}/{approval_id}/decision");
    let decision_id = Uuid::new_v4();
    let decide = || {
        approval_http(
            &app,
            Method::POST,
            &path,
            browser,
            origin,
            json!({"command_id":decision_id,"payload_hash":approval_hash,"decision":"approve"}),
        )
    };

    let replace_line = |line| {
        sqlx::query(
            "UPDATE pos.order_units SET order_line_id = $4
                                         WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
        )
        .bind(tenant)
        .bind(store)
        .bind(approval_fixture(518))
        .bind(line)
        .execute(&admin)
    };
    replace_line(approval_fixture(524)).await.unwrap();
    let (status, result) = decide().await;
    assert_eq!(status, StatusCode::CONFLICT, "{result}");
    assert_eq!(result["error"]["code"], "VERSION_CONFLICT");
    replace_line(approval_fixture(517)).await.unwrap();

    let (lock, blocker) = hold_ticket(&admin, tenant, store, ticket).await;
    let move_store = async {
        wait_for_ticket_blocker(&admin, blocker).await;
        tokio::time::timeout(
            Duration::from_secs(5),
            owner.select_store(&owner_access, tenant, approval_fixture(520), Uuid::new_v4()),
        )
        .await
        .expect("store switch can finish while the approval waits")
        .unwrap();
        lock.commit().await.unwrap();
    };
    let ((status, result), ()) = tokio::join!(decide(), move_store);
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{result}");
    owner
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();

    let owner_hash = OpaqueToken::parse(&owner_access).unwrap().hash();
    let mfa_age = |minutes: i32| {
        sqlx::query(
        "UPDATE pos_private.owner_web_families SET created_at = now() - make_interval(mins => $2)
         WHERE id = (SELECT family_id FROM pos_private.owner_web_sessions WHERE token_hash = $1)",
    ).bind(owner_hash.as_slice()).bind(minutes).execute(&admin)
    };
    let (lock, blocker) = hold_ticket(&admin, tenant, store, ticket).await;
    let age_session = async {
        wait_for_ticket_blocker(&admin, blocker).await;
        mfa_age(6).await.unwrap();
        lock.commit().await.unwrap();
    };
    let ((status, result), ()) = tokio::join!(decide(), age_session);
    assert_eq!(status, StatusCode::FORBIDDEN, "{result}");
    assert_eq!(result["error"]["code"], "REAUTHENTICATION_REQUIRED");
    mfa_age(0).await.unwrap();
    let (status, result) = decide().await;
    assert_eq!(status, StatusCode::OK, "{result}");

    let exact = ExactCancellation::new(serde_json::from_value(mixed).unwrap()).unwrap();
    let consume = || async {
        let mut tx = auth
            .begin(StoreActor::from_device(&enabled.identity).unwrap())
            .await
            .unwrap();
        tx.consume_cancellation_approval(approval_id, &exact, Uuid::new_v4())
            .await
    };
    replace_line(approval_fixture(524)).await.unwrap();
    assert!(matches!(
        consume().await,
        Err(ApprovalError::ApprovalUnavailable)
    ));
    replace_line(approval_fixture(517)).await.unwrap();
    let (lock, blocker) = hold_ticket(&admin, tenant, store, ticket).await;
    let withdraw = async {
        wait_for_ticket_blocker(&admin, blocker).await;
        sqlx::query("UPDATE pos.employee_permissions SET allowed = false
                     WHERE (tenant_id,membership_id) = ($1,$2) AND permission_key = 'ticket.cancel_waiting'")
            .bind(tenant).bind(member).execute(&admin).await.unwrap();
        lock.commit().await.unwrap();
    };
    let (result, ()) = tokio::join!(consume(), withdraw);
    assert!(matches!(
        result,
        Err(ApprovalError::Auth(AuthError::Rejected))
    ));
    let persisted: String =
        sqlx::query_scalar("SELECT status FROM pos.approval_requests WHERE id = $1")
            .bind(approval_id)
            .fetch_one(&admin)
            .await
            .unwrap();
    let writes: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.audit_events WHERE target_id = $1 AND action = 'approval.consumed'",
    ).bind(approval_id).fetch_one(&admin).await.unwrap();
    assert_eq!(persisted, "APPROVED");
    assert_eq!(writes, 0);
}
