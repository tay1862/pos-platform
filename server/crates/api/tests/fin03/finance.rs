//! Actual Axum and scoped PostgreSQL coverage for the shift/refund lifecycle.
use super::*;

pub(super) struct Fixture<'a> {
    pub app: &'a Router,
    pub admin: &'a PgPool,
    pub device: &'a PgDeviceAuth,
    pub owner: &'a Session,
    pub staff: &'a Session,
    pub other: &'a Session,
    pub receipt_id: Uuid,
    pub original: &'a Value,
}

pub(super) async fn exercise(f: Fixture<'_>) {
    let Fixture {
        app,
        admin,
        device,
        owner,
        staff,
        other,
        receipt_id,
        original,
    } = f;
    let register = Uuid::new_v4();
    let shift = Uuid::new_v4();
    post(
        app,
        owner,
        "/v1/registers",
        &json!({"id":register,"command_id":Uuid::new_v4(),"name":"QA refund drawer"}),
        StatusCode::CREATED,
    )
    .await;
    let open = json!({"command_id":Uuid::new_v4(),"shift_id":shift,"register_id":register,"opening_cash_lak":500_000});
    post(app, staff, "/v1/shifts/open", &open, StatusCode::FORBIDDEN).await;
    let opened = post(app, owner, "/v1/shifts/open", &open, StatusCode::OK).await;
    assert_eq!(opened["data"]["version"], 1);
    assert_eq!(opened["data"]["opening_cash_lak"], 500_000);
    assert_eq!(
        post(app, owner, "/v1/shifts/open", &open, StatusCode::OK).await["data"],
        opened["data"]
    );
    let mut duplicate_shift = open.clone();
    duplicate_shift["command_id"] = json!(Uuid::new_v4());
    duplicate_shift["shift_id"] = json!(Uuid::new_v4());
    post(
        app,
        owner,
        "/v1/shifts/open",
        &duplicate_shift,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    get(
        app,
        other,
        &format!("/v1/shifts?register_id={register}"),
        StatusCode::FORBIDDEN,
    )
    .await;

    let move_path = format!("/v1/shifts/{shift}/movements");
    let move_in = json!({"command_id":Uuid::new_v4(),"kind":"IN","expected_version":1,
          "signed_amount_lak":100_000,"reason":"Synthetic till cash-in"});
    assert_eq!(
        post(app, owner, &move_path, &move_in, StatusCode::OK).await["data"]["version"],
        2
    );
    assert_eq!(
        post(app, owner, &move_path, &move_in, StatusCode::OK).await["data"]["version"],
        2
    );
    let mut stale = move_in.clone();
    stale["command_id"] = json!(Uuid::new_v4());
    post(app, owner, &move_path, &stale, StatusCode::CONFLICT).await;
    let move_out = json!({"command_id":Uuid::new_v4(),"kind":"OUT","expected_version":2,
          "signed_amount_lak":-250_000,"reason":"Synthetic till cash-out"});
    assert_eq!(
        post(app, owner, &move_path, &move_out, StatusCode::OK).await["data"]["version"],
        3
    );
    let adjustment = json!({"command_id":Uuid::new_v4(),"kind":"ADJUSTMENT","expected_version":3,
          "signed_amount_lak":10,"reason":"Synthetic Owner inspected correction"});
    post(app, staff, &move_path, &adjustment, StatusCode::FORBIDDEN).await;
    assert_eq!(
        post(app, owner, &move_path, &adjustment, StatusCode::OK).await["data"]["version"],
        4
    );

    let refund_id = Uuid::new_v4();
    let refund_path = format!("/v1/receipts/{receipt_id}/refund");
    let status_path = format!("/v1/receipts/{receipt_id}/refunds/{refund_id}");
    let prepare = json!({"action":"PREPARE","command_id":Uuid::new_v4(),"refund_id":refund_id,
        "register_id":register,"shift_id":shift,"reason":"Synthetic full refund"});
    post(app, staff, &refund_path, &prepare, StatusCode::FORBIDDEN).await;
    let prepared = post(app, owner, &refund_path, &prepare, StatusCode::OK).await;
    let original_payment = &original["data"]["settlement"];
    let cash = original_payment["cash_applied_lak"].as_i64().unwrap();
    let total = original_payment["total_due_lak"].as_i64().unwrap();
    let transfer = original_payment["tenders"]
        .as_array()
        .unwrap()
        .iter()
        .find(|v| v["method"] == "TRANSFER")
        .unwrap();
    assert_eq!(prepared["data"]["status"], "PENDING");
    assert_eq!(prepared["data"]["start_return_allowed"], true);
    let restored = get(app, owner, &refund_path, StatusCode::OK).await;
    assert_eq!(restored["data"]["refund_id"], json!(refund_id));
    assert_eq!(restored["data"]["start_return_allowed"], false);
    let replayed = post(app, owner, &refund_path, &prepare, StatusCode::OK).await;
    assert_eq!(replayed["data"]["status"], "PENDING");
    assert_eq!(replayed["data"]["start_return_allowed"], false);

    assert_eq!(prepared["data"]["plan"]["refund_total_lak"], total);
    assert_eq!(prepared["data"]["plan"]["cash_refund_lak"], cash);
    assert_eq!(prepared["data"]["plan"]["transfer_refund_lak"], 1000);
    let close_path = format!("/v1/shifts/{shift}/close");
    let close = json!({"command_id":Uuid::new_v4(),"expected_version":4,"actual_cash_lak":300_000,"confirmed":true});
    assert_eq!(
        post(app, owner, &close_path, &close, StatusCode::CONFLICT).await["error"]["code"],
        "PAYMENT_REVIEW_REQUIRED"
    );
    let mut competing = prepare.clone();
    competing["command_id"] = json!(Uuid::new_v4());
    competing["refund_id"] = json!(Uuid::new_v4());
    assert_eq!(
        post(app, owner, &refund_path, &competing, StatusCode::CONFLICT).await["error"]["code"],
        "PAYMENT_REVIEW_REQUIRED"
    );

    let review = json!({"action":"REVIEW","command_id":Uuid::new_v4(),"refund_id":refund_id,
        "expected_version":1,"reason":"Synthetic interrupted return"});
    assert_eq!(
        post(app, owner, &refund_path, &review, StatusCode::OK).await["data"]["status"],
        "REVIEW"
    );
    assert_eq!(
        get(app, owner, &status_path, StatusCode::OK).await["data"]["status"],
        "REVIEW"
    );
    get(app, staff, &status_path, StatusCode::FORBIDDEN).await;
    assert_eq!(
        post(app, owner, &refund_path, &prepare, StatusCode::OK).await["data"]["status"],
        "REVIEW"
    );
    let cancel = json!({"action":"CANCEL","command_id":Uuid::new_v4(),"refund_id":refund_id,
         "expected_version":2,"no_funds_returned":false,"reason":"Synthetic unknown external return"});
    post(app, owner, &refund_path, &cancel, StatusCode::CONFLICT).await;
    let mut commit = json!({"action":"COMMIT","command_id":Uuid::new_v4(),"refund_id":refund_id,"expected_version":2,
         "confirmed":true,"cash_returned":true,"transfer_returns":[],"reconciliation_reason":"Synthetic original funds were verified returned"});
    post(
        app,
        owner,
        &refund_path,
        &commit,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    commit["transfer_returns"] =
        json!([{"original_tender_id":transfer["tender_id"],"reference":"QA outbound transfer"}]);

    // Force a write failure after settlement, ledger and receipt. No partial reversal may remain.
    sqlx::query(
        "ALTER TABLE pos.store_event_stream ADD CONSTRAINT fin03_qa_refund_rollback
        CHECK (event_type<>'refund.committed') NOT VALID",
    )
    .execute(admin)
    .await
    .unwrap();
    post(
        app,
        owner,
        &refund_path,
        &commit,
        StatusCode::SERVICE_UNAVAILABLE,
    )
    .await;
    sqlx::query("ALTER TABLE pos.store_event_stream DROP CONSTRAINT fin03_qa_refund_rollback")
        .execute(admin)
        .await
        .unwrap();
    let rolled_back: (i64,i64,i64)=sqlx::query_as(
        "SELECT (SELECT count(*) FROM pos.refunds WHERE id=$1),
                (SELECT count(*) FROM pos.refund_receipts WHERE refund_id=$1),
                (SELECT count(*) FROM pos.cash_movements WHERE source_type='REFUND' AND source_id=$1)",
    ).bind(refund_id).fetch_one(admin).await.unwrap();
    assert_eq!(rolled_back, (0, 0, 0));
    assert_eq!(
        get(app, owner, &status_path, StatusCode::OK).await["data"]["status"],
        "REVIEW"
    );

    // A profile writer holding the shared store-time key must finish before deriving refund date.
    let mut profile = admin.begin().await.unwrap();
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text||':'||$2::uuid::text,202612310042))")
        .bind(fixture(901)).bind(fixture(903)).execute(profile.as_mut()).await.unwrap();
    let blocker: i32 = sqlx::query_scalar("SELECT pg_backend_pid()")
        .fetch_one(profile.as_mut())
        .await
        .unwrap();
    let commit_response = send(app, owner, Method::POST, &refund_path, Some(&commit), None);
    tokio::pin!(commit_response);
    let blocked = async {
        loop {
            let blocked: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM pg_locks
                     WHERE locktype='advisory' AND NOT granted AND $1=ANY(pg_blocking_pids(pid)))",
            )
            .bind(blocker)
            .fetch_one(admin)
            .await
            .unwrap();
            if blocked {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
    };
    tokio::select! {
        response=&mut commit_response=>panic!("refund crossed store clock writer: {:?}",response),
        result=tokio::time::timeout(std::time::Duration::from_secs(5),blocked)=>result.unwrap(),
    }
    let time_version: i64 = sqlx::query_scalar(
        "UPDATE pos.stores SET day_cutoff='06:00'
        WHERE (tenant_id,id)=($1,$2) RETURNING business_time_version",
    )
    .bind(fixture(901))
    .bind(fixture(903))
    .fetch_one(profile.as_mut())
    .await
    .unwrap();
    profile.commit().await.unwrap();
    let mut competing_commit = commit.clone();
    competing_commit["command_id"] = json!(Uuid::new_v4());
    let (a, b) = tokio::join!(
        commit_response,
        send(
            app,
            owner,
            Method::POST,
            &refund_path,
            Some(&competing_commit),
            None
        )
    );
    let (response, loser, winning_command) = if a.0 == StatusCode::OK {
        (a, b, &commit)
    } else {
        (b, a, &competing_commit)
    };
    expect_status(loser, StatusCode::CONFLICT);
    let committed = expect_status(response, StatusCode::OK);
    assert_eq!(committed["data"]["status"], "COMMITTED");
    assert_eq!(
        committed["data"]["refund_receipt"]["business_time_version"],
        time_version
    );
    assert_eq!(committed["data"]["refund_receipt"]["document_no"], 1);
    assert_eq!(
        post(app, owner, &refund_path, winning_command, StatusCode::OK).await["data"],
        committed["data"]
    );
    post(app, owner, &refund_path, &competing, StatusCode::CONFLICT).await;
    assert_eq!(
        get(
            app,
            owner,
            &format!("/v1/receipts/{receipt_id}"),
            StatusCode::OK
        )
        .await["data"],
        original["data"]
    );
    let amount: (i64,i64,i64,bool)=sqlx::query_as(
        "SELECT f.amount,(SELECT sum(amount)::bigint FROM pos.refund_tenders WHERE refund_id=f.id),
               m.signed_amount, m.created_at=f.committed_at
         FROM pos.refunds f JOIN pos.cash_movements m ON (m.tenant_id,m.store_id,m.source_id)=(f.tenant_id,f.store_id,f.id)
         WHERE f.id=$1 AND m.source_type='REFUND'",
    ).bind(refund_id).fetch_one(admin).await.unwrap();
    assert_eq!(amount, (total, total, -cash, true));
    let delivered: i64=sqlx::query_scalar("SELECT count(*) FROM pos.outbox_events o
      JOIN pos.store_event_stream e ON (e.tenant_id,e.store_id,e.event_id)=(o.tenant_id,o.store_id,o.event_id)
      WHERE e.aggregate_id=$1 AND e.event_type='refund.committed' AND o.consumer='receipt_print'")
      .bind(refund_id).fetch_one(admin).await.unwrap();
    assert_eq!(delivered, 1);

    let mut incomplete = admin.begin().await.unwrap();
    sqlx::query("INSERT INTO pos.refunds (tenant_id,store_id,id,receipt_id,shift_id,amount,reason,approved_by)
        SELECT tenant_id,store_id,gen_random_uuid(),id,$2,1,'Synthetic partial SQL row',$3
        FROM pos.receipts WHERE (tenant_id,store_id)=($4,$5) AND total>1 AND id<>$1 LIMIT 1")
        .bind(receipt_id).bind(shift).bind(fixture(911)).bind(fixture(901)).bind(fixture(903))
        .execute(incomplete.as_mut()).await.unwrap();
    let partial_db = incomplete.commit().await.unwrap_err();
    assert_eq!(
        partial_db.as_database_error().unwrap().code().as_deref(),
        Some("23514")
    );

    let mut close = close;
    close["expected_version"] = json!(5);
    let closed = post(app, owner, &close_path, &close, StatusCode::OK).await;
    let reconciliation = &closed["data"]["reconciliation"];
    assert_eq!(
        reconciliation["expected_cash_lak"],
        500_000 + 100_000 - 250_000 + 10 - cash
    );
    assert_eq!(reconciliation["actual_cash_lak"], 300_000);
    assert_eq!(
        reconciliation["variance_lak"],
        300_000 - (500_000 + 100_000 - 250_000 + 10 - cash)
    );
    assert_eq!(
        post(app, owner, &close_path, &close, StatusCode::OK).await["data"],
        closed["data"]
    );
    let mut after_close = move_in.clone();
    after_close["command_id"] = json!(Uuid::new_v4());
    after_close["expected_version"] = json!(6);
    post(app, owner, &move_path, &after_close, StatusCode::CONFLICT).await;
    assert_eq!(
        get(
            app,
            owner,
            &format!("/v1/shifts?register_id={register}"),
            StatusCode::OK
        )
        .await["data"]["items"][0]["expected_cash_lak"],
        reconciliation["expected_cash_lak"]
    );
    let rejected_history =
        sqlx::query("UPDATE pos.shifts SET actual_cash=actual_cash+1 WHERE id=$1")
            .bind(shift)
            .execute(admin)
            .await
            .unwrap_err();
    assert_eq!(
        rejected_history
            .as_database_error()
            .unwrap()
            .code()
            .as_deref(),
        Some("55000")
    );
    let reopened = Uuid::new_v4();
    let second_open = json!({"command_id":Uuid::new_v4(),"shift_id":reopened,"register_id":register,"opening_cash_lak":1_000});
    post(app, owner, "/v1/shifts/open", &second_open, StatusCode::OK).await;
    let movement = json!({"command_id":Uuid::new_v4(),"kind":"IN","expected_version":1,
        "signed_amount_lak":1,"reason":"Synthetic version race"});
    let count = json!({"command_id":Uuid::new_v4(),"expected_version":1,"actual_cash_lak":1_000,"confirmed":true});
    let movement_path = format!("/v1/shifts/{reopened}/movements");
    let close_path = format!("/v1/shifts/{reopened}/close");
    let (m, c) = tokio::join!(
        send(
            app,
            owner,
            Method::POST,
            &movement_path,
            Some(&movement),
            None
        ),
        send(app, owner, Method::POST, &close_path, Some(&count), None)
    );
    assert!(
        matches!(
            (m.0, c.0),
            (StatusCode::OK, StatusCode::CONFLICT) | (StatusCode::CONFLICT, StatusCode::OK)
        ),
        "shift write/close did not serialize: {m:?} {c:?}"
    );
    if m.0 == StatusCode::OK {
        let final_count = json!({"command_id":Uuid::new_v4(),"expected_version":2,"actual_cash_lak":1_001,"confirmed":true});
        post(app, owner, &close_path, &final_count, StatusCode::OK).await;
    }
    let tenant = fixture(901);
    let branch = fixture(903);
    let member = fixture(907);
    let permission_path = format!("/v1/employees/{member}/permissions");
    let current = get(app, owner, &permission_path, StatusCode::OK).await;
    let grant = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":current["data"]["permission_epoch"],
        "overrides":[{"permission_key":"shift.open","allowed":true},
                     {"permission_key":"shift.close","allowed":true},
                     {"permission_key":"shift.cash_move","allowed":true,"amount_limit_lak":100},
                     {"permission_key":"shift.expected_cash.read","allowed":false}]});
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
    let activated = activate(admin, device, tenant, branch, member).await;
    let bound = activated.identity.device_id;
    post_binding(app, owner, bound, register, 1).await;
    let seller = Session::Native(activated.access.expose_for_delivery().to_string());
    let delegated = Uuid::new_v4();
    let open = json!({"command_id":Uuid::new_v4(),"shift_id":delegated,"register_id":register,"opening_cash_lak":10_000});
    post(app, &seller, "/v1/shifts/open", &open, StatusCode::OK).await;
    let move_path = format!("/v1/shifts/{delegated}/movements");
    let mut cash_in = json!({"command_id":Uuid::new_v4(),"kind":"IN","expected_version":1,
        "signed_amount_lak":101,"reason":"Synthetic delegated cap"});
    post(app, &seller, &move_path, &cash_in, StatusCode::FORBIDDEN).await;
    cash_in["signed_amount_lak"] = json!(100);
    post(app, &seller, &move_path, &cash_in, StatusCode::OK).await;
    let page = get(app, &seller, "/v1/shifts?limit=1", StatusCode::OK).await;
    assert!(page["data"]["items"][0].get("expected_cash_lak").is_none());
    let close = json!({"command_id":Uuid::new_v4(),"expected_version":2,"actual_cash_lak":10_099,"confirmed":true});
    let result = post(
        app,
        &seller,
        &format!("/v1/shifts/{delegated}/close"),
        &close,
        StatusCode::OK,
    )
    .await;
    assert_eq!(result["data"]["reconciliation"]["variance_lak"], -1);
    println!(
        "PASS FIN-03 API full mixed refund, receipt and tender conservation, durable uncertainty, exact replay, rollback, store clock ordering and shift reconciliation"
    );
}
