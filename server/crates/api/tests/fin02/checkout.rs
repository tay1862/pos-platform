//! FIN-02 scenarios through the real Axum router, using the existing synthetic OPS fixture.
use super::*;

#[path = "../fin03/finance.rs"]
mod finance;

pub(super) struct Fixture<'a> {
    pub app: &'a Router,
    pub admin: &'a PgPool,
    pub device: &'a PgDeviceAuth,
    pub owner: &'a Session,
    pub kitchen: &'a Session,
    pub ticket: Uuid,
    pub split: &'a Value,
    pub append: &'a Value,
}

async fn post(app: &Router, who: &Session, path: &str, body: &Value, status: StatusCode) -> Value {
    expect_status(
        send(app, who, Method::POST, path, Some(body), None).await,
        status,
    )
}

async fn get(app: &Router, who: &Session, path: &str, status: StatusCode) -> Value {
    expect_status(send(app, who, Method::GET, path, None, None).await, status)
}

async fn post_binding(
    app: &Router,
    owner: &Session,
    device: Uuid,
    register: Uuid,
    expected: i64,
) -> Value {
    let input =
        json!({"command_id":Uuid::new_v4(),"expected_version":expected,"register_id":register});
    expect_status(
        send(
            app,
            owner,
            Method::PATCH,
            &format!("/v1/devices/{device}/register"),
            Some(&input),
            None,
        )
        .await,
        StatusCode::OK,
    )
}

