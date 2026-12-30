use std::collections::{BTreeMap, BTreeSet};

use pos_worker::{NOTIFICATION_CHANNEL, NotificationWorker, StoreScope};
use sqlx::postgres::PgListener;

use super::*;

pub(super) struct Fixture<'a> {
    pub app: &'a Router,
    pub admin: &'a PgPool,
    pub device: &'a PgDeviceAuth,
    pub owner: &'a Session,
    pub owner_no_origin: &'a Session,
    pub staff: &'a Session,
    pub other_staff: &'a Session,
    pub unassigned_kitchen: &'a Session,
}

impl Fixture<'_> {
    async fn get(&self, actor: &Session, path: &str, status: StatusCode) -> Value {
        let response = send(self.app, actor, Method::GET, path, None, None).await;
        assert_eq!(response.0, status, "GET {path}: {}", response.1);
        expect_status(response, status)
    }

    async fn command(
        &self,
        actor: &Session,
        method: Method,
        path: &str,
        data: &Value,
        status: StatusCode,
    ) -> Value {
        let response = send(self.app, actor, method.clone(), path, Some(data), None).await;
        assert_eq!(response.0, status, "{method} {path}: {}", response.1);
        expect_status(response, status)
    }

    async fn kitchen_session(&self) -> Session {
        let grant = activate(
            self.admin,
            self.device,
            fixture(901),
            fixture(903),
            fixture(909),
        )
        .await;
        Session::Native(grant.access.expose_for_delivery().to_string())
    }
}

