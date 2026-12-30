//! FIN-02 scenarios through the real Axum router, using the existing synthetic OPS fixture.
use super::*;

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
    let series = Uuid::new_v4();
    let printer = Uuid::new_v4();
    let member = fixture(907);
    let other_member = fixture(928);
    sqlx::query("INSERT INTO pos.receipt_series (tenant_id,store_id,id,document_type) VALUES ($1,$2,$3,'RECEIPT')")
        .bind(tenant).bind(store).bind(series).execute(admin).await.unwrap();
    sqlx::query("INSERT INTO pos.registers (tenant_id,store_id,id,name,receipt_series_id) VALUES ($1,$2,$3,'QA register',$4)")
        .bind(tenant).bind(store).bind(register).bind(series).execute(admin).await.unwrap();
    sqlx::query(
        "INSERT INTO pos.shifts (tenant_id,store_id,id,register_id,opened_by,opening_cash)
                 VALUES ($1,$2,$3,$4,$5,500)",
    )
    .bind(tenant)
    .bind(store)
    .bind(shift)
    .bind(register)
    .bind(member)
    .execute(admin)
    .await
    .unwrap();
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
    for (branch, id) in [(store, member), (fixture(904), other_member)] {
        for capability in ["payment.collect", "receipt.read"] {
            sqlx::query("INSERT INTO pos.employee_permissions
                (tenant_id,id,membership_id,store_id,permission_key,allowed)
                VALUES ($1,gen_random_uuid(),$2,$3,$4,true)
                ON CONFLICT (tenant_id,membership_id,store_id,permission_key) DO UPDATE SET allowed=true,amount_limit=NULL")
                .bind(tenant).bind(id).bind(branch).bind(capability).execute(admin).await.unwrap();
        }
    }
    let staff = Session::Native(
        activate(admin, device, tenant, store, member)
            .await
            .access
            .expose_for_delivery()
            .to_string(),
    );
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
    sqlx::query(
        "UPDATE pos.devices SET register_id=$4 WHERE (tenant_id,store_id,membership_id)=($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store)
    .bind(member)
    .bind(register)
    .execute(admin)
    .await
    .unwrap();
    post(app, kitchen, &start_path, &start, StatusCode::FORBIDDEN).await;
    post(app, &other, &start_path, &start, StatusCode::NOT_FOUND).await;
    post(app, &staff, &start_path, &json!({"command_id":Uuid::new_v4(),"checkout_id":Uuid::new_v4(),
        "expected_version":split["source_version"],"register_id":register,"shift_id":Uuid::new_v4()}),
        StatusCode::UNPROCESSABLE_ENTITY).await;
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
    assert_eq!(receipt["data"]["quote"], frozen["data"]["quote"]);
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

    let context = CheckoutContext {
        app,
        admin,
        staff: &staff,
        owner,
        register,
        shift,
    };
    context.expire_cancel_and_pay().await;
    context.authorize_free_sale().await;
}

struct CheckoutContext<'a> {
    app: &'a Router,
    admin: &'a PgPool,
    staff: &'a Session,
    owner: &'a Session,
    register: Uuid,
    shift: Uuid,
}

impl CheckoutContext<'_> {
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