pub(super) async fn exercise(f: Fixture<'_>) {
    let Fixture {
        app,
        admin,
        device,
        owner,
        kitchen,
        ticket,
        split,
        append,
    } = f;
    let tenant = fixture(901);
    let store = fixture(903);
    let register = Uuid::new_v4();
    let shift = Uuid::new_v4();
    let printer = Uuid::new_v4();
    let member = Uuid::new_v4();
    let other_member = fixture(928);
    post(
        app,
        owner,
        "/v1/employees",
        &json!({"id":member,"command_id":Uuid::new_v4(),
        "display_name":"QA checkout staff","role":"STAFF"}),
        StatusCode::CREATED,
    )
    .await;
    let created = post(
        app,
        owner,
        "/v1/registers",
        &json!({"id":register,"command_id":Uuid::new_v4(),"name":"QA register"}),
        StatusCode::CREATED,
    )
    .await;
    let series = Uuid::parse_str(created["data"]["receipt_series_id"].as_str().unwrap()).unwrap();
    post(
        app,
        owner,
        "/v1/shifts/open",
        &json!({"command_id":Uuid::new_v4(),"shift_id":shift,
        "register_id":register,"opening_cash_lak":500}),
        StatusCode::OK,
    )
    .await;
    sqlx::query(
        "INSERT INTO pos.printers
                 (tenant_id,store_id,id,name,transport,profile,paper_width_mm,capability,active)
                 VALUES ($1,$2,$3,'QA printer','LAN','synthetic',80,'{}',true)",
    )
    .bind(tenant)
    .bind(store)
    .bind(printer)
    .execute(admin)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO pos.printer_routes
                 (tenant_id,store_id,id,printer_id,document_type,active)
                 VALUES ($1,$2,gen_random_uuid(),$3,'RECEIPT',true)",
    )
    .bind(tenant)
    .bind(store)
    .bind(printer)
    .execute(admin)
    .await
    .unwrap();
    for (branch, id) in [(store, fixture(907)), (fixture(904), other_member)] {
        for capability in ["payment.collect", "receipt.read"] {
            sqlx::query("INSERT INTO pos.employee_permissions
                (tenant_id,id,membership_id,store_id,permission_key,allowed)
                VALUES ($1,gen_random_uuid(),$2,$3,$4,true)
                ON CONFLICT (tenant_id,membership_id,store_id,permission_key) DO UPDATE SET allowed=true,amount_limit=NULL")
                .bind(tenant).bind(id).bind(branch).bind(capability).execute(admin).await.unwrap();
        }
    }
    let code = post(
        app,
        owner,
        "/v1/activation-codes",
        &json!({"membership_id":member}),
        StatusCode::CREATED,
    )
    .await;
    let staff_grant = device
        .activate(
            Activation {
                code: code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA checkout Staff".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.95".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let staff_id = staff_grant.identity.device_id;
    let staff = Session::Native(staff_grant.access.expose_for_delivery().to_string());
    let other = Session::Native(
        activate(admin, device, tenant, fixture(904), other_member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
    let start_path = format!("/v1/tickets/{ticket}/checkout");
    let id = Uuid::new_v4();
    let start = json!({"command_id":Uuid::new_v4(),"checkout_id":id,"expected_version":split["source_version"],"register_id":register,"shift_id":shift});
    post(app, &staff, &start_path, &start, StatusCode::FORBIDDEN).await;
    get(app, &staff, "/v1/receipts", StatusCode::FORBIDDEN).await;
    let bound = post_binding(app, owner, staff_id, register, 1).await;
    assert_eq!(bound["data"]["version"], 2);
    assert_eq!(
        get(app, &staff, "/v1/me", StatusCode::OK).await["data"]["register_id"],
        json!(register)
    );
    post(app, &staff, &start_path, &start, StatusCode::FORBIDDEN).await;
    let permission_path = format!("/v1/employees/{member}/permissions");
    let initial = get(app, owner, &permission_path, StatusCode::OK).await;
    let grant = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":initial["data"]["permission_epoch"],
        "overrides":[{"permission_key":"payment.collect","allowed":true},{"permission_key":"receipt.read","allowed":true}]});
    expect_status(
        send(
            app,
            owner,
            Method::PUT,
            &permission_path,
            Some(&grant),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert!(
        device
            .identify(&staff_grant.access.expose_for_delivery())
            .await
            .is_err()
    );
    let refreshed = device
        .refresh(
            &staff_grant.refresh.expose_for_delivery(),
            "192.0.2.95".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let staff = Session::Native(refreshed.access.expose_for_delivery().to_string());
    println!(
        "PASS integrated Owner employee creation, activation, permission grant, refresh, register and Staff-device binding; actual synthetic checkout follows"
    );
    post(app, kitchen, &start_path, &start, StatusCode::FORBIDDEN).await;
    post(app, &other, &start_path, &start, StatusCode::NOT_FOUND).await;
    post(app, &staff, &start_path, &json!({"command_id":Uuid::new_v4(),"checkout_id":Uuid::new_v4(),
        "expected_version":split["source_version"],"register_id":register,"shift_id":Uuid::new_v4()}),
        StatusCode::UNPROCESSABLE_ENTITY).await;
    // Every remaining source unit was conserved by the competing split.
    // An additional discount must not silently reprice those units.
    let mut forbidden_reprice = start.clone();
    forbidden_reprice["command_id"] = json!(Uuid::new_v4());
    forbidden_reprice["checkout_id"] = json!(Uuid::new_v4());
    forbidden_reprice["discount"] =
        json!({"policy":{"kind":"fixed","amount_lak":100},"reason":"Synthetic attempted reprice"});
    post(
        app,
        owner,
        &start_path,
        &forbidden_reprice,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    let frozen = post(app, &staff, &start_path, &start, StatusCode::OK).await;
    assert_eq!(
        frozen["data"]["quote"]["total_due_lak"],
        split["source_amounts"]["total_due_lak"]
    );
    assert_eq!(
        frozen["data"]["quote"]["tax_lak"],
        split["source_amounts"]["tax_lak"]
    );
    assert_eq!(
        frozen["data"]["quote"]["discount_lak"],
        split["source_amounts"]["discount_lak"]
    );
    assert_eq!(
        post(app, &staff, &start_path, &start, StatusCode::OK).await["data"],
        frozen["data"]
    );
    let checkout_path = format!("/v1/checkouts/{id}");
    get(app, &other, &checkout_path, StatusCode::NOT_FOUND).await;
    get(app, kitchen, &checkout_path, StatusCode::FORBIDDEN).await;
    assert_eq!(
        get(app, &staff, &checkout_path, StatusCode::OK).await["data"],
        frozen["data"]
    );

    let mut competing_append = append.clone();
    competing_append["command_id"] = json!(Uuid::new_v4());
    competing_append["expected_version"] = frozen["data"]["ticket_version"].clone();
    post(
        app,
        &staff,
        &format!("/v1/tickets/{ticket}/rounds"),
        &competing_append,
        StatusCode::CONFLICT,
    )
    .await;
    let cancel_path = format!("{checkout_path}/cancel");
    let cancel = json!({"command_id":Uuid::new_v4(),"expected_version":1,"no_funds_collected":false,"reason":"Synthetic unresolved collection"});
    assert_eq!(
        post(app, &staff, &cancel_path, &cancel, StatusCode::CONFLICT).await["error"]["code"],
        "PAYMENT_REVIEW_REQUIRED"
    );
    let review = json!({"command_id":Uuid::new_v4(),"expected_version":1,"reason":"Synthetic interrupted collection"});
    let reviewed = post(
        app,
        &staff,
        &format!("{checkout_path}/review"),
        &review,
        StatusCode::OK,
    )
    .await;
    assert_eq!(reviewed["data"]["status"], "REVIEW");
    let due = frozen["data"]["quote"]["total_due_lak"].as_i64().unwrap();
    let cash = due - 1_000;
    assert!(cash > 0);
    let commit_path = format!("{checkout_path}/commit");
    let mut commit = json!({"command_id":Uuid::new_v4(),"expected_version":2,"confirmed":true,
    "review_resolution":"Synthetic funds checked and already received",
    "tenders":[
      {"method":"TRANSFER","tender_id":Uuid::new_v4(),"applied_lak":1000,"received_lak":1000,"verified":true,"reference":"QA bank reference"},
      {"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":cash,"received_lak":cash+100}
    ]});
    post(app, &staff, &commit_path, &commit, StatusCode::FORBIDDEN).await;
    commit["tenders"][0]["verified"] = json!(false);
    post(
        app,
        owner,
        &commit_path,
        &commit,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    commit["tenders"][0]["verified"] = json!(true);
    let states: Vec<(Uuid, i64, String)> = sqlx::query_as(
        "SELECT j.id,j.version,j.status FROM pos.production_jobs j JOIN pos.order_units u
         ON (u.tenant_id,u.store_id,u.id)=(j.tenant_id,j.store_id,j.order_unit_id) WHERE u.current_ticket_id=$1 ORDER BY j.id",
    ).bind(ticket).fetch_all(admin).await.unwrap();
    sqlx::query("ALTER TABLE pos.store_event_stream ADD CONSTRAINT fin02_test_rollback
        CHECK (event_type <> 'ticket.checkout_changed' OR payload->>'status' <> 'COMMITTED') NOT VALID")
        .execute(admin).await.unwrap();
    post(
        app,
        owner,
        &commit_path,
        &commit,
        StatusCode::SERVICE_UNAVAILABLE,
    )
    .await;
    sqlx::query("ALTER TABLE pos.store_event_stream DROP CONSTRAINT fin02_test_rollback")
        .execute(admin)
        .await
        .unwrap();
    let rollback: (i64, i64, i64, i64, i64) = sqlx::query_as(
        "SELECT (SELECT next_no FROM pos.receipt_series WHERE id=$1),
            (SELECT count(*) FROM pos.payments WHERE checkout_id=$2),
            (SELECT count(*) FROM pos.cash_movements WHERE shift_id=$3),
            (SELECT count(*) FROM pos.print_jobs WHERE printer_id=$4),
            (SELECT count(*) FROM pos.payment_attempts WHERE checkout_id=$2)",
    )
    .bind(series)
    .bind(id)
    .bind(shift)
    .bind(printer)
    .fetch_one(admin)
    .await
    .unwrap();
    assert_eq!(rollback, (1, 0, 0, 0, 1));
    assert_eq!(
        get(app, &staff, &checkout_path, StatusCode::OK).await["data"]["status"],
        "REVIEW"
    );

    let mut competing = commit.clone();
    competing["command_id"] = json!(Uuid::new_v4());
    let (one, two) = tokio::join!(
        send(app, owner, Method::POST, &commit_path, Some(&commit), None),
        send(
            app,
            owner,
            Method::POST,
            &commit_path,
            Some(&competing),
            None
        ),
    );
    let (winner, response, loser) = if one.0 == StatusCode::OK {
        (&commit, one, two)
    } else {
        (&competing, two, one)
    };
    assert_eq!(loser.0, StatusCode::CONFLICT, "{}", loser.1);
    let committed = expect_status(response, StatusCode::OK);
    assert_eq!(committed["data"]["status"], "COMMITTED");
    // Recovery and replay must work after the caller discards a successful response.
    let recovered = get(app, &staff, &checkout_path, StatusCode::OK).await;
    let replayed = post(app, owner, &commit_path, winner, StatusCode::OK).await;
    assert_eq!(recovered["data"], committed["data"]);
    assert_eq!(replayed["data"], committed["data"]);
    let mut mismatch = winner.clone();
    mismatch["review_resolution"] = json!("Different reconciliation");
    assert_eq!(
        post(app, owner, &commit_path, &mismatch, StatusCode::CONFLICT).await["error"]["code"],
        "IDEMPOTENCY_CONFLICT"
    );
    let receipt_id = Uuid::parse_str(recovered["data"]["receipt_id"].as_str().unwrap()).unwrap();
    let receipt_path = format!("/v1/receipts/{receipt_id}");
    let receipt = get(app, &staff, &receipt_path, StatusCode::OK).await;
    get(app, &other, &receipt_path, StatusCode::NOT_FOUND).await;
    let listed = get(app, &staff, "/v1/receipts?limit=1", StatusCode::OK).await;
    let item = &listed["data"]["items"][0];
    assert_eq!(item["receipt_id"], json!(receipt_id));
    assert_eq!(item["series_id"], json!(series));
    assert_eq!(item["total_lak"], json!(due));
    assert_eq!(item["currency"], "LAK");
    assert_eq!(item["business_date"], receipt["data"]["business_date"]);
    assert!(item.get("settlement").is_none());
    assert_eq!(
        get(app, owner, "/v1/receipts?limit=1", StatusCode::OK).await["data"],
        listed["data"]
    );
    let other_list = get(app, &other, "/v1/receipts", StatusCode::OK).await;
    assert!(
        !other_list["data"]["items"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["receipt_id"] == json!(receipt_id))
    );
    get(
        app,
        &other,
        &format!("/v1/receipts?after={receipt_id}"),
        StatusCode::NOT_FOUND,
    )
    .await;
    get(app, kitchen, "/v1/receipts", StatusCode::FORBIDDEN).await;
    get(app, owner, "/v1/receipts?limit=0", StatusCode::BAD_REQUEST).await;
    get(
        app,
        owner,
        "/v1/receipts?store_id=ignored",
        StatusCode::BAD_REQUEST,
    )
    .await;
    assert_eq!(receipt["data"]["quote"], frozen["data"]["quote"]);
    let replay_create = post(app, &staff, &start_path, &start, StatusCode::OK).await;
    assert_eq!(replay_create["data"]["status"], "COMMITTED");
    assert_eq!(replay_create["data"]["collection_allowed"], false);
    assert_eq!(replay_create["data"]["receipt_id"], json!(receipt_id));

    assert_eq!(receipt["data"]["settlement"]["change_lak"], 100);
    assert_eq!(receipt["data"]["settlement"]["transfer_applied_lak"], 1000);
    let amounts: (i64,i64,i64,i64,i64) = sqlx::query_as(
        "SELECT r.receipt_no,r.total,sum(l.total)::bigint,
            (SELECT sum(signed_amount)::bigint FROM pos.cash_movements WHERE shift_id=$2),
            (SELECT count(*) FROM pos.payments WHERE checkout_id=$3)
         FROM pos.receipts r JOIN pos.receipt_lines l ON (l.tenant_id,l.store_id,l.receipt_id)=(r.tenant_id,r.store_id,r.id)
         WHERE r.id=$1 GROUP BY r.id,r.tenant_id,r.store_id",
    ).bind(receipt_id).bind(shift).bind(id).fetch_one(admin).await.unwrap();
    assert_eq!(amounts, (1, due, due, cash, 1));
    let now: Vec<(Uuid, i64, String)> = sqlx::query_as(
        "SELECT id,version,status FROM pos.production_jobs WHERE id=ANY($1) ORDER BY id",
    )
    .bind(states.iter().map(|row| row.0).collect::<Vec<_>>())
    .fetch_all(admin)
    .await
    .unwrap();
    assert_eq!(now, states);
    assert_eq!(
        sqlx::query_scalar::<_, String>("SELECT status FROM pos.tickets WHERE id=$1")
            .bind(ticket)
            .fetch_one(admin)
            .await
            .unwrap(),
        "CLOSED"
    );
    let count = sqlx::query("UPDATE pos.print_jobs SET status='FAILED' WHERE payload->>'receipt_id'=$1 AND status='PENDING'")
        .bind(receipt_id.to_string()).execute(admin).await.unwrap().rows_affected();
    assert_eq!(count, 1);
    assert_eq!(
        get(app, &staff, &receipt_path, StatusCode::OK).await["data"],
        receipt["data"]
    );
    println!(
        "PASS FIN-02 API: conserved frozen quote, scope, exact review and replay, atomic rollback, mixed tenders, ledger, receipt and print failure"
    );

    assert_eq!(receipt["data"]["business_timezone"], "Asia/Vientiane");
    assert_eq!(receipt["data"]["business_day_cutoff"], "00:00:00");
    assert_eq!(receipt["data"]["business_time_version"], 1);
    let timestamp_match: bool = sqlx::query_scalar(
        "SELECT r.business_date = ((p.committed_at AT TIME ZONE (r.snapshot->>'business_timezone'))
             - ((r.snapshot->>'business_day_cutoff')::time - time '00:00'))::date
             AND m.created_at=p.committed_at
         FROM pos.receipts r JOIN pos.payments p ON (p.tenant_id,p.store_id,p.id)=(r.tenant_id,r.store_id,r.payment_id)
         JOIN pos.cash_movements m ON (m.tenant_id,m.store_id,m.source_id)=(p.tenant_id,p.store_id,p.id)
         WHERE r.id=$1")
        .bind(receipt_id).fetch_one(admin).await.unwrap();
    assert!(timestamp_match);
    let version: i64 = sqlx::query_scalar("UPDATE pos.stores SET day_cutoff='04:00' WHERE (tenant_id,id)=($1,$2) RETURNING business_time_version")
        .bind(tenant).bind(store).fetch_one(admin).await.unwrap();
    assert_eq!(version, 2);
    assert!(
        sqlx::query("UPDATE pos.stores SET business_time_version=1 WHERE (tenant_id,id)=($1,$2)")
            .bind(tenant)
            .bind(store)
            .execute(admin)
            .await
            .is_err()
    );
    assert_eq!(
        get(app, &staff, &receipt_path, StatusCode::OK).await["data"],
        receipt["data"]
    );
    println!(
        "PASS FIN-02 receipt preserves immutable business date timezone/cutoff version and matching cash ledger timestamp"
    );
    let context = CheckoutContext {
        app,
        admin,
        device,
        staff: &staff,
        owner,
        register,
        shift,
    };
    context.expire_cancel_and_pay().await;
    context.capped_discount_cancel().await;
    context.discounted_sales().await;
    context.precollection_guards().await;
    context.authorize_free_sale().await;
    context.staff_discount_limit().await;
    context.bulk_catalog_checkout().await;
    let first = get(app, owner, "/v1/receipts?limit=1", StatusCode::OK).await;
    let cursor = first["data"]["next_after"].as_str().unwrap();
    let second = get(
        app,
        owner,
        &format!("/v1/receipts?limit=1&after={cursor}"),
        StatusCode::OK,
    )
    .await;
    assert_ne!(
        first["data"]["items"][0]["receipt_id"],
        second["data"]["items"][0]["receipt_id"]
    );
    assert!(
        first["data"]["items"][0]["committed_at"].as_str().unwrap()
            >= second["data"]["items"][0]["committed_at"].as_str().unwrap()
    );
    println!(
        "PASS FIN-02 current-store receipt history grant, immutable stored amounts and stable cursor"
    );
    finance::exercise(finance::Fixture {
        app,
        admin,
        device,
        owner,
        staff: &staff,
        other: &other,
        receipt_id,
        original: &receipt,
    })
    .await;
}

struct CheckoutContext<'a> {
    app: &'a Router,
    admin: &'a PgPool,
    device: &'a PgDeviceAuth,
    staff: &'a Session,
    owner: &'a Session,
    register: Uuid,
    shift: Uuid,
}

impl CheckoutContext<'_> {
    async fn bulk_catalog_checkout(&self) {
        let catalog = get(self.app, self.staff, "/v1/catalog/snapshot", StatusCode::OK).await;
        let product = catalog["data"]["products"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["id"] == json!(fixture(920)))
            .unwrap();
        let old_price = product["effective_base_price_lak"].as_i64().unwrap();
        let old_ticket = self.ticket("QA pre-bulk historical price", old_price).await;
        let new_price = 12000;
        let bulk = json!({"command_id":Uuid::new_v4(),"rows":[{"id":fixture(920),"expected_version":product["store_version"]}],
            "patch":{"branch_price":{"kind":"override","price_lak":new_price},"available":true}});
        post(
            self.app,
            self.owner,
            "/v1/products/bulk-update",
            &bulk,
            StatusCode::OK,
        )
        .await;
        let mut stale = self.counter_round(old_price).await;
        stale["ticket_id"] = json!(Uuid::new_v4());
        stale["name"] = json!("QA old price must reject");
        let stale_result = post(
            self.app,
            self.staff,
            "/v1/tickets",
            &stale,
            StatusCode::CONFLICT,
        )
        .await;
        assert_eq!(stale_result["error"]["code"], "PRICE_CHANGED");
        let new_ticket = self.ticket("QA post-bulk current price", new_price).await;
        for (ticket, expected) in [(old_ticket, old_price), (new_ticket, new_price)] {
            let checkout = Uuid::new_v4();
            let quote = post(
                self.app,
                self.staff,
                &format!("/v1/tickets/{ticket}/checkout"),
                &self.request(checkout, 1),
                StatusCode::OK,
            )
            .await;
            assert_eq!(quote["data"]["quote"]["total_due_lak"], expected);
            let payment = json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,
                "tenders":[{"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":expected,"received_lak":expected}]});
            let paid = post(
                self.app,
                self.staff,
                &format!("/v1/checkouts/{checkout}/commit"),
                &payment,
                StatusCode::OK,
            )
            .await;
            let receipt = paid["data"]["receipt_id"].as_str().unwrap();
            let bill = get(
                self.app,
                self.staff,
                &format!("/v1/receipts/{receipt}"),
                StatusCode::OK,
            )
            .await;
            assert_eq!(bill["data"]["quote"]["total_due_lak"], expected);
        }
        println!(
            "PASS MGT01 bulk branch price affects subsequent sales only; stale price rejected, historical receipt and current receipt exact"
        );
    }

    async fn precollection_guards(&self) {
        sqlx::query("UPDATE pos.products SET base_price=10000,version=version+1 WHERE (tenant_id,id)=($1,$2)")
            .bind(fixture(901)).bind(fixture(920)).execute(self.admin).await.unwrap();
        let ticket = self.ticket("QA guarded payment", 10_000).await;
        let path = format!("/v1/tickets/{ticket}/checkout");
        let id = Uuid::new_v4();
        let mut invalid = self.request(id, 1);
        invalid["discount"] = json!({"policy":{"kind":"percent","rate_bps":1000,"rounding":"floor"},"reason":"Synthetic unsupported policy"});
        post(
            self.app,
            self.owner,
            &path,
            &invalid,
            StatusCode::UNPROCESSABLE_ENTITY,
        )
        .await;
        // Configuration guard rejects invalid values; defense-in-depth quote
        // check also rejects a retained invalid fixture before collection.
        assert!(
            sqlx::query("UPDATE pos.stores SET timezone='Invalid/QA' WHERE (tenant_id,id)=($1,$2)")
                .bind(fixture(901))
                .bind(fixture(903))
                .execute(self.admin)
                .await
                .is_err()
        );
        sqlx::query("ALTER TABLE pos.stores DISABLE TRIGGER store_business_timezone_guard")
            .execute(self.admin)
            .await
            .unwrap();
        sqlx::query("UPDATE pos.stores SET timezone='Invalid/QA' WHERE (tenant_id,id)=($1,$2)")
            .bind(fixture(901))
            .bind(fixture(903))
            .execute(self.admin)
            .await
            .unwrap();
        post(
            self.app,
            self.staff,
            &path,
            &self.request(id, 1),
            StatusCode::UNPROCESSABLE_ENTITY,
        )
        .await;
        sqlx::query("UPDATE pos.stores SET timezone='Asia/Vientiane' WHERE (tenant_id,id)=($1,$2)")
            .bind(fixture(901))
            .bind(fixture(903))
            .execute(self.admin)
            .await
            .unwrap();
        sqlx::query("ALTER TABLE pos.stores ENABLE TRIGGER store_business_timezone_guard")
            .execute(self.admin)
            .await
            .unwrap();
        let start = self.request(id, 1);
        let valid = post(self.app, self.staff, &path, &start, StatusCode::OK).await;
        assert_eq!(valid["data"]["collection_allowed"], true);
        let next_number = || async {
            sqlx::query_scalar::<_, i64>(
                "SELECT s.next_no FROM pos.receipt_series s JOIN pos.registers r
                    ON (s.tenant_id,s.store_id,s.id)=(r.tenant_id,r.store_id,r.receipt_series_id)
                    WHERE r.id=$1",
            )
            .bind(self.register)
            .fetch_one(self.admin)
            .await
            .unwrap()
        };
        let before_number = next_number().await;
        let duplicate = json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,
          "tenders":[{"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":5_000,"received_lak":5_000},
                     {"method":"TRANSFER","tender_id":Uuid::new_v4(),"applied_lak":5_000,"received_lak":5_000,
                      "verified":true,"reference":"  qa BANK reference  "}]});
        let rejected = post(
            self.app,
            self.staff,
            &format!("/v1/checkouts/{id}/commit"),
            &duplicate,
            StatusCode::CONFLICT,
        )
        .await;
        assert_eq!(rejected["error"]["code"], "PAYMENT_REVIEW_REQUIRED");
        assert_eq!(
            sqlx::query_scalar::<_, i64>("SELECT count(*) FROM pos.payments WHERE checkout_id=$1")
                .bind(id)
                .fetch_one(self.admin)
                .await
                .unwrap(),
            0
        );
        let checkout = format!("/v1/checkouts/{id}");
        let recovered = get(self.app, self.staff, &checkout, StatusCode::OK).await;
        assert_eq!(
            recovered["data"]["status"], "REVIEW",
            "duplicate response can be lost before a separate review request"
        );
        assert_eq!(recovered["data"]["collection_allowed"], false);
        assert_eq!(recovered["data"]["quote"], valid["data"]["quote"]);
        assert!(recovered["data"]["payment_id"].is_null());
        assert!(recovered["data"]["receipt_id"].is_null());
        assert_eq!(next_number().await, before_number);
        assert_eq!(
            post(self.app, self.staff, &path, &start, StatusCode::OK).await["data"],
            recovered["data"]
        );
        let retry = post(
            self.app,
            self.staff,
            &format!("{checkout}/commit"),
            &duplicate,
            StatusCode::CONFLICT,
        )
        .await;
        assert_eq!(retry["error"]["code"], "PAYMENT_REVIEW_REQUIRED");
        let attempts: Vec<(String,)> =
            sqlx::query_as("SELECT outcome FROM pos.payment_attempts WHERE checkout_id=$1")
                .bind(id)
                .fetch_all(self.admin)
                .await
                .unwrap();
        assert_eq!(attempts, vec![("TRANSFER_REFERENCE_CONFLICT".to_owned(),)]);
        let mut recollect = duplicate.clone();
        recollect["command_id"] = json!(Uuid::new_v4());
        recollect["expected_version"] = recovered["data"]["checkout_version"].clone();
        recollect["tenders"][1]["reference"] = json!("Another QA reference");
        post(
            self.app,
            self.staff,
            &format!("{checkout}/commit"),
            &recollect,
            StatusCode::CONFLICT,
        )
        .await;
        let cancel = json!({"command_id":Uuid::new_v4(),"expected_version":recovered["data"]["checkout_version"],
            "no_funds_collected":true,"reason":"Synthetic duplicate attempt had no funds collected"});
        post(
            self.app,
            self.staff,
            &format!("{checkout}/cancel"),
            &cancel,
            StatusCode::FORBIDDEN,
        )
        .await;
        post(
            self.app,
            self.owner,
            &format!("{checkout}/cancel"),
            &cancel,
            StatusCode::OK,
        )
        .await;
        println!(
            "PASS FIN-02 server rounding, timezone validation, durable duplicate transfer REVIEW, safe replay and Owner resolution"
        );
    }

    async fn counter_round(&self, price: i64) -> Value {
        let catalog = get(self.app, self.staff, "/v1/catalog/snapshot", StatusCode::OK).await;
        json!({"command_id":Uuid::new_v4(),"catalog_version":catalog["data"]["catalog_version"],
            "items":[{"product_id":fixture(920),"quantity":1,"expected_unit_price_lak":price,
            "expected_route_version":catalog["data"]["routing_version"],"modifier_option_ids":[]}]})
    }

    async fn ticket(&self, name: &str, price: i64) -> Uuid {
        let id = Uuid::new_v4();
        let mut input = self.counter_round(price).await;
        input["ticket_id"] = json!(id);
        input["name"] = json!(name);
        post(
            self.app,
            self.staff,
            "/v1/tickets",
            &input,
            StatusCode::CREATED,
        )
        .await;
        id
    }

    fn request(&self, id: Uuid, version: i64) -> Value {
        json!({"command_id":Uuid::new_v4(),"checkout_id":id,"expected_version":version,
            "register_id":self.register,"shift_id":self.shift})
    }

    async fn expire_cancel_and_pay(&self) {
        let ticket = self.ticket("FIN02 checkout race", 10_000).await;
        let start_path = format!("/v1/tickets/{ticket}/checkout");
        let round_path = format!("/v1/tickets/{ticket}/rounds");
        let id = Uuid::new_v4();
        let start = self.request(id, 1);
        let mut round = self.counter_round(10_000).await;
        round["expected_version"] = json!(1);
        let (checkout, append) = tokio::join!(
            send(
                self.app,
                self.staff,
                Method::POST,
                &start_path,
                Some(&start),
                None
            ),
            send(
                self.app,
                self.staff,
                Method::POST,
                &round_path,
                Some(&round),
                None
            ),
        );
        let active = match (checkout.0, append.0) {
            (StatusCode::OK, StatusCode::CONFLICT) => checkout.1,
            (StatusCode::CONFLICT, StatusCode::OK) => {
                post(
                    self.app,
                    self.staff,
                    &start_path,
                    &self.request(id, 2),
                    StatusCode::OK,
                )
                .await
            }
            _ => panic!("checkout/append race did not serialize: {checkout:?} {append:?}"),
        };
        let due = active["data"]["quote"]["total_due_lak"].as_i64().unwrap();
        assert!(matches!(due, 10_000 | 20_000));
        let path = format!("/v1/checkouts/{id}");
        // Move only the scratch expiry clock. Ordinary callers cannot modify the frozen row.
        let mut clock = self.admin.begin().await.unwrap();
        sqlx::query("ALTER TABLE pos.checkout_sessions DISABLE TRIGGER immutable_checkout_quote")
            .execute(clock.as_mut())
            .await
            .unwrap();
        sqlx::query("UPDATE pos.checkout_sessions SET expires_at=clock_timestamp()-interval '1 second' WHERE id=$1")
            .bind(id).execute(clock.as_mut()).await.unwrap();
        sqlx::query("ALTER TABLE pos.checkout_sessions ENABLE TRIGGER immutable_checkout_quote")
            .execute(clock.as_mut())
            .await
            .unwrap();
        clock.commit().await.unwrap();
        let tender = json!({"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":due,"received_lak":due});
        let payment = json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,"tenders":[tender]});
        assert_eq!(
            post(
                self.app,
                self.staff,
                &format!("{path}/commit"),
                &payment,
                StatusCode::CONFLICT
            )
            .await["error"]["code"],
            "PAYMENT_REVIEW_REQUIRED"
        );
        let cancellation = json!({"command_id":Uuid::new_v4(),"expected_version":1,"no_funds_collected":true,"reason":"Synthetic no funds confirmed"});
        let expired = post(
            self.app,
            self.staff,
            &format!("{path}/cancel"),
            &cancellation,
            StatusCode::OK,
        )
        .await;
        assert_eq!(expired["data"]["status"], "EXPIRED");
        let another = Uuid::new_v4();
        post(
            self.app,
            self.staff,
            &start_path,
            &self.request(another, expired["data"]["ticket_version"].as_i64().unwrap()),
            StatusCode::OK,
        )
        .await;
        sqlx::query("UPDATE pos.printer_routes SET active=false WHERE (tenant_id,store_id)=($1,$2) AND document_type='RECEIPT'")
            .bind(fixture(901)).bind(fixture(903)).execute(self.admin).await.unwrap();
        let mut partial = payment.clone();
        partial["tenders"][0]["received_lak"] = json!(due - 1);
        post(
            self.app,
            self.staff,
            &format!("/v1/checkouts/{another}/commit"),
            &partial,
            StatusCode::UNPROCESSABLE_ENTITY,
        )
        .await;
        let settled = post(
            self.app,
            self.staff,
            &format!("/v1/checkouts/{another}/commit"),
            &payment,
            StatusCode::OK,
        )
        .await;
        assert_eq!(settled["data"]["status"], "COMMITTED");
        let new_receipt = get(
            self.app,
            self.staff,
            &format!(
                "/v1/receipts/{}",
                settled["data"]["receipt_id"].as_str().unwrap()
            ),
            StatusCode::OK,
        )
        .await;
        assert_eq!(new_receipt["data"]["business_day_cutoff"], "04:00:00");
        assert_eq!(new_receipt["data"]["business_time_version"], 2);

        let intent: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM pos.outbox_events o JOIN pos.store_event_stream e ON
             (o.tenant_id,o.store_id,o.event_id)=(e.tenant_id,e.store_id,e.event_id)
             WHERE e.payload->>'ticket_id'=$1::uuid::text AND o.consumer='receipt_print' AND e.event_type='payment.committed'",
        ).bind(ticket).fetch_one(self.admin).await.unwrap();
        assert_eq!(intent, 1);
        println!(
            "PASS FIN-02 concurrent append/checkout, explicit safe expiry, partial rejection, exact cash, and unrouted print intent"
        );
    }

    async fn capped_discount_cancel(&self) {
        let ticket = self.ticket("FIN02 capped discount cancel", 10_000).await;
        let id = Uuid::new_v4();
        let path = format!("/v1/tickets/{ticket}/checkout");
        let mut request = self.request(id, 1);
        request["discount"] =
            json!({"policy":{"kind":"fixed","amount_lak":20_000},"reason":"Synthetic cap"});
        let quote = post(self.app, self.owner, &path, &request, StatusCode::OK).await;
        assert_eq!(quote["data"]["discount"]["amount_lak"], 10_000);
        assert_eq!(quote["data"]["quote"]["total_due_lak"], 0);
        let cancelled = post(self.app,self.owner,&format!("/v1/checkouts/{id}/cancel"),
            &json!({"command_id":Uuid::new_v4(),"expected_version":1,"no_funds_collected":true,"reason":"No funds collected"}),
            StatusCode::OK).await;
        let fresh_id = Uuid::new_v4();
        let fresh = post(
            self.app,
            self.owner,
            &path,
            &self.request(
                fresh_id,
                cancelled["data"]["ticket_version"].as_i64().unwrap(),
            ),
            StatusCode::OK,
        )
        .await;
        assert_eq!(fresh["data"]["quote"]["total_due_lak"], 10_000);
        assert!(fresh["data"].get("discount").is_none());
        post(self.app,self.owner,&format!("/v1/checkouts/{fresh_id}/cancel"),
            &json!({"command_id":Uuid::new_v4(),"expected_version":1,"no_funds_collected":true,"reason":"No funds collected"}),
            StatusCode::OK).await;
        let adjustments: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM pos.ticket_adjustments WHERE origin_ticket_id=$1",
        )
        .bind(ticket)
        .fetch_one(self.admin)
        .await
        .unwrap();
        assert_eq!(adjustments, 0);
        println!(
            "PASS FIN-02 capped discount and explicit no-funds cancellation only discard the checkout quote"
        );
    }

    async fn discounted_sales(&self) {
        // Actual permitted fixed and percent quote requests, not direct inserts
        // into ticket_adjustments. Changing an active checkout quote is forbidden.
        for (price, policy, discount, tenders) in [
            (
                350_000,
                json!({"kind":"fixed","amount_lak":35_000}),
                35_000,
                json!([{"method":"TRANSFER","tender_id":Uuid::new_v4(),"applied_lak":100_000,
                    "received_lak":100_000,"verified":true,"reference":"QA mixed discount"},
                    {"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":215_000,"received_lak":250_000}]),
            ),
            (
                265_000,
                json!({"kind":"percent","rate_bps":1000,"rounding":"half_up"}),
                26_500,
                json!([{"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":238_500,"received_lak":250_000}]),
            ),
        ] {
            sqlx::query("UPDATE pos.products SET base_price=$3,version=version+1 WHERE (tenant_id,id)=($1,$2)")
                .bind(fixture(901)).bind(fixture(920)).bind(price).execute(self.admin).await.unwrap();
            let ticket = self.ticket(&format!("FIN02 discount {price}"), price).await;
            let id = Uuid::new_v4();
            let start_path = format!("/v1/tickets/{ticket}/checkout");
            let mut create = self.request(id, 1);
            create["discount"] = json!({"policy":policy,"reason":"Synthetic discounted checkout"});
            post(
                self.app,
                self.staff,
                &start_path,
                &create,
                StatusCode::FORBIDDEN,
            )
            .await;
            let quote =
                post(self.app, self.owner, &start_path, &create, StatusCode::OK).await["data"]
                    .clone();
            assert_eq!(quote["quote"]["gross_lak"], price);
            assert_eq!(quote["quote"]["discount_lak"], discount);
            assert_eq!(quote["quote"]["total_due_lak"], price - discount);
            assert_eq!(quote["discount"]["amount_lak"], discount);
            assert_eq!(
                post(self.app, self.owner, &start_path, &create, StatusCode::OK).await["data"],
                quote
            );
            let paid = post(self.app, self.owner, &format!("/v1/checkouts/{id}/commit"),
                &json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,"tenders":tenders}), StatusCode::OK).await;
            let receipt = get(
                self.app,
                self.owner,
                &format!(
                    "/v1/receipts/{}",
                    paid["data"]["receipt_id"].as_str().unwrap()
                ),
                StatusCode::OK,
            )
            .await;
            assert_eq!(receipt["data"]["quote"], quote["quote"]);
            assert_eq!(receipt["data"]["checkout_discount"], quote["discount"]);
            let stored: (i64,i64) = sqlx::query_as(
                "SELECT r.discount,r.total FROM pos.receipts r JOIN pos.payments p
                ON (p.tenant_id,p.store_id,p.id)=(r.tenant_id,r.store_id,r.payment_id) WHERE p.checkout_id=$1")
                .bind(id).fetch_one(self.admin).await.unwrap();
            assert_eq!(stored, (discount, price - discount));
        }
        println!(
            "PASS FIN-02 fixed/percent discount API, default-denied Staff, exact receipts and conserved quote"
        );
    }

    async fn staff_discount_limit(&self) {
        sqlx::query("UPDATE pos.products SET base_price=10000,version=version+1 WHERE (tenant_id,id)=($1,$2)")
            .bind(fixture(901)).bind(fixture(920)).execute(self.admin).await.unwrap();
        let ticket = self.ticket("FIN02 bounded Staff discount", 10_000).await;
        let member = fixture(907);
        sqlx::query(
            "INSERT INTO pos.employee_permissions
            (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit)
            VALUES ($1,gen_random_uuid(),$2,$3,'discount.apply',true,1000)
            ON CONFLICT (tenant_id,membership_id,store_id,permission_key)
            DO UPDATE SET allowed=true,amount_limit=1000",
        )
        .bind(fixture(901))
        .bind(member)
        .bind(fixture(903))
        .execute(self.admin)
        .await
        .unwrap();
        let grant = activate(self.admin, self.device, fixture(901), fixture(903), member).await;
        let staff_id = grant.identity.device_id;
        let staff = Session::Native(grant.access.expose_for_delivery().to_string());
        post_binding(self.app, self.owner, staff_id, self.register, 1).await;
        let id = Uuid::new_v4();
        let path = format!("/v1/tickets/{ticket}/checkout");
        let mut request = self.request(id, 1);
        request["discount"] =
            json!({"policy":{"kind":"fixed","amount_lak":2000},"reason":"Above grant"});
        post(self.app, &staff, &path, &request, StatusCode::FORBIDDEN).await;
        request["discount"] =
            json!({"policy":{"kind":"fixed","amount_lak":500},"reason":"Within grant"});
        let quote = post(self.app, &staff, &path, &request, StatusCode::OK).await;
        assert_eq!(quote["data"]["quote"]["total_due_lak"], 9500);
        assert_eq!(quote["data"]["discount"]["amount_lak"], 500);
        let pay = json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,
            "tenders":[{"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":9500,"received_lak":10000}]});
        post(
            self.app,
            &staff,
            &format!("/v1/checkouts/{id}/commit"),
            &pay,
            StatusCode::OK,
        )
        .await;
        println!("PASS FIN-02 amount-bounded Staff discount grant enforced on server quote");
        // A second synthetic quote is blocked from collection after current
        // discount authority changes, while its exact recoverable state remains.
        let second_ticket = self
            .ticket("FIN02 discount authority changed", 10_000)
            .await;
        let second_id = Uuid::new_v4();
        let second_path = format!("/v1/tickets/{second_ticket}/checkout");
        let mut second_request = self.request(second_id, 1);
        second_request["discount"] =
            json!({"policy":{"kind":"fixed","amount_lak":500},"reason":"Within prior grant"});
        let started = post(
            self.app,
            &staff,
            &second_path,
            &second_request,
            StatusCode::OK,
        )
        .await;
        assert_eq!(started["data"]["collection_allowed"], true);
        sqlx::query(
            "UPDATE pos.employee_permissions SET amount_limit=100
            WHERE (tenant_id,membership_id,store_id,permission_key)=($1,$2,$3,'discount.apply')",
        )
        .bind(fixture(901))
        .bind(member)
        .bind(fixture(903))
        .execute(self.admin)
        .await
        .unwrap();
        get(
            self.app,
            &staff,
            &format!("/v1/checkouts/{second_id}"),
            StatusCode::UNAUTHORIZED,
        )
        .await;
        // Refresh the original bound device; binding another device while
        // the member has unresolved checkout is deliberately prohibited.
        let fresh = self
            .device
            .refresh(
                &grant.refresh.expose_for_delivery(),
                "192.0.2.78".parse().unwrap(),
                Uuid::new_v4(),
            )
            .await
            .unwrap();
        assert_eq!(fresh.identity.device_id, staff_id);
        let current_staff = Session::Native(fresh.access.expose_for_delivery().to_string());
        let recovered = get(
            self.app,
            &current_staff,
            &format!("/v1/checkouts/{second_id}"),
            StatusCode::OK,
        )
        .await;
        assert_eq!(recovered["data"]["collection_allowed"], false);
        assert_eq!(recovered["data"]["status"], "ACTIVE");
        assert_eq!(recovered["data"]["quote"], started["data"]["quote"]);
        let replay = post(
            self.app,
            &current_staff,
            &second_path,
            &second_request,
            StatusCode::OK,
        )
        .await;
        assert_eq!(replay["data"], recovered["data"]);
        let denied = json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,
            "tenders":[{"method":"CASH","tender_id":Uuid::new_v4(),"applied_lak":9500,"received_lak":10000}]});
        post(
            self.app,
            &current_staff,
            &format!("/v1/checkouts/{second_id}/commit"),
            &denied,
            StatusCode::FORBIDDEN,
        )
        .await;
        let owner_view = get(
            self.app,
            self.owner,
            &format!("/v1/checkouts/{second_id}"),
            StatusCode::OK,
        )
        .await;
        assert_eq!(owner_view["data"]["collection_allowed"], true);
        // No physical funds were collected in this synthetic test.
        post(
            self.app,
            self.owner,
            &format!("/v1/checkouts/{second_id}/cancel"),
            &json!({"command_id":Uuid::new_v4(),"expected_version":1,
            "no_funds_collected":true,"reason":"Synthetic checkout cancelled"}),
            StatusCode::OK,
        )
        .await;
        println!(
            "PASS FIN-02 current Staff discount cap blocks collection on GET and exact create replay; quote recoverable"
        );
    }

    async fn authorize_free_sale(&self) {
        sqlx::query(
            "UPDATE pos.products SET base_price=0,version=version+1 WHERE (tenant_id,id)=($1,$2)",
        )
        .bind(fixture(901))
        .bind(fixture(920))
        .execute(self.admin)
        .await
        .unwrap();
        let ticket = self.ticket("FIN02 free checkout", 0).await;
        let id = Uuid::new_v4();
        let start = post(
            self.app,
            self.staff,
            &format!("/v1/tickets/{ticket}/checkout"),
            &self.request(id, 1),
            StatusCode::OK,
        )
        .await;
        assert_eq!(start["data"]["quote"]["total_due_lak"], 0);
        let path = format!("/v1/checkouts/{id}/commit");
        let mut body =
            json!({"command_id":Uuid::new_v4(),"expected_version":1,"confirmed":true,"tenders":[]});
        post(
            self.app,
            self.owner,
            &path,
            &body,
            StatusCode::UNPROCESSABLE_ENTITY,
        )
        .await;
        body["authorize_zero_total"] = json!(true);
        post(self.app, self.staff, &path, &body, StatusCode::FORBIDDEN).await;
        post(self.app, self.owner, &path, &body, StatusCode::OK).await;
        let stored: (i64, i64, i64) = sqlx::query_as(
            "SELECT p.amount,
            (SELECT count(*) FROM pos.payment_tenders t WHERE t.payment_id=p.id),
            (SELECT count(*) FROM pos.cash_movements m WHERE m.source_id=p.id)
            FROM pos.payments p WHERE p.checkout_id=$1",
        )
        .bind(id)
        .fetch_one(self.admin)
        .await
        .unwrap();
        assert_eq!(stored, (0, 0, 0));
        println!("PASS FIN-02 explicit Owner zero-total authorization without a fake cash tender");
    }
}
