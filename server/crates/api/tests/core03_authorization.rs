use std::env;

use pos_application::{
    authentication::{AuthError, OpaqueToken},
    authorization::{Capability, Decision},
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor, Target},
    device_auth::{Activation, DeviceGrant, PgDeviceAuth},
};
use sqlx::PgPool;
use uuid::Uuid;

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
}