pub(super) async fn verify(f: Fixture<'_>) {
    let kitchen_station = fixture(912);
    let kitchen_path = format!("/v1/stations/{kitchen_station}/jobs");
    let bar = fixture(951);
    let cafe = fixture(952);
    let bar_path = format!("/v1/stations/{bar}/jobs");
    let cafe_path = format!("/v1/stations/{cafe}/jobs");
    let bar_product = fixture(953);
    let cafe_product = fixture(954);
    let ticket = fixture(955);

    let denied = f
        .get(f.unassigned_kitchen, &kitchen_path, StatusCode::FORBIDDEN)
        .await;
    assert_eq!(denied["error"]["code"], "STATION_DENIED");
    for (id, name) in [(bar, "Bar"), (cafe, "Cafe")] {
        let station =
            json!({"command_id": Uuid::new_v4(), "id": id, "data": station_data(name, true)});
        f.command(
            f.owner_no_origin,
            Method::POST,
            "/v1/stations",
            &station,
            StatusCode::UNAUTHORIZED,
        )
        .await;
        f.command(
            f.staff,
            Method::POST,
            "/v1/stations",
            &station,
            StatusCode::FORBIDDEN,
        )
        .await;
        let created = f
            .command(
                f.owner,
                Method::POST,
                "/v1/stations",
                &station,
                StatusCode::CREATED,
            )
            .await;
        assert_eq!(created["data"]["version"], 1);
    }
    let assignments = format!("/v1/stations/{kitchen_station}/members");
    let member = fixture(909);
    let assign =
        json!({"command_id": Uuid::new_v4(), "expected_version": 1, "membership_ids": [member]});
    let invalid_member = json!({"command_id": Uuid::new_v4(), "expected_version": 1, "membership_ids": [fixture(928)]});
    f.command(
        f.owner,
        Method::PUT,
        &assignments,
        &invalid_member,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    let assigned = f
        .command(f.owner, Method::PUT, &assignments, &assign, StatusCode::OK)
        .await;
    assert_eq!(assigned["data"]["version"], 2);
    let replay = f
        .command(f.owner, Method::PUT, &assignments, &assign, StatusCode::OK)
        .await;
    assert_eq!(assigned["data"], replay["data"]);
    f.get(
        f.unassigned_kitchen,
        &kitchen_path,
        StatusCode::UNAUTHORIZED,
    )
    .await;
    let kitchen = f.kitchen_session().await;
    let assigned_stations = f.get(&kitchen, "/v1/stations", StatusCode::OK).await;
    let visible = assigned_stations["data"].as_array().unwrap();
    assert_eq!(visible.len(), 1);
    assert_eq!(visible[0]["id"], kitchen_station.to_string());
    assert!(visible[0].get("membership_ids").is_none());
    let owner_stations = f.get(f.owner, "/v1/stations", StatusCode::OK).await;
    assert!(owner_stations["data"].as_array().unwrap().iter().any(|s| {
        s["id"] == kitchen_station.to_string() && s["membership_ids"] == json!([member])
    }));

    // Add two ordinary catalog products to the existing synthetic restaurant.
    sqlx::query(
        "INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price)
         VALUES ($1,$2,$3,'Cooler','cooler',20000),($1,$4,$3,'Coffee','coffee',25000)",
    )
    .bind(fixture(901))
    .bind(bar_product)
    .bind(fixture(915))
    .bind(cafe_product)
    .execute(f.admin)
    .await
    .unwrap();
    for (product, station) in [(bar_product, bar), (cafe_product, cafe)] {
        f.command(
            f.owner,
            Method::PUT,
            "/v1/station-routes",
            &json!({
                "command_id": Uuid::new_v4(), "target_id": product, "expected_version": 0,
                "target": "product", "route": {"kind": "station", "station_id": station}
            }),
            StatusCode::OK,
        )
        .await;
    }
    let catalog = f.get(f.staff, "/v1/catalog/snapshot", StatusCode::OK).await;
    let route_version = &catalog["data"]["routing_version"];
    let catalog_version = &catalog["data"]["catalog_version"];
    let mut wings = item(fixture(918), 2, 42_000, route_version);
    wings["modifier_option_ids"] = json!([fixture(924)]);
    wings["note"] = json!("ບໍ່ເອົາເຜັດ");
    let create = json!({
        "command_id": Uuid::new_v4(), "ticket_id": ticket,
        "name": "Production QA", "catalog_version": catalog_version,
        "items": [wings, item(bar_product, 1, 20_000, route_version),
            item(cafe_product, 1, 25_000, route_version), item(fixture(920), 1, 10_000, route_version)]
    });
    verify_creation_rollback(&f, ticket, &create).await;
    let created = f
        .command(
            f.staff,
            Method::POST,
            "/v1/tickets",
            &create,
            StatusCode::CREATED,
        )
        .await;
    let replay = f
        .command(
            f.staff,
            Method::POST,
            "/v1/tickets",
            &create,
            StatusCode::CREATED,
        )
        .await;
    assert_eq!(created["data"], replay["data"]);
    assert_eq!(created["data"]["added_unit_count"], 5);
    assert_eq!(created["data"]["production_jobs_created"], 4);

    let append = json!({
        "command_id": Uuid::new_v4(), "expected_version": 1, "catalog_version": catalog_version,
        "items": [item(cafe_product, 1, 25_000, route_version)]
    });
    let append_path = format!("/v1/tickets/{ticket}/rounds");
    let appended = f
        .command(f.staff, Method::POST, &append_path, &append, StatusCode::OK)
        .await;
    let replay = f
        .command(f.staff, Method::POST, &append_path, &append, StatusCode::OK)
        .await;
    assert_eq!(appended["data"], replay["data"]);
    assert_eq!(appended["data"]["production_jobs_created"], 1);

    let cooking = jobs_for(
        &f.get(&kitchen, &kitchen_path, StatusCode::OK).await,
        ticket,
    );
    assert_eq!(cooking.len(), 2);
    for job in &cooking {
        assert_eq!(job["product_name"], "ປີກໄກ່");
        assert_eq!(job["quantity"], 1);
        assert_eq!(job["note"], "ບໍ່ເອົາເຜັດ");
        assert_eq!(job["modifiers"], json!(["Extra"]));
        assert_eq!(job["status"], "WAITING");
        assert_eq!(job["target_seconds"], 480);
        assert_eq!(job["round_id"], created["data"]["round_id"]);
        assert!(job.as_object().unwrap().keys().all(|key| {
            !["price", "tax", "payment", "discount"]
                .iter()
                .any(|word| key.contains(word))
        }));
    }
    let first = job_id(&cooking[0]);
    let second = job_id(&cooking[1]);
    assert_ne!(first, second);
    let bar_jobs = jobs_for(&f.get(f.owner, &bar_path, StatusCode::OK).await, ticket);
    assert_eq!(bar_jobs.len(), 1);
    let bar_job = job_id(&bar_jobs[0]);
    let cafe_jobs = jobs_for(&f.get(f.owner, &cafe_path, StatusCode::OK).await, ticket);
    assert_eq!(cafe_jobs.len(), 2);
    assert_eq!(cafe_jobs[0]["round_no"], 1);
    assert_eq!(cafe_jobs[1]["round_no"], 2);
    let cafe_page = f
        .get(f.owner, &format!("{cafe_path}?limit=1"), StatusCode::OK)
        .await;
    let after = cafe_page["data"]["next"].as_str().unwrap();
    assert_eq!(after, job_id(&cafe_jobs[0]).to_string());
    let page_two = f
        .get(
            f.owner,
            &format!("{cafe_path}?after={after}&limit=1"),
            StatusCode::OK,
        )
        .await;
    assert_eq!(
        page_two["data"]["jobs"][0]["job_id"],
        cafe_jobs[1]["job_id"]
    );
    assert!(page_two["data"]["next"].is_null());
    f.get(
        f.owner,
        &format!("{bar_path}?after={after}"),
        StatusCode::BAD_REQUEST,
    )
    .await;
    f.get(&kitchen, &bar_path, StatusCode::FORBIDDEN).await;
    f.get(
        &kitchen,
        &format!("/v1/stations/{}/jobs", fixture(913)),
        StatusCode::FORBIDDEN,
    )
    .await;
    f.get(f.other_staff, &kitchen_path, StatusCode::FORBIDDEN)
        .await;
    f.get(
        &kitchen,
        &format!("/v1/tickets/{ticket}"),
        StatusCode::FORBIDDEN,
    )
    .await;
    let archive = json!({"command_id": Uuid::new_v4(), "expected_version": 1, "data": station_data("Bar", false)});
    f.command(
        f.owner,
        Method::PATCH,
        &format!("/v1/stations/{bar}"),
        &archive,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    println!(
        "PASS OPS-03 three-station fanout, append replay, no-production exclusion, paging, scope, redaction and archive guard"
    );

    let batch_path = "/v1/jobs/batch-transition";
    let mixed = batch("start", &[(first, 1), (bar_job, 1)]);
    f.command(
        &kitchen,
        Method::POST,
        batch_path,
        &mixed,
        StatusCode::FORBIDDEN,
    )
    .await;
    let start = batch("start", &[(first, 1), (second, 1)]);
    let competing_start = batch("start", &[(second, 1), (first, 1)]);
    let (a, b) = tokio::join!(
        send(
            f.app,
            &kitchen,
            Method::POST,
            batch_path,
            Some(&start),
            None
        ),
        send(
            f.app,
            &kitchen,
            Method::POST,
            batch_path,
            Some(&competing_start),
            None
        ),
    );
    let (accepted, rejected, mut retry) = if a.0 == StatusCode::OK {
        (a, b, start)
    } else {
        (b, a, competing_start)
    };
    let initial = expect_status(accepted, StatusCode::OK);
    let conflict = expect_status(rejected, StatusCode::CONFLICT);
    assert_eq!(conflict["error"]["code"], "VERSION_CONFLICT");
    retry["jobs"].as_array_mut().unwrap().reverse();
    let replay = f
        .command(&kitchen, Method::POST, batch_path, &retry, StatusCode::OK)
        .await;
    assert_eq!(initial["data"], replay["data"]);
    let stale_ready = batch("ready", &[(first, 2), (second, 1)]);
    f.command(
        &kitchen,
        Method::POST,
        batch_path,
        &stale_ready,
        StatusCode::CONFLICT,
    )
    .await;
    let ready = batch("ready", &[(first, 2), (second, 2)]);
    let readied = f
        .command(&kitchen, Method::POST, batch_path, &ready, StatusCode::OK)
        .await;
    assert!(
        readied["data"]["jobs"]
            .as_array()
            .unwrap()
            .iter()
            .all(|job| job["status"] == "READY" && job["version"] == 3)
    );
    let mut recall = single(3);
    let recall_path = format!("/v1/jobs/{first}/recall");
    f.command(
        &kitchen,
        Method::POST,
        &recall_path,
        &recall,
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    recall["reason"] = json!(" ກວດອີກຄັ້ງ ");
    f.command(
        &kitchen,
        Method::POST,
        &recall_path,
        &recall,
        StatusCode::OK,
    )
    .await;
    f.command(
        &kitchen,
        Method::POST,
        &format!("/v1/jobs/{first}/ready"),
        &single(4),
        StatusCode::OK,
    )
    .await;
    let serve_path = format!("/v1/jobs/{first}/served");
    f.command(
        &kitchen,
        Method::POST,
        &serve_path,
        &single(5),
        StatusCode::FORBIDDEN,
    )
    .await;
    f.command(
        f.other_staff,
        Method::POST,
        &serve_path,
        &single(5),
        StatusCode::NOT_FOUND,
    )
    .await;

    let rename =
        json!({"command_id": Uuid::new_v4(), "expected_version": 2, "name": "Current label"});
    f.command(
        f.staff,
        Method::POST,
        &format!("/v1/tickets/{ticket}/rename"),
        &rename,
        StatusCode::OK,
    )
    .await;
    // A synthetic CLOSED row exercises KDS visibility without invoking a settlement.
    sqlx::query("UPDATE pos.tickets SET status = 'CLOSED', closed_at = now() WHERE id = $1")
        .bind(ticket)
        .execute(f.admin)
        .await
        .unwrap();
    let still_visible = jobs_for(
        &f.get(&kitchen, &kitchen_path, StatusCode::OK).await,
        ticket,
    );
    assert_eq!(
        still_visible.iter().map(job_id).collect::<BTreeSet<_>>(),
        BTreeSet::from([first, second])
    );
    assert!(still_visible.iter().all(
        |j| j["ticket_name"] == "Current label" && j["round_id"] == created["data"]["round_id"]
    ));
    let staff_ticket = f
        .get(f.staff, &format!("/v1/tickets/{ticket}"), StatusCode::OK)
        .await;
    let staff_units: Vec<_> = staff_ticket["data"]["rounds"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|round| round["lines"].as_array().unwrap())
        .flat_map(|line| line["units"].as_array().unwrap())
        .collect();
    let ready_unit = staff_units
        .iter()
        .find(|unit| unit["production_job_id"] == json!(first))
        .expect("the authorized ticket includes the Ready job for serving");
    assert_eq!(ready_unit["production_status"], "READY");
    assert_eq!(ready_unit["production_job_version"], 5);
    assert_eq!(
        staff_units
            .iter()
            .filter(|unit| unit["production_job_id"].is_null()
                && unit["production_job_version"].is_null())
            .count(),
        1,
    );
    let staff_job_id = ready_unit["production_job_id"].as_str().unwrap();
    let staff_job_version = ready_unit["production_job_version"].as_i64().unwrap();
    let served = f
        .command(
            f.staff,
            Method::POST,
            &format!("/v1/jobs/{staff_job_id}/served"),
            &single(staff_job_version),
            StatusCode::OK,
        )
        .await;
    assert_eq!(served["data"]["jobs"][0]["status"], "SERVED");
    println!(
        "PASS OPS-03 Staff serves using the job ID and version from the authorized ticket view"
    );
    f.command(
        f.staff,
        Method::POST,
        &serve_path,
        &single(6),
        StatusCode::UNPROCESSABLE_ENTITY,
    )
    .await;
    for (version, action) in [(1, "start"), (2, "ready"), (3, "served")] {
        f.command(
            f.owner,
            Method::POST,
            &format!("/v1/jobs/{bar_job}/{action}"),
            &single(version),
            StatusCode::OK,
        )
        .await;
    }
    let archived = f
        .command(
            f.owner,
            Method::PATCH,
            &format!("/v1/stations/{bar}"),
            &archive,
            StatusCode::OK,
        )
        .await;
    assert_eq!(archived["data"]["version"], 2);
    assert_eq!(archived["data"]["active"], false);
    let history = jobs_for(
        &f.get(
            &kitchen,
            &format!("{kitchen_path}?include_completed=true"),
            StatusCode::OK,
        )
        .await,
        ticket,
    );
    assert!(
        history
            .iter()
            .any(|job| job_id(job) == first && job["status"] == "SERVED")
    );
    let valid_clock: bool = sqlx::query_scalar(
        "SELECT queued_at <= started_at AND started_at <= ready_at AND ready_at <= served_at
         FROM pos.production_jobs WHERE id = $1",
    )
    .bind(first)
    .fetch_one(f.admin)
    .await
    .unwrap();
    assert!(valid_clock);
    let timeline: Vec<(Option<String>, String, Option<String>)> = sqlx::query_as(
        "SELECT from_status,to_status,reason FROM pos.production_events WHERE job_id = $1 ORDER BY created_at,id",
    ).bind(first).fetch_all(f.admin).await.unwrap();
    assert_eq!(
        timeline
            .iter()
            .map(|row| row.1.as_str())
            .collect::<Vec<_>>(),
        [
            "WAITING",
            "PREPARING",
            "READY",
            "PREPARING",
            "READY",
            "SERVED"
        ]
    );
    assert_eq!(timeline[3].2.as_deref(), Some("ກວດອີກຄັ້ງ"));
    let revoke = json!({"command_id": Uuid::new_v4(), "expected_version": 2, "membership_ids": []});
    f.command(f.owner, Method::PUT, &assignments, &revoke, StatusCode::OK)
        .await;
    let new_kitchen = f.kitchen_session().await;
    f.command(
        &new_kitchen,
        Method::POST,
        batch_path,
        &retry,
        StatusCode::FORBIDDEN,
    )
    .await;
    println!(
        "PASS OPS-03 concurrent transitions, atomic batch, recall audit, scoped replay, rename and closed-ticket visibility"
    );

    verify_outbox(&f, ticket).await;
}

fn station_data(name: &str, active: bool) -> Value {
    json!({"name": name, "icon_key": "kitchen", "target_seconds": 300, "kds_enabled": true, "active": active})
}

fn item(product: Uuid, quantity: u16, price: u64, routing_version: &Value) -> Value {
    json!({"product_id": product, "quantity": quantity, "expected_unit_price_lak": price,
           "expected_route_version": routing_version, "modifier_option_ids": []})
}

fn jobs_for(body: &Value, ticket: Uuid) -> Vec<Value> {
    let id = ticket.to_string();
    body["data"]["jobs"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|job| job["ticket_id"] == id)
        .cloned()
        .collect()
}

fn job_id(job: &Value) -> Uuid {
    Uuid::parse_str(job["job_id"].as_str().unwrap()).unwrap()
}

fn batch(action: &str, jobs: &[(Uuid, i64)]) -> Value {
    let jobs: Vec<_> = jobs
        .iter()
        .map(|(id, v)| json!({"job_id": id, "expected_version": v}))
        .collect();
    json!({"command_id": Uuid::new_v4(), "action": action, "jobs": jobs})
}

fn single(version: i64) -> Value {
    json!({"command_id": Uuid::new_v4(), "expected_version": version})
}

async fn verify_creation_rollback(f: &Fixture<'_>, ticket: Uuid, create: &Value) {
    let count = "SELECT (SELECT count(*) FROM pos.production_jobs), (SELECT count(*) FROM pos.production_events),
                        (SELECT count(*) FROM pos.store_event_stream), (SELECT count(*) FROM pos.outbox_events),
                        (SELECT count(*) FROM pos.audit_events)";
    let before: (i64, i64, i64, i64, i64) = sqlx::query_as(count).fetch_one(f.admin).await.unwrap();
    sqlx::raw_sql(
        "CREATE FUNCTION public.qa_reject_production_event() RETURNS trigger
         LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'synthetic stream failure'; END $$;
         CREATE TRIGGER qa_reject_production_event BEFORE INSERT ON pos.store_event_stream FOR EACH ROW
         WHEN (NEW.event_type = 'production.created') EXECUTE FUNCTION public.qa_reject_production_event()",
    ).execute(f.admin).await.unwrap();
    f.command(
        f.staff,
        Method::POST,
        "/v1/tickets",
        create,
        StatusCode::SERVICE_UNAVAILABLE,
    )
    .await;
    sqlx::raw_sql(
        "DROP TRIGGER qa_reject_production_event ON pos.store_event_stream;
         DROP FUNCTION public.qa_reject_production_event()",
    )
    .execute(f.admin)
    .await
    .unwrap();
    let after: (i64, i64, i64, i64, i64) = sqlx::query_as(count).fetch_one(f.admin).await.unwrap();
    assert_eq!(before, after);
    let exists: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM pos.tickets WHERE id = $1)")
            .bind(ticket)
            .fetch_one(f.admin)
            .await
            .unwrap();
    assert!(!exists);
    println!(
        "PASS OPS-03 stream failure rolls back ticket, jobs, production history, audit and outbox"
    );
}

async fn verify_outbox(f: &Fixture<'_>, ticket: Uuid) {
    let admin_url = env::var("OPS01_ADMIN_DSN").unwrap();
    let worker_url = env::var("OPS03_WORKER_DSN").unwrap();
    assert!(NotificationWorker::connect(&admin_url).await.is_err());
    let mut listener = PgListener::connect(&admin_url).await.unwrap();
    listener.listen(NOTIFICATION_CHANNEL).await.unwrap();
    let worker = NotificationWorker::connect(&worker_url).await.unwrap();
    let scope = StoreScope {
        tenant_id: fixture(901),
        store_id: fixture(903),
        membership_id: fixture(911),
        user_id: fixture(910),
    };
    let wrong_scope = StoreScope {
        membership_id: fixture(928),
        user_id: fixture(927),
        ..scope
    };
    assert_eq!(worker.publish(wrong_scope, 100).await.unwrap(), 0);
    let events: Vec<(Uuid, i64, String, Value, Value)> = sqlx::query_as(
        "SELECT e.event_id,e.cursor,e.event_type,e.audience,e.payload
         FROM pos.store_event_stream e JOIN pos.outbox_events o USING (tenant_id,store_id,event_id)
         WHERE (e.tenant_id,e.store_id) = ($1,$2) AND o.delivery_status = 'PENDING'
         ORDER BY e.cursor",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .fetch_all(f.admin)
    .await
    .unwrap();
    let stream_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.store_event_stream WHERE (tenant_id,store_id) = ($1,$2)",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .fetch_one(f.admin)
    .await
    .unwrap();
    assert_eq!(events.len(), stream_count as usize);
    assert!(events.windows(2).all(|pair| pair[1].1 == pair[0].1 + 1));
    let mut created = 0;
    let mut labels = 0;
    for (_, _, kind, audience, payload) in &events {
        if kind.starts_with("production.") && payload["ticket_id"] == ticket.to_string() {
            created += usize::from(kind == "production.created");
            labels += usize::from(kind == "production.ticket_label_changed");
            assert_eq!(
                audience,
                &json!({"roles": ["OWNER","STAFF","KITCHEN"], "station_id": payload["station_id"],
                         "staff_capability": "ticket.read_all", "kitchen_capability": "production.read"})
            );
            assert_eq!(
                payload.as_object().unwrap().len(),
                if kind == "production.ticket_label_changed" {
                    4
                } else {
                    5
                }
            );
        }
    }
    assert_eq!((created, labels), (5, 3));
    let (a, b) = tokio::join!(worker.publish(scope, 100), worker.publish(scope, 100));
    assert_eq!(a.unwrap() + b.unwrap(), events.len());
    assert_eq!(worker.publish(scope, 100).await.unwrap(), 0);
    let mut hints: BTreeMap<_, _> = events
        .iter()
        .map(|(id, cursor, ..)| (id.to_string(), *cursor))
        .collect();
    for _ in &events {
        let notification = tokio::time::timeout(Duration::from_secs(5), listener.recv())
            .await
            .unwrap()
            .unwrap();
        let hint: Value = serde_json::from_str(notification.payload()).unwrap();
        assert_eq!(hint.as_object().unwrap().len(), 4);
        assert_eq!(hint["tenant_id"], scope.tenant_id.to_string());
        assert_eq!(hint["store_id"], scope.store_id.to_string());
        assert_eq!(
            hints.remove(hint["event_id"].as_str().unwrap()),
            hint["cursor"].as_i64()
        );
    }
    assert!(hints.is_empty());
    let published: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.outbox_events WHERE (tenant_id,store_id) = ($1,$2)
           AND delivery_status = 'PUBLISHED' AND attempts = 1 AND published_at IS NOT NULL",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .fetch_one(f.admin)
    .await
    .unwrap();
    assert_eq!(published as usize, events.len());
    println!(
        "PASS OPS-03 committed cursors, station event audiences and {} unique scoped worker hints",
        events.len()
    );
}
