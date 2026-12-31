use base64::{Engine, engine::general_purpose::STANDARD};
use std::{
    collections::HashMap,
    env,
    sync::{Arc, Mutex},
    time::Duration,
};

use argon2::{Argon2, password_hash::PasswordHasher};
use axum::{
    Router,
    body::{Body, to_bytes},
    http::{Method, Request, StatusCode, header},
};
use pos_application::{
    authentication::OpaqueToken,
    catalog::{CatalogError, SaleItem, SaleRoute, SalesCatalog},
    owner_factors::OwnerFactors,
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
    device_auth::{Activation, DeviceGrant, PgDeviceAuth},
    owner_auth::{LoginStep, PgOwnerAuth},
    product_media::PreparedProductImage,
    product_media_storage::{
        MediaStorageError, ProductMediaBackend, ProductMediaS3Config, ProductMediaStorage,
    },
};
use serde_json::{Value, json};
use sqlx::PgPool;
use tower::ServiceExt;
use uuid::Uuid;
use webauthn_authenticator_rs::{WebauthnAuthenticator, softpasskey::SoftPasskey};
use webauthn_rs::prelude::Url;

const PEPPER: [u8; 32] = [29; 32];
const PATH: &str = "/v1/catalog/snapshot";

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
            name: "Synthetic catalog device".to_owned(),
            platform: "android".to_owned(),
        },
        "192.0.2.67".parse().unwrap(),
        Uuid::new_v4(),
    )
    .await
    .unwrap()
}

async fn get(app: &Router, access: Option<&str>) -> (StatusCode, Value) {
    let mut request = Request::get(PATH);
    if let Some(access) = access {
        request = request.header(header::AUTHORIZATION, format!("Bearer {access}"));
    }
    let response = app
        .clone()
        .oneshot(request.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    let status = response.status();
    let body = to_bytes(response.into_body(), 262_144).await.unwrap();
    (status, serde_json::from_slice(&body).unwrap())
}

async fn snapshot(app: &Router, grant: &DeviceGrant) -> SalesCatalog {
    let (status, body) = get(app, Some(&grant.access.expose_for_delivery())).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    assert!(Uuid::parse_str(body["request_id"].as_str().unwrap()).is_ok());
    serde_json::from_value(body["data"].clone()).unwrap()
}

const OWNER_ORIGIN: &str = "https://catalog.example.test";
const OWNER_EMAIL: &str = "catalog-owner@example.test";
const FIXTURE_PASSWORD: &str = "catalog-local-fixture-password";

async fn owner_session(admin: &PgPool, auth: &PgOwnerAuth) -> String {
    owner_login_for(
        admin,
        auth,
        fixture(710),
        OWNER_EMAIL,
        "192.0.2.68".parse().unwrap(),
    )
    .await
}
async fn owner_session_for(
    admin: &PgPool,
    auth: &PgOwnerAuth,
    user: Uuid,
    email: &str,
    tenant: Uuid,
    store: Uuid,
    peer: std::net::IpAddr,
) -> String {
    let access = owner_login_for(admin, auth, user, email, peer).await;
    auth.select_store(&access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    access
}

async fn owner_login_for(
    admin: &PgPool,
    auth: &PgOwnerAuth,
    user: Uuid,
    email: &str,
    peer: std::net::IpAddr,
) -> String {
    let verifier = Argon2::default()
        .hash_password(FIXTURE_PASSWORD.as_bytes())
        .unwrap()
        .to_string();
    sqlx::query("UPDATE pos.owner_credentials SET password_verifier = $2 WHERE user_id = $1")
        .bind(user)
        .bind(verifier)
        .execute(admin)
        .await
        .unwrap();
    let origin = Url::parse(OWNER_ORIGIN).unwrap();
    let mut key = SoftPasskey::new(true);
    let LoginStep::Setup { login, code, .. } = auth
        .login(email, FIXTURE_PASSWORD.to_owned(), peer)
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
        .login(email, FIXTURE_PASSWORD.to_owned(), peer)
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
    grant.access.expose_for_delivery().to_string()
}

enum Session<'a> {
    Owner { access: &'a str, origin: bool },
    Native(&'a str),
}

async fn catalog_request(
    app: &Router,
    session: &Session<'_>,
    method: Method,
    path: &str,
    input: Option<&Value>,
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

// Local route tests use a deliberately labelled in-memory storage double.
// Hosted S3 rehearsal can supply the actual adapter through isolated QA env.
type QaAssetPair = ([u8; 32], Vec<u8>);
#[derive(Default)]
struct QaMedia {
    objects: Mutex<HashMap<String, QaAssetPair>>,
}
impl ProductMediaBackend for QaMedia {
    fn store<'a>(
        &'a self,
        key: pos_application::catalog::media::ProductMediaKey,
        _original: &'a [u8],
        prepared: &'a PreparedProductImage,
    ) -> std::pin::Pin<
        Box<dyn std::future::Future<Output = Result<(), MediaStorageError>> + Send + 'a>,
    > {
        Box::pin(async move {
            let mut objects = self.objects.lock().unwrap();
            if let Some((digest, existing)) = objects.get(&key.thumbnail()) {
                if digest != &prepared.original_sha256 || existing != &prepared.thumbnail_jpeg {
                    return Err(MediaStorageError::Conflict);
                }
            } else {
                objects.insert(
                    key.thumbnail(),
                    (prepared.original_sha256, prepared.thumbnail_jpeg.clone()),
                );
            }
            Ok(())
        })
    }
    fn thumbnail<'a>(
        &'a self,
        key: pos_application::catalog::media::ProductMediaKey,
    ) -> std::pin::Pin<
        Box<dyn std::future::Future<Output = Result<String, MediaStorageError>> + Send + 'a>,
    > {
        Box::pin(async move {
            if !self.objects.lock().unwrap().contains_key(&key.thumbnail()) {
                return Err(MediaStorageError::Unavailable);
            }
            Ok(format!("https://media.example.test/{}", key.thumbnail()))
        })
    }
}
// Test-only storage double simulates a configuration change while object IO
// was in progress; production has no entitlement mutation API.
struct QaEntitlementFlip {
    admin: PgPool,
    tenant: Uuid,
    inner: QaMedia,
}
impl ProductMediaBackend for QaEntitlementFlip {
    fn store<'a>(
        &'a self,
        key: pos_application::catalog::media::ProductMediaKey,
        original: &'a [u8],
        prepared: &'a PreparedProductImage,
    ) -> pos_infrastructure::product_media_storage::MediaFuture<'a, ()> {
        Box::pin(async move {
            self.inner.store(key, original, prepared).await?;
            sqlx::query("UPDATE pos.tenant_modules SET enabled=false WHERE tenant_id=$1 AND module_key='CATALOG'")
                .bind(self.tenant).execute(&self.admin).await.map_err(|_|MediaStorageError::Unavailable)?;
            Ok(())
        })
    }
    fn thumbnail<'a>(
        &'a self,
        key: pos_application::catalog::media::ProductMediaKey,
    ) -> pos_infrastructure::product_media_storage::MediaFuture<'a, String> {
        self.inner.thumbnail(key)
    }
}
fn qa_media_backend() -> (Arc<dyn ProductMediaBackend>, bool) {
    if let Ok(endpoint) = env::var("POS_QA_MEDIA_ENDPOINT") {
        let parsed = Url::parse(&endpoint).unwrap();
        assert_eq!(parsed.host_str(), Some("127.0.0.1"));
        assert_eq!(parsed.scheme(), "http");
        let storage = ProductMediaStorage::connect(ProductMediaS3Config {
            endpoint,
            bucket: env::var("POS_QA_MEDIA_BUCKET").unwrap(),
            region: "us-east-1".into(),
            access_key: env::var("POS_QA_MEDIA_ACCESS_KEY").unwrap(),
            secret_key: env::var("POS_QA_MEDIA_SECRET_KEY").unwrap(),
            allow_loopback_http: true,
        })
        .expect("disposable QA storage");
        (Arc::new(storage), true)
    } else {
        (Arc::new(QaMedia::default()), false)
    }
}

async fn image_upload(
    app: &Router,
    session: &Session<'_>,
    path: &str,
    bytes: Vec<u8>,
) -> (StatusCode, Value) {
    let mut request = Request::post(path).header(header::CONTENT_TYPE, "image/png");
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
    let response = app
        .clone()
        .oneshot(request.body(Body::from(bytes)).unwrap())
        .await
        .unwrap();
    assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
    let status = response.status();
    let body = to_bytes(response.into_body(), 262_144).await.unwrap();
    (status, serde_json::from_slice(&body).unwrap())
}

fn create(id: Uuid, data: Value) -> Value {
    json!({"command_id": Uuid::new_v4(), "id": id, "data": data})
}

fn edit(version: i64, data: Value) -> Value {
    json!({"command_id": Uuid::new_v4(), "expected_version": version, "data": data})
}

#[track_caller]
fn expect_status(response: (StatusCode, Value), expected: StatusCode) -> Value {
    assert_eq!(response.0, expected, "{}", response.1);
    response.1
}

async fn product_page(app: &Router, owner: &Session<'_>, parameters: &str) -> Value {
    let path = format!("/v1/products{parameters}");
    expect_status(
        catalog_request(app, owner, Method::GET, &path, None).await,
        StatusCode::OK,
    )["data"]
        .clone()
}

fn search_product(value: &str) -> String {
    use std::fmt::Write;
    value
        .bytes()
        .fold(String::from("?query="), |mut query, byte| {
            write!(query, "%{byte:02X}").unwrap();
            query
        })
}

fn product_ids(page: &Value) -> Vec<Value> {
    page["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["id"].clone())
        .collect()
}

/// Compare old and optimized full projections on exactly the same ordinary
/// verified synthetic Owner scope and database read snapshot. This helper
/// exists only in the integration fixture; no legacy route is exposed.
async fn equivalent_snapshot_projection(owner_auth: &PgOwnerAuth, owner: &Session<'_>) -> Value {
    let Session::Owner { access, .. } = owner else {
        panic!("Expected verified Owner fixture");
    };
    let identity = owner_auth.identify(access).await.unwrap();
    let scope = identity.scope.expect("Fixture selected a store");
    let runtime = PgPool::connect(&env::var("CORE04_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let mut tx = runtime.begin().await.unwrap();
    sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        .execute(tx.as_mut())
        .await
        .unwrap();
    sqlx::query(
        "SELECT set_config('app.tenant_id',$1::uuid::text,true),
        set_config('app.store_id',$2::uuid::text,true),
        set_config('app.membership_id',$3::uuid::text,true),
        set_config('app.user_id',$4::uuid::text,true)",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(scope.membership_id)
    .bind(identity.user_id)
    .execute(tx.as_mut())
    .await
    .unwrap();
    let previous: Value = sqlx::query_scalar(include_str!(
        "../../infrastructure/src/authorization/catalog/sales_catalog.sql"
    ))
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(scope.membership_id)
    .bind(scope.permission_epoch)
    .bind(Option::<Uuid>::None)
    .bind(Option::<Uuid>::None)
    .fetch_one(tx.as_mut())
    .await
    .unwrap();
    let current: Value = sqlx::query_scalar(include_str!(
        "../../infrastructure/src/authorization/catalog/sales_snapshot.sql"
    ))
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(scope.membership_id)
    .bind(scope.permission_epoch)
    .bind(Option::<Uuid>::None)
    .fetch_one(tx.as_mut())
    .await
    .unwrap();
    assert!(
        previous == current,
        "Previous and optimized full catalog projections differ"
    );
    tx.rollback().await.unwrap();
    runtime.close().await;
    current
}

/// Optional local full snapshot measurement. Uses the ordinary application
/// route and parses its actual response; the larger body limit is restricted
/// to this test helper, not the production handler.
async fn benchmark_catalog_snapshot(
    app: &Router,
    owner: &Session<'_>,
    owner_auth: &PgOwnerAuth,
    tenant: Uuid,
    store: Uuid,
    category: Uuid,
    total: i32,
) {
    use std::time::Instant;
    async fn one(app: &Router, owner: &Session<'_>) -> (usize, SalesCatalog) {
        let mut request = Request::get(PATH);
        match owner {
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
        let response = app
            .clone()
            .oneshot(request.body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
        let body = to_bytes(response.into_body(), 16 * 1024 * 1024)
            .await
            .unwrap();
        let length = body.len();
        let envelope: Value = serde_json::from_slice(&body).unwrap();
        let catalog: SalesCatalog = serde_json::from_value(envelope["data"].clone()).unwrap();
        (length, catalog)
    }
    let validate = |catalog: &SalesCatalog| {
        assert_eq!(catalog.tenant_id, tenant);
        assert_eq!(catalog.store_id, store);
        assert_eq!(
            catalog
                .products
                .iter()
                .filter(|p| p.category_id == category)
                .count(),
            total as usize
        );
    };
    let expected = equivalent_snapshot_projection(owner_auth, owner).await;
    let (_, actual) = one(app, owner).await;
    validate(&actual);
    assert!(
        serde_json::to_value(&actual).unwrap() == expected,
        "Ordinary full snapshot response differs from verified projection"
    );
    println!("PASS snapshot projection equality at {total} synthetic products");
    for _ in 0..3 {
        let (_, catalog) = one(app, owner).await;
        validate(&catalog);
    }
    let mut times = Vec::with_capacity(20);
    let mut max_bytes = 0;
    for _ in 0..20 {
        let start = Instant::now();
        let (bytes, catalog) = one(app, owner).await;
        times.push(start.elapsed().as_secs_f64() * 1000.0);
        max_bytes = max_bytes.max(bytes);
        validate(&catalog);
    }
    times.sort_by(f64::total_cmp);
    let rank = |p: usize| times[(times.len() * p).div_ceil(100) - 1];
    println!(
        "BENCH sales_snapshot rows={total} samples=20 p50_ms={:.2} p95_ms={:.2} max_raw_json_bytes={max_bytes}",
        rank(50),
        rank(95)
    );
    if env::var("POS_QA_SNAPSHOT_BURST").as_deref() == Ok("1") {
        // Fixed, bounded local concurrent initial-refresh requests. All use
        // the same synthetic authorized fixture, not separate physical devices.
        let timed = || async {
            let start = Instant::now();
            let (bytes, catalog) = one(app, owner).await;
            (start.elapsed().as_secs_f64() * 1000.0, bytes, catalog)
        };
        let mut burst_times = Vec::with_capacity(30);
        let mut wave_times = Vec::with_capacity(3);
        for wave in 0..4 {
            let start = Instant::now();
            let (a, b, c, d, e, f, g, h, i, j) = tokio::join!(
                timed(),
                timed(),
                timed(),
                timed(),
                timed(),
                timed(),
                timed(),
                timed(),
                timed(),
                timed()
            );
            let elapsed = start.elapsed().as_secs_f64() * 1000.0;
            for (duration, bytes, catalog) in [a, b, c, d, e, f, g, h, i, j] {
                validate(&catalog);
                assert_eq!(bytes, max_bytes);
                assert!(
                    serde_json::to_value(&catalog).unwrap() == expected,
                    "Concurrent full snapshot differs from verified projection"
                );
                if wave != 0 {
                    burst_times.push(duration);
                }
            }
            if wave != 0 {
                wave_times.push(elapsed);
            }
        }
        burst_times.sort_by(f64::total_cmp);
        wave_times.sort_by(f64::total_cmp);
        let burst_rank = |p: usize| burst_times[(burst_times.len() * p).div_ceil(100) - 1];
        println!(
            "BENCH sales_snapshot_burst rows={total} concurrent=10 waves=3 samples=30 p50_ms={:.2} p95_ms={:.2} wave_max_ms={:.2}",
            burst_rank(50),
            burst_rank(95),
            wave_times[2]
        );
    }
}

/// Opt-in local routine performance measurement; uses only synthetic rows.
/// Called at the end of the fixture so existing event/audit counters are
/// unaffected. Time covers in-process Axum, real PG and response decoding,
/// not phone/network/rendering latency.
async fn benchmark_owner_product_filters(
    app: &Router,
    admin: &PgPool,
    owner: &Session<'_>,
    owner_auth: &PgOwnerAuth,
    tenant: Uuid,
    store: Uuid,
) {
    use std::time::Instant;

    let category = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.categories (tenant_id,id,name,sort_order)
        VALUES ($1,$2,'QA Benchmark category',999)",
    )
    .bind(tenant)
    .bind(category)
    .execute(admin)
    .await
    .unwrap();
    for (first, total) in [(1_i32, 157_i32), (158, 5000)] {
        // Fixture loading is not part of measured search latency. Keep
        // normal catalog triggers enabled but bound each synthetic seed
        // transaction so thousands of repeated version updates do not
        // accumulate in one very long transaction.
        for offset in (first..=total).step_by(100) {
            sqlx::query(
                "INSERT INTO pos.products
                (tenant_id,id,category_id,name,normalized_sku,barcode,base_price)
                SELECT $1,gen_random_uuid(),$2,'ອາຫານ QA Benchmark '||n,
                    'qa-bench-'||lpad(n::text,5,'0'),
                    'QA-BENCH-'||lpad(n::text,5,'0'),1000
                FROM generate_series($3::int,$4::int) n",
            )
            .bind(tenant)
            .bind(category)
            .bind(offset)
            .bind((offset + 99).min(total))
            .execute(admin)
            .await
            .unwrap();
        }
        let rows: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM pos.products
            WHERE tenant_id=$1 AND category_id=$2",
        )
        .bind(tenant)
        .bind(category)
        .fetch_one(admin)
        .await
        .unwrap();
        assert_eq!(rows, i64::from(total));
        let broad = format!(
            "?query=QA-BENCH&category_id={category}&archived=false&available=true&limit=25"
        );
        let selective = format!(
            "?query=QA-BENCH-00042&category_id={category}&archived=false&available=true&limit=25"
        );
        let first_page = product_page(app, owner, &broad).await;
        let first_ids = product_ids(&first_page);
        assert_eq!(first_ids.len(), 25);
        let next_id = first_page["next"]
            .as_str()
            .expect("more benchmark products");
        let next = product_page(app, owner, &format!("{broad}&after={next_id}")).await;
        let next_ids = product_ids(&next);
        assert_eq!(next_ids.len(), 25);
        assert!(first_ids.iter().all(|id| !next_ids.contains(id)));
        let selected = product_page(app, owner, &selective).await;
        let found = selected["items"].as_array().unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0]["sku"], "qa-bench-00042");
        assert!(selected["next"].is_null());
        let name_sorted = format!("{broad}&sort=name");
        let price_sorted = format!("{broad}&sort=price&order=desc");
        for params in [&name_sorted, &price_sorted] {
            let first = product_page(app, owner, params).await;
            let first_ids = product_ids(&first);
            assert_eq!(first_ids.len(), 25);
            let next = first["next"].as_str().expect("more sorted products");
            let second = product_page(app, owner, &format!("{params}&after={next}")).await;
            let second_ids = product_ids(&second);
            assert_eq!(second_ids.len(), 25);
            assert!(first_ids.iter().all(|id| !second_ids.contains(id)));
        }
        for (label, params, expected_count) in [
            ("broad", &broad, 25),
            ("selective", &selective, 1),
            ("name_sorted", &name_sorted, 25),
            ("price_sorted", &price_sorted, 25),
        ] {
            for _ in 0..5 {
                let warm = product_page(app, owner, params).await;
                assert_eq!(warm["items"].as_array().unwrap().len(), expected_count);
            }
            let mut times = Vec::with_capacity(30);
            for _ in 0..30 {
                let start = Instant::now();
                let result = product_page(app, owner, params).await;
                times.push(start.elapsed().as_secs_f64() * 1000.0);
                assert_eq!(result["items"].as_array().unwrap().len(), expected_count);
            }
            times.sort_by(f64::total_cmp);
            // Nearest-rank quantiles for the 30 sequential timed samples.
            let rank = |p: usize| times[(times.len() * p).div_ceil(100) - 1];
            println!(
                "BENCH product_filters rows={total} route={label} samples=30 p50_ms={:.2} p95_ms={:.2}",
                rank(50),
                rank(95)
            );
        }
        if env::var("POS_QA_SNAPSHOT_BENCHMARK").as_deref() == Ok("1") {
            benchmark_catalog_snapshot(app, owner, owner_auth, tenant, store, category, total)
                .await;
        }
    }
}

async fn assert_owner_product_filters(
    app: &Router,
    admin: &PgPool,
    owner: &Session<'_>,
    owner_auth: &PgOwnerAuth,
    owner_access: &str,
    category: Uuid,
) {
    let thai = fixture(760);
    let archived = fixture(761);
    for (id, name, sku, barcode, archived) in [
        (
            thai,
            "ชา 100%_QA",
            "MGT-FILTER-TEA",
            Some("QA-004217"),
            false,
        ),
        (
            archived,
            "Archived demo tea",
            "MGT-FILTER-ARCHIVED",
            None,
            true,
        ),
    ] {
        // Create only fixture rows so this read test does not add catalog
        // command audit/outbox events to the surrounding management test.
        sqlx::query("INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,barcode,base_price,archived_at)
            VALUES ($1,$2,$3,$4,lower($5),$6,1000,CASE WHEN $7 THEN clock_timestamp() END)")
            .bind(fixture(701)).bind(id).bind(category).bind(name).bind(sku).bind(barcode).bind(archived)
            .execute(admin).await.unwrap();
    }
    for (search, expected) in [
        ("ປີກ", fixture(718)),
        ("ชา", thai),
        ("  sYnThEtIc dRiNk  ", fixture(739)),
        ("QA-DR", fixture(739)),
        ("00421", thai),
        ("%_", thai),
    ] {
        assert_eq!(
            product_ids(&product_page(app, owner, &search_product(search)).await),
            vec![json!(expected)],
            "literal search {search:?}"
        );
    }
    for search in ["No matching fixture", "qa-004217"] {
        assert!(product_ids(&product_page(app, owner, &search_product(search)).await).is_empty());
    }

    let default = product_page(app, owner, "").await;
    assert_eq!(default, product_page(app, owner, "?limit=25").await);
    assert_eq!(default, product_page(app, owner, "?query=%20%20").await);
    assert!(product_ids(&default).contains(&json!(archived)));
    assert!(product_ids(&default).contains(&json!(fixture(719))));
    assert!(!product_ids(&default).contains(&json!(fixture(722))));
    assert_eq!(
        product_ids(
            &product_page(
                app,
                owner,
                &format!("?query=mgt-filter&category_id={category}&archived=true&available=true")
            )
            .await
        ),
        vec![json!(archived)]
    );
    assert_eq!(
        product_ids(
            &product_page(
                app,
                owner,
                &format!("?query=mgt-filter&category_id={category}&archived=false&available=true")
            )
            .await
        ),
        vec![json!(thai)]
    );
    assert!(
        product_ids(
            &product_page(
                app,
                owner,
                &format!("?query=mgt-filter&category_id={}", fixture(731))
            )
            .await
        )
        .is_empty()
    );
    assert_eq!(
        product_ids(
            &product_page(
                app,
                owner,
                &format!("?category_id={}&archived=false", fixture(716))
            )
            .await
        ),
        vec![json!(fixture(721))]
    );

    let filter = "?query=mgt-filter&limit=1";
    let first = product_page(app, owner, filter).await;
    assert_eq!(product_ids(&first), vec![json!(thai)]);
    assert_eq!(first["next"], json!(thai));
    let second = product_page(app, owner, &format!("{filter}&after={thai}")).await;
    assert_eq!(product_ids(&second), vec![json!(archived)]);
    assert!(second["next"].is_null());

    // Explicit sortable pages retain the same UUID cursor and filters. The
    // two synthetic products share the same base price; one selected branch
    // has a price override to verify effective, not shared, price ordering.
    sqlx::query(
        "INSERT INTO pos.store_products(tenant_id,store_id,product_id,price_override,availability)
        VALUES ($1,$2,$3,2000,true)",
    )
    .bind(fixture(701))
    .bind(fixture(703))
    .bind(thai)
    .execute(admin)
    .await
    .unwrap();
    assert_eq!(
        product_page(app, owner, "").await,
        product_page(app, owner, "?sort=id&order=asc").await
    );
    for (sort, asc) in [
        ("id", [thai, archived]),
        ("name", [archived, thai]),
        ("sku", [archived, thai]),
        ("price", [archived, thai]),
    ] {
        for (order, expected) in [("asc", asc), ("desc", [asc[1], asc[0]])] {
            let args = format!("?query=mgt-filter&sort={sort}&order={order}&limit=1");
            let first = product_page(app, owner, &args).await;
            assert_eq!(product_ids(&first), vec![json!(expected[0])]);
            assert_eq!(first["next"], json!(expected[0]));
            let second = product_page(app, owner, &format!("{args}&after={}", expected[0])).await;
            assert_eq!(product_ids(&second), vec![json!(expected[1])]);
            assert!(second["next"].is_null());
        }
    }
    // Equal lowercased names still have deterministic UUID tie-breaking.
    let name_tie = fixture(762);
    sqlx::query("INSERT INTO pos.products(tenant_id,id,category_id,name,normalized_sku,base_price,archived_at)
        VALUES ($1,$2,$3,'ARCHIVED DEMO TEA','mgt-sort-name-tie',1000,clock_timestamp())")
        .bind(fixture(701)).bind(name_tie).bind(category)
        .execute(admin).await.unwrap();
    for (order, expected) in [
        ("asc", [archived, name_tie]),
        ("desc", [name_tie, archived]),
    ] {
        let args = format!("?query=Archived%20demo%20tea&sort=name&order={order}&limit=1");
        let first = product_page(app, owner, &args).await;
        assert_eq!(product_ids(&first), vec![json!(expected[0])]);
        assert_eq!(first["next"], json!(expected[0]));
        let second = product_page(app, owner, &format!("{args}&after={}", expected[0])).await;
        assert_eq!(product_ids(&second), vec![json!(expected[1])]);
        assert!(second["next"].is_null());
    }

    // An unavailable cursor should return an empty sorted page.
    assert!(
        product_ids(
            &product_page(
                app,
                owner,
                &format!("?query=mgt-filter&sort=name&after={}", Uuid::new_v4())
            )
            .await
        )
        .is_empty()
    );

    let branch_filter = "?query=Juice&archived=false&available=false";
    assert_eq!(
        product_ids(&product_page(app, owner, branch_filter).await),
        vec![json!(fixture(719))]
    );
    owner_auth
        .select_store(owner_access, fixture(701), fixture(704), Uuid::new_v4())
        .await
        .unwrap();
    assert!(product_ids(&product_page(app, owner, branch_filter).await).is_empty());
    // No override at the second branch: equal effective price ties are
    // ordered by UUID in the same direction, including across pages.
    for (order, expected) in [("asc", [thai, archived]), ("desc", [archived, thai])] {
        let args = format!("?query=mgt-filter&sort=price&order={order}&limit=1");
        let first = product_page(app, owner, &args).await;
        assert_eq!(product_ids(&first), vec![json!(expected[0])]);
        let next = product_page(app, owner, &format!("{args}&after={}", expected[0])).await;
        assert_eq!(product_ids(&next), vec![json!(expected[1])]);
        assert!(next["next"].is_null());
    }
    let other = product_page(app, owner, "?query=Juice&archived=false&available=true").await;
    assert_eq!(product_ids(&other), vec![json!(fixture(719))]);
    assert_eq!(
        other["items"][0]["branch"],
        json!({"version":0,"available":true,"price_override_lak":null})
    );
    owner_auth
        .select_store(owner_access, fixture(701), fixture(703), Uuid::new_v4())
        .await
        .unwrap();

    let unicode_at_limit = search_product(&"ກ".repeat(100));
    assert!(product_ids(&product_page(app, owner, &unicode_at_limit).await).is_empty());
    for invalid in [
        search_product(&"ກ".repeat(101)),
        search_product(
            "tea
",
        ),
        "?archived=some".to_owned(),
        "?available=1".to_owned(),
        "?sort=unsupported".to_owned(),
        "?order=unsupported".to_owned(),
        format!("?category_id={}", Uuid::nil()),
        "?limit=0".to_owned(),
    ] {
        expect_status(
            catalog_request(
                app,
                owner,
                Method::GET,
                &format!("/v1/products{invalid}"),
                None,
            )
            .await,
            StatusCode::BAD_REQUEST,
        );
    }
    println!(
        "PASS MGT-01 Owner product list literal search, independent archive/category/branch filters, bounds and stable filtered/sorted UUID pagination"
    );
}

async fn wait_for_catalog_lock(admin: &PgPool, query_prefix: &str) {
    tokio::time::timeout(Duration::from_secs(4), async {
        loop {
            let waiting: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE datname = current_database()
                 AND wait_event_type = 'Lock' AND starts_with(query, $1))",
            )
            .bind(query_prefix)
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
    .expect("catalog command should wait for the expected database lock");
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL from core04_catalog_postgres.py"]
async fn owner_catalog_commands_conflict_replay_scope_and_availability_controls() {
    let admin = PgPool::connect(&env::var("CORE04_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE04_DEVICE_DSN").unwrap(), PEPPER)
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE04_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let owner_auth = PgOwnerAuth::connect(
        &env::var("CORE04_OWNER_DSN").unwrap(),
        OwnerFactors::new(OWNER_ORIGIN).unwrap(),
    )
    .await
    .unwrap();
    let (tenant, store, other_store, member) =
        (fixture(701), fixture(703), fixture(704), fixture(707));
    let staff = activate(&admin, &device, tenant, store, member).await;
    let sibling = activate(&admin, &device, tenant, other_store, member).await;
    let owner_access = owner_session(&admin, &owner_auth).await;
    let owner = Session::Owner {
        access: &owner_access,
        origin: true,
    };
    let no_origin = Session::Owner {
        access: &owner_access,
        origin: false,
    };
    let staff_access = staff.access.expose_for_delivery();
    let staff_session = Session::Native(&staff_access);
    let (media_backend, real_s3) = qa_media_backend();
    let app = pos_api::catalog::routes_with_media(
        auth.clone(),
        Some(device.clone()),
        Some(owner_auth.clone()),
        Some(media_backend),
    )
    .merge(pos_api::owner_auth::management_read_routes(
        auth.clone(),
        Some(owner_auth.clone()),
    ))
    .merge(pos_api::registers::routes(
        auth.clone(),
        Some(device.clone()),
        Some(owner_auth.clone()),
    ))
    .merge(pos_api::tickets::routes(
        auth.clone(),
        Some(device.clone()),
        Some(owner_auth.clone()),
    ))
    .merge(pos_api::owner_auth::sessions(
        Some(device.clone()),
        Some(owner_auth.clone()),
    ));

    assert!(
        owner_auth
            .identify(&owner_access)
            .await
            .unwrap()
            .scope
            .is_none()
    );
    expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/modules", None).await,
        StatusCode::FORBIDDEN,
    );
    let businesses = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/tenants", None).await,
        StatusCode::OK,
    );
    assert_eq!(businesses["data"]["items"].as_array().unwrap().len(), 1);
    assert_eq!(businesses["data"]["items"][0]["id"], json!(tenant));
    assert!(businesses["data"]["next_after"].is_null());
    let stores_path = format!("/v1/stores?tenant_id={tenant}");
    let branches = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{stores_path}&limit=1"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    let first = branches["data"]["items"][0]["id"].as_str().unwrap();
    assert_eq!(branches["data"]["next_after"], json!(first));
    let second = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{stores_path}&limit=1&after={first}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_ne!(second["data"]["items"][0]["id"], json!(first));
    assert!(second["data"]["next_after"].is_null());
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("/v1/stores?tenant_id={}", fixture(601)),
            None,
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, "/v1/tenants", None).await,
        StatusCode::UNAUTHORIZED,
    );
    expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/tenants?limit=101", None).await,
        StatusCode::BAD_REQUEST,
    );
    let setup = json!({"command_id":Uuid::new_v4(),"business_name":"QA new business",
        "branch_name":"QA first branch","owner_name":"QA owner","register_name":"QA register",
        "default_locale":"lo","timezone":"Asia/Vientiane","day_cutoff":"04:00"});
    let mut bad = setup.clone();
    bad["timezone"] = json!("Invalid/Timezone");
    expect_status(
        catalog_request(&app, &owner, Method::POST, "/v1/tenants", Some(&bad)).await,
        StatusCode::BAD_REQUEST,
    );
    expect_status(
        catalog_request(&app, &no_origin, Method::POST, "/v1/tenants", Some(&setup)).await,
        StatusCode::UNAUTHORIZED,
    );
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::POST,
            "/v1/tenants",
            Some(&setup),
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let (first, second) = tokio::join!(
        catalog_request(&app, &owner, Method::POST, "/v1/tenants", Some(&setup)),
        catalog_request(&app, &owner, Method::POST, "/v1/tenants", Some(&setup))
    );
    let created_business = expect_status(first, StatusCode::CREATED)["data"].clone();
    assert_eq!(
        expect_status(second, StatusCode::CREATED)["data"],
        created_business
    );
    let mut changed = setup.clone();
    changed["business_name"] = json!("Other name");
    expect_status(
        catalog_request(&app, &owner, Method::POST, "/v1/tenants", Some(&changed)).await,
        StatusCode::CONFLICT,
    );
    let new_tenant = Uuid::parse_str(created_business["tenant_id"].as_str().unwrap()).unwrap();
    let new_store = Uuid::parse_str(created_business["store_id"].as_str().unwrap()).unwrap();
    assert_ne!(new_tenant, tenant);
    let row: (i64,i64,i64,i64)=sqlx::query_as("SELECT
       (SELECT count(*) FROM pos.memberships WHERE tenant_id=$1 AND role='OWNER'),
       (SELECT count(*) FROM pos.stores WHERE tenant_id=$1),
       (SELECT count(*) FROM pos.registers WHERE tenant_id=$1),
       (SELECT count(*) FROM pos.audit_events WHERE tenant_id=$1 AND action='OWNER_BUSINESS_PROVISIONED')")
       .bind(new_tenant).fetch_one(&admin).await.unwrap();
    assert_eq!(row, (1, 1, 1, 1));
    let new_businesses = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/tenants", None).await,
        StatusCode::OK,
    );
    assert_eq!(new_businesses["data"]["items"].as_array().unwrap().len(), 2);
    owner_auth
        .select_store(&owner_access, new_tenant, new_store, Uuid::new_v4())
        .await
        .unwrap();
    // Module metadata is selected-tenant Owner-only, not inferred permission.
    let modules_path = "/v1/modules";
    let catalog_policy_path = "/v1/modules/catalog-policy";
    let policy_hint = |state: &str, allowed: bool| {
        json!({"state":state,"new_configuration_allowed":allowed,
        "availability_requires_catalog_entitlement":false,"media_requires_recent_mfa":true,
        "exact_replay_requires_current_authority":true})
    };
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, catalog_policy_path, None).await,
            StatusCode::OK
        )["data"],
        policy_hint("READY", true)
    );
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, catalog_policy_path, None).await,
        StatusCode::UNAUTHORIZED,
    );

    let baseline = expect_status(
        catalog_request(&app, &owner, Method::GET, modules_path, None).await,
        StatusCode::OK,
    );
    let expected_modules = pos_application::entitlements::V1Module::ALL
        .map(|m| json!({"module_key":m.key(),"enabled":true,"limits":{}}));
    assert_eq!(
        baseline["data"],
        json!({"items":expected_modules,"next_after":null})
    );
    // Exact initial provisioning replay must not make or alter any module rows.
    let seeded: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.tenant_modules WHERE tenant_id=$1 AND enabled AND limits='{}'",
    )
    .bind(new_tenant)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(seeded, 9);
    sqlx::query("INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits) VALUES ($1,'qa-a',true,'{}'),($1,'qa-b',false,'{}'),($2,'qa-other',true,'{}')")
       .bind(new_tenant).bind(tenant).execute(&admin).await.unwrap();
    let first = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            "/v1/modules?limit=1&after=SYNC",
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        first["data"],
        json!({"items":[{"module_key":"qa-a","enabled":true,"limits":{}}],"next_after":"qa-a"})
    );
    let second = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            "/v1/modules?limit=1&after=qa-a",
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        second["data"],
        json!({"items":[{"module_key":"qa-b","enabled":false,"limits":{}}],"next_after":null})
    );
    for path in [
        "/v1/modules?tenant_id=ignored",
        "/v1/modules?limit=0",
        "/v1/modules?after=",
    ] {
        expect_status(
            catalog_request(&app, &owner, Method::GET, path, None).await,
            StatusCode::BAD_REQUEST,
        );
    }
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, modules_path, None).await,
        StatusCode::UNAUTHORIZED,
    );
    let unsupported = app
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(modules_path)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(unsupported.status(), StatusCode::METHOD_NOT_ALLOWED);
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let other = expect_status(
        catalog_request(&app, &owner, Method::GET, modules_path, None).await,
        StatusCode::OK,
    );
    assert_eq!(
        other["data"],
        json!({"items":[{"module_key":"CATALOG","enabled":true,"limits":{}},{"module_key":"qa-other","enabled":true,"limits":{}}],"next_after":null})
    );
    owner_auth
        .select_store(&owner_access, new_tenant, new_store, Uuid::new_v4())
        .await
        .unwrap();
    // Selected-store audit metadata only, recent-first stable cursor.
    let audit_path = "/v1/audit-events";
    let earlier = Uuid::new_v4();
    let latest = Uuid::new_v4();
    let foreign = Uuid::new_v4();
    let tenant_only = Uuid::new_v4();
    sqlx::query("INSERT INTO pos.audit_events(tenant_id,id,store_id,action,target_type,request_id,after_redacted,reason,created_at)
      VALUES ($1,$2,$3,'qa.audit.earlier','QA',gen_random_uuid(),'{}','qa-private-detail',clock_timestamp()+interval '1 hour'),
             ($1,$4,$3,'qa.audit.latest','QA',gen_random_uuid(),'{\"fixture\":\"qa-private-detail\"}','qa-private-detail',clock_timestamp()+interval '2 hours'),
             ($5,$6,$7,'qa.audit.foreign','QA',gen_random_uuid(),'{}',NULL,clock_timestamp()+interval '3 hours'),
             ($1,$8,NULL,'qa.audit.tenant_only','QA',gen_random_uuid(),'{}',NULL,clock_timestamp()+interval '4 hours')")
        .bind(new_tenant).bind(earlier).bind(new_store).bind(latest).bind(tenant).bind(foreign).bind(store).bind(tenant_only)
        .execute(&admin).await.unwrap();
    let first_audit = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/audit-events?limit=1", None).await,
        StatusCode::OK,
    );
    let item = &first_audit["data"]["items"][0];
    assert_eq!(item["id"], json!(latest));
    assert_eq!(item["action"], "qa.audit.latest");
    assert_eq!(first_audit["data"]["next_after"], json!(latest));
    assert!(item.get("after_redacted").is_none() && item.get("reason").is_none());
    assert!(!first_audit.to_string().contains("qa-private-detail"));
    let second_audit = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("/v1/audit-events?limit=1&after={latest}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(second_audit["data"]["items"][0]["id"], json!(earlier));
    for invalid in [
        format!("/v1/audit-events?after={foreign}"),
        format!("/v1/audit-events?after={tenant_only}"),
        "/v1/audit-events?limit=0".to_owned(),
        "/v1/audit-events?tenant_id=ignored".to_owned(),
    ] {
        expect_status(
            catalog_request(&app, &owner, Method::GET, &invalid, None).await,
            StatusCode::BAD_REQUEST,
        );
    }
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, audit_path, None).await,
        StatusCode::UNAUTHORIZED,
    );
    let unknown_detail = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{audit_path}/{latest}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(unknown_detail["data"]["metadata"]["id"], json!(latest));
    assert_eq!(unknown_detail["data"]["change"], Value::Null);
    assert!(!unknown_detail.to_string().contains("qa-private-detail"));
    for inaccessible in [foreign, tenant_only] {
        expect_status(
            catalog_request(
                &app,
                &owner,
                Method::GET,
                &format!("{audit_path}/{inaccessible}"),
                None,
            )
            .await,
            StatusCode::BAD_REQUEST,
        );
    }
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::GET,
            &format!("{audit_path}/{latest}"),
            None,
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let register_list = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/registers", None).await,
        StatusCode::OK,
    );
    assert_eq!(register_list["data"]["items"].as_array().unwrap().len(), 1);
    assert_eq!(
        register_list["data"]["items"][0]["id"],
        created_business["register_id"]
    );
    assert_eq!(
        register_list["data"]["items"][0]["receipt_series_id"],
        created_business["receipt_series_id"]
    );
    let branch_setup = json!({"command_id":Uuid::new_v4(),"tenant_id":new_tenant,
        "branch_name":"QA additional branch","register_name":"QA additional register","timezone":"Asia/Vientiane","day_cutoff":"04:00"});
    let mut cross_tenant = branch_setup.clone();
    cross_tenant["tenant_id"] = json!(tenant);
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&cross_tenant),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let (first_branch, replayed_branch) = tokio::join!(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&branch_setup)
        ),
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&branch_setup)
        )
    );
    let created_branch = expect_status(first_branch, StatusCode::CREATED)["data"].clone();
    assert_eq!(
        expect_status(replayed_branch, StatusCode::CREATED)["data"],
        created_branch
    );
    assert_eq!(
        created_branch["membership_id"],
        created_business["membership_id"]
    );
    assert_ne!(created_branch["store_id"], created_business["store_id"]);
    let branches = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("/v1/stores?tenant_id={new_tenant}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(branches["data"]["items"].as_array().unwrap().len(), 2);
    let branch_id = Uuid::parse_str(created_branch["store_id"].as_str().unwrap()).unwrap();
    owner_auth
        .select_store(&owner_access, new_tenant, branch_id, Uuid::new_v4())
        .await
        .unwrap();
    let branch_register = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/registers", None).await,
        StatusCode::OK,
    );
    assert_eq!(
        branch_register["data"]["items"][0]["id"],
        created_branch["register_id"]
    );
    let profile_path = format!("/v1/stores/{branch_id}");
    let profile = expect_status(
        catalog_request(&app, &owner, Method::GET, &profile_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(profile["version"], 1);
    assert_eq!(profile["business_time_version"], 1);
    let foreign_profile = format!("/v1/stores/{store}");
    expect_status(
        catalog_request(&app, &owner, Method::GET, &foreign_profile, None).await,
        StatusCode::FORBIDDEN,
    );
    let branch_register_id =
        Uuid::parse_str(created_branch["register_id"].as_str().unwrap()).unwrap();
    let owner_member_id =
        Uuid::parse_str(created_business["membership_id"].as_str().unwrap()).unwrap();
    let shift_id = Uuid::new_v4();
    let mut shift_tx = admin.begin().await.unwrap();
    sqlx::query("INSERT INTO pos.shifts(tenant_id,store_id,id,register_id,opened_by,opening_cash) VALUES($1,$2,$3,$4,$5,0)")
        .bind(new_tenant).bind(branch_id).bind(shift_id).bind(branch_register_id).bind(owner_member_id)
        .execute(shift_tx.as_mut()).await.unwrap();
    let time_change = json!({"command_id":Uuid::new_v4(),"expected_version":1,"name":"QA renamed branch",
        "timezone":"Asia/Vientiane","day_cutoff":"05:00"});
    let (blocked, ()) = tokio::join!(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &profile_path,
            Some(&time_change)
        ),
        async {
            wait_for_catalog_lock(&admin, "SELECT pos_private.edit_owner_store_profile").await;
            shift_tx.commit().await.unwrap();
        }
    );
    expect_status(blocked, StatusCode::UNPROCESSABLE_ENTITY);
    let rename = json!({"command_id":Uuid::new_v4(),"expected_version":1,"name":"QA renamed branch",
        "timezone":"Asia/Vientiane","day_cutoff":"04:00"});
    let renamed = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &profile_path, Some(&rename)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(renamed["version"], 2);
    assert_eq!(renamed["business_time_version"], 1);
    let mut exact = rename.clone();
    exact["day_cutoff"] = json!("04:00:00");
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PATCH, &profile_path, Some(&exact)).await,
            StatusCode::OK
        )["data"],
        renamed
    );
    let mut stale_change = time_change.clone();
    stale_change["command_id"] = json!(Uuid::new_v4());
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &profile_path,
            Some(&stale_change),
        )
        .await,
        StatusCode::CONFLICT,
    );
    let mut current_time = time_change.clone();
    current_time["expected_version"] = json!(2);
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &profile_path,
            Some(&current_time),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    sqlx::query("UPDATE pos.shifts SET closed_at=clock_timestamp(),expected_at_close=0,actual_cash=0 WHERE (tenant_id,store_id,id)=($1,$2,$3)")
        .bind(new_tenant).bind(branch_id).bind(shift_id).execute(&admin).await.unwrap();
    let review_ticket = Uuid::new_v4();
    let review_checkout = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.tickets(tenant_id,store_id,id,name,normalized_name,status,opened_by)
        VALUES($1,$2,$3,'QA profile checkout','qa profile checkout','CHECKOUT',$4)",
    )
    .bind(new_tenant)
    .bind(branch_id)
    .bind(review_ticket)
    .bind(owner_member_id)
    .execute(&admin)
    .await
    .unwrap();
    sqlx::query("INSERT INTO pos.checkout_sessions(tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot,funds_review)
        VALUES($1,$2,$3,$4,1,1000,'REVIEW',$5,clock_timestamp()+interval '10 minutes','{}',true)")
        .bind(new_tenant).bind(branch_id).bind(review_checkout).bind(review_ticket).bind(owner_member_id).execute(&admin).await.unwrap();
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &profile_path,
            Some(&current_time),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    sqlx::query(
        "UPDATE pos.checkout_sessions SET status='CANCELLED',funds_review=false WHERE id=$1",
    )
    .bind(review_checkout)
    .execute(&admin)
    .await
    .unwrap();
    let updated = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &profile_path,
            Some(&current_time),
        )
        .await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(updated["version"], 3);
    assert_eq!(updated["business_time_version"], 2);
    assert_eq!(updated["day_cutoff"], "05:00:00");
    let mut different = current_time.clone();
    different["name"] = json!("Conflicting store name");
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &profile_path, Some(&different)).await,
        StatusCode::CONFLICT,
    );
    assert!(
        sqlx::query(
            "UPDATE pos.stores SET profile_version=profile_version+1 WHERE (tenant_id,id)=($1,$2)"
        )
        .bind(new_tenant)
        .bind(branch_id)
        .execute(&admin)
        .await
        .is_err()
    );
    let profile_audits:i64=sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE (tenant_id,store_id)=($1,$2) AND action='STORE_PROFILE_UPDATED' AND before_redacted IS NOT NULL AND after_redacted IS NOT NULL")
        .bind(new_tenant).bind(branch_id).fetch_one(&admin).await.unwrap();
    assert_eq!(profile_audits, 2);
    println!(
        "PASS selected Owner store profile revisions, concurrent open shift guard, business-time version and exact replay"
    );

    let settings_path = "/v1/settings";
    let defaults = expect_status(
        catalog_request(&app, &owner, Method::GET, settings_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(defaults["store_id"], json!(branch_id));
    assert_eq!(defaults["version"], 1);
    assert_eq!(defaults["theme"], "SYSTEM");
    assert_eq!(defaults["operating_days"], json!([1, 2, 3, 4, 5, 6, 7]));
    sqlx::query(r#"UPDATE pos.store_settings SET settings=settings||'{"retained_fixture":true}'::jsonb WHERE (tenant_id,store_id)=($1,$2)"#)
      .bind(new_tenant).bind(branch_id).execute(&admin).await.unwrap();
    let setting_edit = json!({"command_id":Uuid::new_v4(),"expected_version":2,"theme":"DARK","operating_days":[7,5,6]});
    let mut invalid = setting_edit.clone();
    invalid["operating_days"] = json!([5, 5, 6]);
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, settings_path, Some(&invalid)).await,
        StatusCode::BAD_REQUEST,
    );
    invalid = setting_edit.clone();
    invalid["tax_profile"] = json!("unapproved");
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, settings_path, Some(&invalid)).await,
        StatusCode::BAD_REQUEST,
    );
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, settings_path, None).await,
        StatusCode::UNAUTHORIZED,
    );
    let settings_saved = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&setting_edit),
        )
        .await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(settings_saved["version"], 3);
    assert_eq!(settings_saved["theme"], "DARK");
    assert_eq!(settings_saved["operating_days"], json!([5, 6, 7]));
    assert!(settings_saved.get("retained_fixture").is_none());
    let retained:bool=sqlx::query_scalar("SELECT (settings->>'retained_fixture')::bool FROM pos.store_settings WHERE (tenant_id,store_id)=($1,$2)")
        .bind(new_tenant).bind(branch_id).fetch_one(&admin).await.unwrap();
    assert!(retained);
    let mut settings_replay = setting_edit.clone();
    settings_replay["operating_days"] = json!([5, 7, 6]);
    assert_eq!(
        expect_status(
            catalog_request(
                &app,
                &owner,
                Method::PATCH,
                settings_path,
                Some(&settings_replay)
            )
            .await,
            StatusCode::OK
        )["data"],
        settings_saved
    );
    settings_replay["theme"] = json!("LIGHT");
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&settings_replay),
        )
        .await,
        StatusCode::CONFLICT,
    );
    settings_replay["command_id"] = json!(Uuid::new_v4());
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&settings_replay),
        )
        .await,
        StatusCode::CONFLICT,
    );
    let first_change = json!({"command_id":Uuid::new_v4(),"expected_version":3,"theme":"LIGHT","operating_days":[5,6,7]});
    let second_change = json!({"command_id":Uuid::new_v4(),"expected_version":3,"theme":"SYSTEM","operating_days":[5,6,7]});
    let (one, two) = tokio::join!(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&first_change)
        ),
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&second_change)
        )
    );
    let (won, lost) = if one.0 == StatusCode::OK {
        (one, two)
    } else {
        (two, one)
    };
    let winner = expect_status(won, StatusCode::OK)["data"].clone();
    assert_eq!(winner["version"], 4);
    expect_status(lost, StatusCode::CONFLICT);
    assert!(
        sqlx::query(
            "UPDATE pos.store_settings SET version=version+1 WHERE (tenant_id,store_id)=($1,$2)"
        )
        .bind(new_tenant)
        .bind(branch_id)
        .execute(&admin)
        .await
        .is_err()
    );
    sqlx::query("UPDATE pos.store_settings SET settings=jsonb_set(settings,'{theme}',to_jsonb('INVALID'::text)) WHERE (tenant_id,store_id)=($1,$2)")
        .bind(new_tenant).bind(branch_id).execute(&admin).await.unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::GET, settings_path, None).await,
        StatusCode::SERVICE_UNAVAILABLE,
    );
    sqlx::query("UPDATE pos.store_settings SET settings=jsonb_set(settings,'{theme}',to_jsonb($1::text)) WHERE (tenant_id,store_id)=($2,$3)")
        .bind(winner["theme"].as_str().unwrap()).bind(new_tenant).bind(branch_id).execute(&admin).await.unwrap();
    let repaired = expect_status(
        catalog_request(&app, &owner, Method::GET, settings_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(repaired["theme"], winner["theme"]);
    let audit_count:i64=sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE (tenant_id,store_id)=($1,$2) AND action='STORE_SETTINGS_UPDATED'")
        .bind(new_tenant).bind(branch_id).fetch_one(&admin).await.unwrap();
    assert_eq!(audit_count, 2);
    println!(
        "PASS typed store settings defaults, canonical weekday order, retained keys, scope and versioned replay"
    );

    let media_category = Uuid::new_v4();
    let media_product = Uuid::new_v4();
    let saved_category_command = create(
        media_category,
        json!({"name":"QA media category","sort_order":1,"archived":false}),
    );
    let saved_category = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/categories",
            Some(&saved_category_command),
        )
        .await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    let media_data = json!({"name":"QA media product","sku":"QA-MEDIA","category_id":media_category,
      "barcode":null,"image_key":null,"base_price_lak":1000,"tax_profile_id":null,"modifier_group_ids":[],"archived":false});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/products",
            Some(&create(media_product, media_data)),
        )
        .await,
        StatusCode::CREATED,
    );
    let media_command = Uuid::new_v4();
    let download_path = format!("/v1/products/{media_product}/image");
    let upload_path = format!("{download_path}?command_id={media_command}&expected_version=1");
    let png=STANDARD.decode("iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR4nGO4FKABRwzEcQAjMhSh+j4dDgAAAABJRU5ErkJggg==").unwrap();
    let different_png=STANDARD.decode("iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR4nGMQ6bkERwzEcQBNshchpsA1IgAAAABJRU5ErkJggg==").unwrap();
    expect_status(
        image_upload(&app, &staff_session, &upload_path, png.clone()).await,
        StatusCode::UNAUTHORIZED,
    );
    let image_saved = expect_status(
        image_upload(&app, &owner, &upload_path, png.clone()).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(image_saved["version"], 2);
    assert_eq!(
        expect_status(
            image_upload(&app, &owner, &upload_path, png.clone()).await,
            StatusCode::OK
        )["data"],
        image_saved
    );
    expect_status(
        image_upload(&app, &owner, &upload_path, different_png.clone()).await,
        StatusCode::CONFLICT,
    );
    // A known replay targeting a different expected version is rejected
    // before image preparation, even when the supplied body is invalid.
    let wrong_version = format!("{download_path}?command_id={media_command}&expected_version=2");
    expect_status(
        image_upload(&app, &owner, &wrong_version, b"invalid image".to_vec()).await,
        StatusCode::CONFLICT,
    );
    // Baseline CATALOG entitlement gates prospective image writes, not
    // historical receipt recovery or the existing authorized thumbnail.
    let new_upload = format!(
        "{download_path}?command_id={}&expected_version=2",
        Uuid::new_v4()
    );
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=false WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(new_tenant)
    .execute(&admin)
    .await
    .unwrap();
    expect_status(
        image_upload(&app, &owner, &new_upload, png.clone()).await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, catalog_policy_path, None).await,
            StatusCode::OK
        )["data"],
        policy_hint("DISABLED", false)
    );
    // Current role and scope still apply; a new config command denied by
    // entitlement must leave no command receipt and be retryable unchanged.
    let prospective_id = Uuid::new_v4();
    let prospective = create(
        prospective_id,
        json!({"name":"QA prospective category","sort_order":2,"archived":false}),
    );
    let prospective_command = prospective["command_id"]
        .as_str()
        .unwrap()
        .parse::<Uuid>()
        .unwrap();
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/categories",
            Some(&prospective),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(
        expect_status(
            catalog_request(
                &app,
                &owner,
                Method::POST,
                "/v1/categories",
                Some(&saved_category_command)
            )
            .await,
            StatusCode::CREATED
        )["data"],
        saved_category
    );
    assert!(!sqlx::query_scalar::<_,bool>("SELECT EXISTS (SELECT 1 FROM pos.processed_commands WHERE tenant_id=$1 AND command_id=$2)")
        .bind(new_tenant).bind(prospective_command).fetch_one(&admin).await.unwrap());
    assert!(
        !sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS (SELECT 1 FROM pos.categories WHERE tenant_id=$1 AND id=$2)"
        )
        .bind(new_tenant)
        .bind(prospective_id)
        .fetch_one(&admin)
        .await
        .unwrap()
    );
    assert_eq!(
        expect_status(
            image_upload(&app, &owner, &upload_path, png.clone()).await,
            StatusCode::OK
        )["data"],
        image_saved
    );
    expect_status(
        catalog_request(&app, &owner, Method::GET, &download_path, None).await,
        StatusCode::OK,
    );
    // Committed result recovery does not invoke or require the media provider.
    let no_provider =
        pos_api::catalog::routes(auth.clone(), Some(device.clone()), Some(owner_auth.clone()));
    assert_eq!(
        expect_status(
            image_upload(&no_provider, &owner, &upload_path, png.clone()).await,
            StatusCode::OK
        )["data"],
        image_saved
    );

    sqlx::query("UPDATE pos.tenant_modules SET enabled=true,limits='{\"unreviewed\":true}' WHERE tenant_id=$1 AND module_key='CATALOG'")
        .bind(new_tenant).execute(&admin).await.unwrap();
    expect_status(
        image_upload(&app, &owner, &new_upload, png.clone()).await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/categories",
            Some(&prospective),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, catalog_policy_path, None).await,
            StatusCode::OK
        )["data"],
        policy_hint("UNREVIEWED_LIMITS", false)
    );
    sqlx::query("DELETE FROM pos.tenant_modules WHERE tenant_id=$1 AND module_key='CATALOG'")
        .bind(new_tenant)
        .execute(&admin)
        .await
        .unwrap();
    expect_status(
        image_upload(&app, &owner, &new_upload, png.clone()).await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/categories",
            Some(&prospective),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, catalog_policy_path, None).await,
            StatusCode::OK
        )["data"],
        policy_hint("MISSING", false)
    );
    sqlx::query("INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits) VALUES($1,'CATALOG',true,'{}')")
        .bind(new_tenant).execute(&admin).await.unwrap();
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/categories",
            Some(&prospective),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, catalog_policy_path, None).await,
            StatusCode::OK
        )["data"],
        policy_hint("READY", true)
    );
    let prospective_audit:Uuid=sqlx::query_scalar("SELECT id FROM pos.audit_events WHERE tenant_id=$1 AND store_id=$2 AND target_id=$3 AND action='catalog.category_saved'")
        .bind(new_tenant).bind(branch_id).bind(prospective_id).fetch_one(&admin).await.unwrap();
    let version_detail = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{audit_path}/{prospective_audit}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        version_detail["data"]["change"],
        json!({"kind":"catalog_version","before_version":null,"after_version":1})
    );
    assert_eq!(
        version_detail["data"]["metadata"]["target_id"],
        json!(prospective_id)
    );
    let flipping = pos_api::catalog::routes_with_media(
        auth.clone(),
        Some(device.clone()),
        Some(owner_auth.clone()),
        Some(Arc::new(QaEntitlementFlip {
            admin: admin.clone(),
            tenant: new_tenant,
            inner: QaMedia::default(),
        })),
    );
    expect_status(
        image_upload(&flipping, &owner, &new_upload, png.clone()).await,
        StatusCode::FORBIDDEN,
    );
    // The object's write has occurred but the current DB attach must not.
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=true WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(new_tenant)
    .execute(&admin)
    .await
    .unwrap();

    let stored: Option<String> =
        sqlx::query_scalar("SELECT image_key FROM pos.products WHERE (tenant_id,id)=($1,$2)")
            .bind(new_tenant)
            .bind(media_product)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(stored.as_deref(), image_saved["image_key"].as_str());
    let media_audit:i64=sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE tenant_id=$1 AND target_id=$2 AND action='catalog.product_image_saved'")
        .bind(new_tenant).bind(media_product).fetch_one(&admin).await.unwrap();
    assert_eq!(media_audit, 1);
    let product_events:i64=sqlx::query_scalar("SELECT count(*) FROM pos.store_event_stream WHERE tenant_id=$1 AND event_type='catalog.updated' AND payload->>'resource_id'=$2 AND payload->>'change'='catalog.product_saved'")
        .bind(new_tenant).bind(media_product.to_string()).fetch_one(&admin).await.unwrap();
    assert_eq!(product_events, 4);
    let bad_path = format!(
        "{download_path}?command_id={}&expected_version=2",
        Uuid::new_v4()
    );
    expect_status(
        image_upload(&app, &owner, &bad_path, b"not an image".to_vec()).await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );

    let resolved = expect_status(
        catalog_request(&app, &owner, Method::GET, &download_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(resolved["image_key"], image_saved["image_key"]);
    assert_eq!(resolved["expires_in"], 60);
    if real_s3 {
        let response = reqwest::get(resolved["url"].as_str().unwrap()).await;
        assert!(response.is_ok(), "QA signed route download transport");
        let response = response.unwrap();
        assert!(response.status().is_success());
        let bytes = response.bytes().await.unwrap();
        assert!(bytes.starts_with(&[0xff, 0xd8]));
    } else {
        assert!(
            resolved["url"]
                .as_str()
                .unwrap()
                .starts_with("https://media.example.test/")
        );
    }
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::GET, &download_path, None).await,
        StatusCode::NOT_FOUND,
    );
    expect_status(
        image_upload(&app, &owner, &bad_path, vec![1, 2, 3]).await,
        StatusCode::NOT_FOUND,
    );

    owner_auth
        .select_store(&owner_access, new_tenant, branch_id, Uuid::new_v4())
        .await
        .unwrap();
    // Replace the actual synthetic image through the ordinary versioned
    // API. The prior immutable receipt remains recoverable without changing
    // the current reference, even after a later version has committed.
    let replacement_path = format!(
        "{download_path}?command_id={}&expected_version=2",
        Uuid::new_v4()
    );
    let replaced = expect_status(
        image_upload(&app, &owner, &replacement_path, different_png).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(replaced["version"], 3);
    assert_ne!(replaced["image_key"], image_saved["image_key"]);
    assert_eq!(
        expect_status(
            image_upload(&no_provider, &owner, &upload_path, png).await,
            StatusCode::OK,
        )["data"],
        image_saved
    );
    let current = expect_status(
        catalog_request(&app, &owner, Method::GET, &download_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(current["image_key"], replaced["image_key"]);
    if real_s3 {
        let response = reqwest::get(current["url"].as_str().unwrap())
            .await
            .unwrap();
        assert!(response.status().is_success());
        let bytes = response.bytes().await.unwrap();
        assert!(bytes.starts_with(&[0xff, 0xd8]));
    }
    let replaced_media_audits:i64=sqlx::query_scalar("SELECT count(*) FROM pos.audit_events WHERE tenant_id=$1 AND target_id=$2 AND action='catalog.product_image_saved'")
        .bind(new_tenant).bind(media_product).fetch_one(&admin).await.unwrap();
    assert_eq!(replaced_media_audits, media_audit + 1);
    let replacement_fanout:i64=sqlx::query_scalar("SELECT count(*) FROM pos.store_event_stream WHERE tenant_id=$1 AND event_type='catalog.updated' AND payload->>'resource_id'=$2 AND payload->>'change'='catalog.product_saved'")
        .bind(new_tenant).bind(media_product.to_string()).fetch_one(&admin).await.unwrap();
    assert_eq!(replacement_fanout, product_events + 2);
    println!(
        "PASS product upload/attachment/replacement/immutable old replay and scoped thumbnail route; real S3 backend={real_s3}"
    );

    let branch_records:(i64,i64,i64)=sqlx::query_as("SELECT
        (SELECT count(*) FROM pos.store_memberships WHERE (tenant_id,store_id)=($1,$2)),
        (SELECT count(*) FROM pos.registers WHERE (tenant_id,store_id)=($1,$2)),
        (SELECT count(*) FROM pos.audit_events WHERE (tenant_id,store_id)=($1,$2) AND action='OWNER_BRANCH_PROVISIONED')")
        .bind(new_tenant).bind(branch_id).fetch_one(&admin).await.unwrap();
    assert_eq!(branch_records, (1, 1, 1));
    let branch_recovered = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&branch_setup),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(branch_recovered["data"], created_branch);
    let mut branch_conflict = branch_setup.clone();
    branch_conflict["branch_name"] = json!("Different branch name");
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&branch_conflict),
        )
        .await,
        StatusCode::CONFLICT,
    );
    println!(
        "PASS Owner additional branch, preserved membership and logical register exact replay"
    );

    // Synthetic transaction failure after the initial tenant/store/member inserts.
    sqlx::query("CREATE FUNCTION pos_private.qa_business_register_reject() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.name='QA rollback register' THEN RAISE EXCEPTION 'QA forced rollback'; END IF; RETURN NEW; END $$")
        .execute(&admin).await.unwrap();
    sqlx::query("CREATE TRIGGER qa_business_register_reject BEFORE INSERT ON pos.registers FOR EACH ROW EXECUTE FUNCTION pos_private.qa_business_register_reject()")
        .execute(&admin).await.unwrap();
    let retry_branch = json!({"command_id":Uuid::new_v4(),"tenant_id":new_tenant,
      "branch_name":"QA rolled back branch","register_name":"QA rollback register",
      "timezone":"Asia/Vientiane","day_cutoff":"00:00"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&retry_branch),
        )
        .await,
        StatusCode::SERVICE_UNAVAILABLE,
    );
    let failed_branch: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.stores WHERE tenant_id=$1 AND name='QA rolled back branch'",
    )
    .bind(new_tenant)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(failed_branch, 0);
    let retry_setup = json!({"command_id":Uuid::new_v4(),"business_name":"QA rolled back business",
      "branch_name":"QA rollback branch","owner_name":"QA Owner","register_name":"QA rollback register",
      "default_locale":"lo","timezone":"Asia/Vientiane","day_cutoff":"00:00"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/tenants",
            Some(&retry_setup),
        )
        .await,
        StatusCode::SERVICE_UNAVAILABLE,
    );
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM pos.tenants WHERE name='QA rolled back business'")
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(count, 0);
    sqlx::query("DROP TRIGGER qa_business_register_reject ON pos.registers")
        .execute(&admin)
        .await
        .unwrap();
    sqlx::query("DROP FUNCTION pos_private.qa_business_register_reject()")
        .execute(&admin)
        .await
        .unwrap();
    sqlx::query("UPDATE pos_private.owner_web_families SET created_at=clock_timestamp()-interval '6 minutes' WHERE user_id=$1")
        .bind(fixture(710)).execute(&admin).await.unwrap();
    let stale = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/tenants",
            Some(&retry_setup),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(stale["error"]["code"], "REAUTHENTICATION_REQUIRED");
    let stale_branch = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&retry_branch),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(stale_branch["error"]["code"], "REAUTHENTICATION_REQUIRED");

    let stale_count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM pos.tenants WHERE name='QA rolled back business'")
            .fetch_one(&admin)
            .await
            .unwrap();
    assert_eq!(stale_count, 0);
    sqlx::query(
        "UPDATE pos_private.owner_web_families SET created_at=clock_timestamp() WHERE user_id=$1",
    )
    .bind(fixture(710))
    .execute(&admin)
    .await
    .unwrap();
    let branch_after_retry = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/stores",
            Some(&retry_branch),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(branch_after_retry["data"]["tenant_id"], json!(new_tenant));
    let recovered = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/tenants",
            Some(&retry_setup),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_ne!(
        recovered["data"]["tenant_id"],
        created_business["tenant_id"]
    );
    println!(
        "PASS Owner initial business, branch, membership and register atomic provisioning and exact replay"
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let legacy = expect_status(
        catalog_request(&app, &owner, Method::GET, settings_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(legacy["store_id"], json!(store));
    assert_eq!(legacy["version"], 0);
    let init_settings = json!({"command_id":Uuid::new_v4(),"expected_version":0,"theme":"SYSTEM","operating_days":[1,2,3,4,5,6,7]});
    let initialized = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            settings_path,
            Some(&init_settings),
        )
        .await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(initialized["version"], 1);
    assert_eq!(initialized["store_id"], json!(store));
    println!(
        "PASS verified Owner business and branch discovery before scope selection, pagination and current scope"
    );

    let category = fixture(735);
    let group = fixture(736);
    let option = fixture(737);
    let tax = fixture(738);
    let product = fixture(739);
    let category_data = json!({"name":"Synthetic drinks","sort_order":2,"archived":false});
    let category_command = create(category, category_data.clone());
    let categories = "/v1/categories";
    let products = format!("/v1/products/{product}");
    let price_path = format!("{products}/store-price");
    let availability_path = format!("{products}/availability");
    assert_eq!(
        catalog_request(
            &app,
            &no_origin,
            Method::POST,
            categories,
            Some(&category_command)
        )
        .await
        .0,
        StatusCode::UNAUTHORIZED
    );
    assert_eq!(
        catalog_request(&app, &staff_session, Method::GET, categories, None)
            .await
            .0,
        StatusCode::FORBIDDEN
    );
    let initial = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            categories,
            Some(&category_command),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(initial["data"], json!({"id":category,"version":1}));
    let replay = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            categories,
            Some(&category_command),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(initial["data"], replay["data"]);
    let mut changed = category_command.clone();
    changed["data"]["name"] = json!("Different payload");
    let conflict = expect_status(
        catalog_request(&app, &owner, Method::POST, categories, Some(&changed)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(conflict["error"]["code"], "IDEMPOTENCY_CONFLICT");
    let audit: (i64, String) = sqlx::query_as(
        "SELECT count(*), min(request_id::text) FROM pos.audit_events
         WHERE (tenant_id,target_id,action) = ($1,$2,'catalog.category_saved')",
    )
    .bind(tenant)
    .bind(category)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(
        audit,
        (1, initial["request_id"].as_str().unwrap().to_owned())
    );

    let modifier_data = json!({
        "name":"Ice", "min_select":1, "max_select":1,
        "options":[{"id":option,"name":"Extra ice","price_delta_lak":1500,"active":true}]
    });
    let tax_data = json!({
        "name":"Synthetic tax V2", "rate_bps":700, "inclusive":false, "rounding_policy":"group_half_up"
    });
    // Catalog and the reviewed FIN-01 representation must agree before
    // creating any configuration or committed future sales snapshot.
    for (rate, policy) in [
        (-1, "half_up"),
        (10001, "half_up"),
        (700, "unapproved_custom_policy"),
    ] {
        let invalid = create(
            Uuid::new_v4(),
            json!({"name":"Rejected synthetic tax","rate_bps":rate,
            "inclusive":false,"rounding_policy":policy}),
        );
        expect_status(
            catalog_request(
                &app,
                &owner,
                Method::POST,
                "/v1/tax-profiles",
                Some(&invalid),
            )
            .await,
            StatusCode::UNPROCESSABLE_ENTITY,
        );
    }
    let product_data = json!({
        "name":"Synthetic drink","sku":"  QA-DRINK  ","category_id":category,
        "barcode":null,"image_key":null,"base_price_lak":19000,"tax_profile_id":tax,
        "modifier_group_ids":[group],"archived":false
    });
    for (path, id, data) in [
        ("/v1/modifier-groups", group, &modifier_data),
        ("/v1/tax-profiles", tax, &tax_data),
        ("/v1/products", product, &product_data),
    ] {
        let saved = expect_status(
            catalog_request(
                &app,
                &owner,
                Method::POST,
                path,
                Some(&create(id, data.clone())),
            )
            .await,
            StatusCode::CREATED,
        );
        assert_eq!(saved["data"], json!({"id":id,"version":1}));
    }
    let media_product = Uuid::new_v4();
    let asset = Uuid::new_v4();
    let media_key = format!("tenants/{tenant}/products/{product}/assets/{asset}/thumbnail.jpg");
    let mut arbitrary = product_data.clone();
    arbitrary["sku"] = json!("QA-UNMANAGED-MEDIA");
    arbitrary["image_key"] = json!("external-image-reference");
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/products",
            Some(&create(media_product, arbitrary)),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    let mut unattached = product_data.clone();
    unattached["image_key"] = json!(media_key);
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &products,
            Some(&edit(1, unattached)),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    assert!(
        sqlx::query("UPDATE pos.products SET image_key=$3 WHERE (tenant_id,id)=($1,$2)")
            .bind(tenant)
            .bind(product)
            .bind("external-image-reference")
            .execute(&admin)
            .await
            .is_err()
    );
    let image_ref: Option<String> =
        sqlx::query_scalar("SELECT image_key FROM pos.products WHERE (tenant_id,id)=($1,$2)")
            .bind(tenant)
            .bind(product)
            .fetch_one(&admin)
            .await
            .unwrap();
    assert!(image_ref.is_none());
    println!("PASS generic product forms cannot introduce unmanaged media references");

    let page_path = format!("{categories}?limit=1");
    let page = expect_status(
        catalog_request(&app, &owner, Method::GET, &page_path, None).await,
        StatusCode::OK,
    );
    let next = page["data"]["next"].as_str().unwrap();
    let page_two = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{page_path}&after={next}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(page["data"]["items"].as_array().unwrap().len(), 1);
    assert_ne!(
        page["data"]["items"][0]["id"],
        page_two["data"]["items"][0]["id"]
    );

    let duplicate = create(fixture(740), product_data.clone());
    assert_eq!(
        catalog_request(&app, &owner, Method::POST, "/v1/products", Some(&duplicate))
            .await
            .0,
        StatusCode::UNPROCESSABLE_ENTITY
    );
    let foreign_lookup = format!("/v1/products/{}", fixture(722));
    assert_eq!(
        catalog_request(&app, &owner, Method::GET, &foreign_lookup, None)
            .await
            .0,
        StatusCode::NOT_FOUND
    );
    let saved_product = expect_status(
        catalog_request(&app, &owner, Method::GET, &products, None).await,
        StatusCode::OK,
    );
    assert_eq!(saved_product["data"]["sku"], "qa-drink");
    assert_eq!(saved_product["data"]["modifier_group_ids"], json!([group]));
    assert_eq!(
        saved_product["data"]["branch"],
        json!({"version":0,"available":true,"price_override_lak":null})
    );

    assert_owner_product_filters(&app, &admin, &owner, &owner_auth, &owner_access, category).await;
    // Normal fixture contains archived products, options, taxes, branch
    // prices and production routes; old/full new JSON must be identical.
    equivalent_snapshot_projection(&owner_auth, &owner).await;
    println!("PASS normal fixture full snapshot projection equality");

    let route = |version, route| {
        json!({
            "target":"product","target_id":product,"command_id":Uuid::new_v4(),
            "expected_version":version,"route":route,
        })
    };
    let route_path = "/v1/station-routes";
    let foreign_route = route(0, json!({"kind":"station","station_id":fixture(713)}));
    assert_eq!(
        catalog_request(&app, &owner, Method::PUT, route_path, Some(&foreign_route))
            .await
            .0,
        StatusCode::NOT_FOUND
    );
    let no_production = route(0, json!({"kind":"no_production"}));
    expect_status(
        catalog_request(&app, &owner, Method::PUT, route_path, Some(&no_production)).await,
        StatusCode::OK,
    );
    let inherit = route(1, json!({"kind":"inherit_category"}));
    expect_status(
        catalog_request(&app, &owner, Method::PUT, route_path, Some(&inherit)).await,
        StatusCode::OK,
    );
    let branch_routes = expect_status(
        catalog_request(&app, &owner, Method::GET, route_path, None).await,
        StatusCode::OK,
    );
    assert!(
        branch_routes["data"]["product_routes"]
            .as_array()
            .unwrap()
            .iter()
            .any(|route| route["target_id"] == json!(product)
                && route["inherit_category"] == true
                && route["version"] == 2)
    );
    assert_eq!(
        branch_routes["data"]["stations"][0]["id"],
        json!(fixture(712))
    );

    let price = edit(0, json!({"kind":"override","price_lak":20500}));
    let unavailable = edit(1, json!({"available":false}));
    assert_eq!(
        catalog_request(&app, &staff_session, Method::PUT, &price_path, Some(&price))
            .await
            .0,
        StatusCode::FORBIDDEN
    );
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &price_path, Some(&price)).await,
        StatusCode::OK,
    );
    assert_eq!(
        catalog_request(
            &app,
            &staff_session,
            Method::PUT,
            &availability_path,
            Some(&unavailable)
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );
    sqlx::query(
        "INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed)
         VALUES ($1,$2,$3,$4,'catalog.availability.write',true)",
    ).bind(tenant).bind(Uuid::new_v4()).bind(member).bind(store).execute(&admin).await.unwrap();
    let refresh = |grant: &DeviceGrant| grant.refresh.expose_for_delivery().to_string();
    let staff = device
        .refresh(
            &refresh(&staff),
            "192.0.2.69".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let sibling = device
        .refresh(
            &refresh(&sibling),
            "192.0.2.70".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let access = staff.access.expose_for_delivery();
    let sibling_access = sibling.access.expose_for_delivery();
    let staff_session = Session::Native(&access);
    let sibling_session = Session::Native(&sibling_access);
    let sibling_before = snapshot(&app, &sibling).await;
    assert_eq!(
        catalog_request(
            &app,
            &sibling_session,
            Method::PUT,
            &availability_path,
            Some(&unavailable)
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::PUT,
            &availability_path,
            Some(&unavailable),
        )
        .await,
        StatusCode::OK,
    );
    let first_after = snapshot(&app, &staff).await;
    let sibling_after = snapshot(&app, &sibling).await;
    let first_product = first_after
        .products
        .iter()
        .find(|item| item.id == product)
        .unwrap();
    let sibling_product = sibling_after
        .products
        .iter()
        .find(|item| item.id == product)
        .unwrap();
    assert!(!first_product.available);
    assert_eq!(first_product.effective_base_price_lak, 20_500);
    assert_eq!(first_product.store_version, 2);
    assert!(sibling_product.available);
    assert_eq!(sibling_product.effective_base_price_lak, 19_000);
    assert_eq!(
        sibling_after.catalog_version,
        sibling_before.catalog_version
    );
    assert_eq!(sibling_after.cursor, sibling_before.cursor);
    let saved_branch = expect_status(
        catalog_request(&app, &owner, Method::GET, &products, None).await,
        StatusCode::OK,
    );
    assert_eq!(
        saved_branch["data"]["branch"],
        json!({"version":2,"available":false,"price_override_lak":20500})
    );

    let restore_price = edit(2, json!({"kind":"base"}));
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &price_path, Some(&restore_price)).await,
        StatusCode::OK,
    );
    let after_restore = snapshot(&app, &staff).await;
    let restored = after_restore
        .products
        .iter()
        .find(|item| item.id == product)
        .unwrap();
    assert_eq!(restored.effective_base_price_lak, 19_000);
    assert!(!restored.available);

    let group_path = format!("/v1/modifier-groups/{group}");
    let mut moved_option = modifier_data.clone();
    moved_option["options"][0]["id"] = json!(fixture(724));
    let rejected = edit(1, moved_option);
    assert_eq!(
        catalog_request(&app, &owner, Method::PATCH, &group_path, Some(&rejected))
            .await
            .0,
        StatusCode::UNPROCESSABLE_ENTITY
    );
    let mut replacement = modifier_data;
    replacement["options"][0]["id"] = json!(fixture(741));
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &group_path,
            Some(&edit(1, replacement)),
        )
        .await,
        StatusCode::OK,
    );
    let configured = expect_status(
        catalog_request(&app, &owner, Method::GET, &group_path, None).await,
        StatusCode::OK,
    );
    assert_eq!(configured["data"]["version"], 2);
    assert!(
        configured["data"]["options"]
            .as_array()
            .unwrap()
            .iter()
            .any(|row| row["id"] == json!(option) && row["active"] == false)
    );

    let old_tax_path = format!("/v1/tax-profiles/{}", fixture(717));
    let revised_tax = edit(
        1,
        json!({
            "name":"Synthetic revised tax","rate_bps":800,"inclusive":true,"rounding_policy":"unit_half_even"
        }),
    );
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &old_tax_path,
            Some(&revised_tax),
        )
        .await,
        StatusCode::OK,
    );
    let historic: (i64, Value) = sqlx::query_as(
        "SELECT unit_price,tax_snapshot FROM pos.order_lines WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
    ).bind(tenant).bind(store).bind(fixture(730)).fetch_one(&admin).await.unwrap();
    assert_eq!(
        historic,
        (
            37_000,
            json!({"inclusive":false,"rate_bps":700,"version":1})
        )
    );

    let category_path = format!("{categories}/{category}");
    let left = edit(
        1,
        json!({"name":"Concurrent left","sort_order":2,"archived":true}),
    );
    let right = edit(
        1,
        json!({"name":"Concurrent right","sort_order":2,"archived":true}),
    );
    let (a, b) = tokio::join!(
        catalog_request(&app, &owner, Method::PATCH, &category_path, Some(&left)),
        catalog_request(&app, &owner, Method::PATCH, &category_path, Some(&right)),
    );
    let (success, failure) = if a.0 == StatusCode::OK {
        (a, b)
    } else {
        (b, a)
    };
    assert_eq!(expect_status(success, StatusCode::OK)["data"]["version"], 2);
    assert_eq!(
        expect_status(failure, StatusCode::CONFLICT)["error"]["code"],
        "VERSION_CONFLICT"
    );
    let final_first = snapshot(&app, &staff).await;
    assert!(final_first.products.iter().all(|item| item.id != product));
    let archived = expect_status(
        catalog_request(&app, &owner, Method::GET, &category_path, None).await,
        StatusCode::OK,
    );
    assert_eq!(archived["data"]["archived"], true);

    // Change the selected branch while the command is blocked in the catalog
    // transaction. The eventual commit must use the same scope authenticated at ingress.
    let mut blocked = admin.begin().await.unwrap();
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text, 2026122804))")
        .bind(tenant)
        .execute(blocked.as_mut())
        .await
        .unwrap();
    let waiting_path = format!("/v1/products/{}/store-price", fixture(718));
    let waiting_edit = edit(1, json!({"kind":"override","price_lak":35500}));
    let (waiting, ()) = tokio::join!(
        catalog_request(
            &app,
            &owner,
            Method::PUT,
            &waiting_path,
            Some(&waiting_edit)
        ),
        async {
            wait_for_catalog_lock(&admin, "SELECT pg_advisory_xact_lock").await;
            owner_auth
                .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
                .await
                .unwrap();
            blocked.commit().await.unwrap();
        },
    );
    expect_status(waiting, StatusCode::UNAUTHORIZED);
    let unchanged_price: i64 = sqlx::query_scalar(
        "SELECT price_override FROM pos.store_products WHERE (tenant_id,store_id,product_id) = ($1,$2,$3)",
    ).bind(tenant).bind(store).bind(fixture(718)).fetch_one(&admin).await.unwrap();
    assert_eq!(unchanged_price, 35000);
    assert_eq!(snapshot(&app, &staff).await.cursor, final_first.cursor);

    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let station = fixture(750);
    sqlx::query(
        "INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active)
         VALUES ($1,$2,$3,'Synthetic archiving station','kitchen',120,true,true)",
    ).bind(tenant).bind(store).bind(station).execute(&admin).await.unwrap();
    let mut archive_station = admin.begin().await.unwrap();
    sqlx::query(
        "UPDATE pos.stations SET active = false WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store)
    .bind(station)
    .execute(archive_station.as_mut())
    .await
    .unwrap();
    let route_command = Uuid::new_v4();
    let pending_route = json!({
        "target":"product","target_id":fixture(718),"command_id":route_command,
        "expected_version":0,"route":{"kind":"station","station_id":station}
    });
    let (rejected_route, ()) = tokio::join!(
        catalog_request(&app, &owner, Method::PUT, route_path, Some(&pending_route)),
        async {
            wait_for_catalog_lock(&admin, "SELECT id FROM pos.stations").await;
            archive_station.commit().await.unwrap();
        },
    );
    expect_status(rejected_route, StatusCode::NOT_FOUND);
    let uncommitted: (bool, bool) = sqlx::query_as(
        "SELECT EXISTS (SELECT 1 FROM pos.processed_commands WHERE (tenant_id,command_id) = ($1,$2)),
                EXISTS (SELECT 1 FROM pos.product_station_routes WHERE
                    (tenant_id,store_id,product_id) = ($1,$3,$4))",
    ).bind(tenant).bind(route_command).bind(store).bind(fixture(718)).fetch_one(&admin).await.unwrap();
    assert_eq!(uncommitted, (false, false));
    assert_eq!(snapshot(&app, &staff).await.cursor, final_first.cursor);

    let final_sibling = snapshot(&app, &sibling).await;
    assert_eq!((final_first.cursor, final_sibling.cursor), (12, 7));
    let fanout: Vec<(Uuid, i64, i64, i64)> = sqlx::query_as(
        "SELECT e.store_id,count(*),min(e.cursor),max(e.cursor)
         FROM pos.store_event_stream e JOIN pos.outbox_events o
           USING (tenant_id,store_id,event_id)
         WHERE e.tenant_id = $1 AND e.event_type = 'catalog.updated' AND e.schema_version = 1
           AND e.aggregate_id = e.store_id AND e.aggregate_version = (e.payload->>'catalog_version')::bigint
           AND e.audience = '{\"roles\":[\"OWNER\",\"STAFF\"],\"capability\":\"catalog.read\"}'::jsonb
           AND o.consumer = 'store_notifications' AND o.delivery_status = 'PENDING'
         GROUP BY e.store_id ORDER BY e.store_id",
    ).bind(tenant).fetch_all(&admin).await.unwrap();
    assert_eq!(fanout, [(store, 12, 1, 12), (other_store, 7, 1, 7)]);
    let foreign_event_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.store_event_stream WHERE tenant_id <> $1 AND tenant_id <> $2",
    )
    .bind(tenant)
    .bind(new_tenant)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(foreign_event_count, 0);
    let newly_seeded_media_events:i64=sqlx::query_scalar("SELECT count(*) FROM pos.store_event_stream WHERE tenant_id=$1 AND event_type='catalog.updated'")
        .bind(new_tenant).fetch_one(&admin).await.unwrap();
    // Six original media/config events, two fanout events for the
    // successful replacement, and two for the prospective category that
    // committed only after entitlement was restored. Replays add none.
    let restored_category_events:i64=sqlx::query_scalar("SELECT count(*) FROM pos.store_event_stream WHERE tenant_id=$1 AND event_type='catalog.updated' AND payload->>'resource_id'=$2 AND payload->>'change'='catalog.category_saved'")
        .bind(new_tenant).bind(prospective_id.to_string()).fetch_one(&admin).await.unwrap();
    assert_eq!(restored_category_events, 2);
    assert_eq!(newly_seeded_media_events, 6 + 2 + restored_category_events);

    let register_id = Uuid::new_v4();
    let command = json!({"id":register_id,"command_id":Uuid::new_v4(),"name":"ຈຸດຊຳລະ QA"});
    let register_path = "/v1/registers";
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, register_path, None).await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::POST,
            register_path,
            Some(&command),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    expect_status(
        catalog_request(
            &app,
            &no_origin,
            Method::POST,
            register_path,
            Some(&command),
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let created = expect_status(
        catalog_request(&app, &owner, Method::POST, register_path, Some(&command)).await,
        StatusCode::CREATED,
    );
    let saved = created["data"].clone();
    assert_eq!(saved["id"], json!(register_id));
    assert_eq!(saved["version"], 1);
    assert_eq!(saved["active"], true);
    let series = Uuid::parse_str(saved["receipt_series_id"].as_str().unwrap()).unwrap();
    let row:(String,i64,i64)=sqlx::query_as("SELECT document_type,next_no,version FROM pos.receipt_series WHERE (tenant_id,store_id,id)=($1,$2,$3)")
        .bind(tenant).bind(store).bind(series).fetch_one(&admin).await.unwrap();
    assert_eq!(row, ("RECEIPT".to_owned(), 1, 1));
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::POST, register_path, Some(&command)).await,
            StatusCode::CREATED
        )["data"],
        saved
    );
    let mut changed = command.clone();
    changed["name"] = json!("Changed replay");
    expect_status(
        catalog_request(&app, &owner, Method::POST, register_path, Some(&changed)).await,
        StatusCode::CONFLICT,
    );
    let mut duplicate = command.clone();
    duplicate["command_id"] = json!(Uuid::new_v4());
    expect_status(
        catalog_request(&app, &owner, Method::POST, register_path, Some(&duplicate)).await,
        StatusCode::CONFLICT,
    );
    let series_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.receipt_series WHERE (tenant_id,store_id)=($1,$2)",
    )
    .bind(tenant)
    .bind(store)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(series_count, 1);
    let listed = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/registers?limit=1", None).await,
        StatusCode::OK,
    );
    assert_eq!(listed["data"]["items"], json!([saved]));
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::GET, register_path, None).await,
            StatusCode::OK
        )["data"]["items"],
        json!([])
    );
    let edit_path = format!("/v1/registers/{register_id}");
    let inactive = json!({"command_id":Uuid::new_v4(),"expected_version":1,"name":"QA inactive","active":false});
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&inactive)).await,
        StatusCode::NOT_FOUND,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let shift = Uuid::new_v4();
    sqlx::query("INSERT INTO pos.shifts (tenant_id,store_id,id,register_id,opened_by,opening_cash) VALUES ($1,$2,$3,$4,$5,0)")
        .bind(tenant).bind(store).bind(shift).bind(register_id).bind(member).execute(&admin).await.unwrap();
    let rejected = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&inactive)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(rejected["error"]["message_key"], "register.active_shift");
    sqlx::query("UPDATE pos.shifts SET closed_at=clock_timestamp(),expected_at_close=0,actual_cash=0 WHERE id=$1")
        .bind(shift).execute(&admin).await.unwrap();
    let saved_edit = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&inactive)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(saved_edit["version"], 2);
    assert_eq!(saved_edit["active"], false);
    assert_eq!(saved_edit["receipt_series_id"], json!(series));
    let register_audit:Uuid=sqlx::query_scalar("SELECT id FROM pos.audit_events WHERE tenant_id=$1 AND store_id=$2 AND target_id=$3 AND action='register.edit'")
        .bind(tenant).bind(store).bind(register_id).fetch_one(&admin).await.unwrap();
    let detail = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{audit_path}/{register_audit}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        detail["data"]["change"],
        json!({"kind":"register_state","before_version":1,"after_version":2,"before_active":true,"after_active":false})
    );
    assert!(!detail.to_string().contains("QA inactive"));

    let stale =
        json!({"command_id":Uuid::new_v4(),"expected_version":1,"name":"stale","active":true});
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&stale)).await,
        StatusCode::CONFLICT,
    );
    let first = json!({"command_id":Uuid::new_v4(),"expected_version":2,"name":"QA active A","active":true});
    let second = json!({"command_id":Uuid::new_v4(),"expected_version":2,"name":"QA active B","active":true});
    let (one, two) = tokio::join!(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&first)),
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&second))
    );
    assert!(matches!(
        (one.0, two.0),
        (StatusCode::OK, StatusCode::CONFLICT) | (StatusCode::CONFLICT, StatusCode::OK)
    ));
    let counts:(i64,i64)=sqlx::query_as("SELECT
        (SELECT count(*) FROM pos.audit_events WHERE target_type='register' AND target_id=$1),
        (SELECT count(*) FROM pos.store_event_stream e JOIN pos.outbox_events o USING(tenant_id,store_id,event_id)
         WHERE e.aggregate_id=$1 AND e.event_type='register.updated' AND e.audience=jsonb_build_object('roles',jsonb_build_array('OWNER'),'capability','settings.manage'))")
        .bind(register_id).fetch_one(&admin).await.unwrap();
    assert_eq!(counts, (3, 3));
    println!(
        "PASS MGT-03 Owner register create, series, scoped list, replay, rollback, active-shift guard, concurrent version and audit/outbox"
    );
    let device_id = staff.identity.device_id;
    let bind_path = format!("/v1/devices/{device_id}/register");
    let bind = json!({"command_id":Uuid::new_v4(),"expected_version":1,"register_id":register_id});
    expect_status(
        catalog_request(&app, &staff_session, Method::PATCH, &bind_path, Some(&bind)).await,
        StatusCode::FORBIDDEN,
    );
    // Direct runtime Staff cannot mutate binding even if it reaches the SQL layer.
    let mut direct = auth
        .begin(StoreActor::from_device(&staff.identity).unwrap())
        .await
        .unwrap();
    let denied = sqlx::query("UPDATE pos.devices SET register_id=$2 WHERE id=$1")
        .bind(device_id)
        .bind(register_id)
        .execute(direct.connection())
        .await;
    assert!(denied.is_err() || denied.unwrap().rows_affected() == 0);
    drop(direct);
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&bind)).await,
        StatusCode::NOT_FOUND,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let missing_target = json!({"command_id":Uuid::new_v4(),"expected_version":1});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &bind_path,
            Some(&missing_target),
        )
        .await,
        StatusCode::BAD_REQUEST,
    );
    let bound = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&bind)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(
        bound,
        json!({"device_id":device_id,"register_id":register_id,"version":2})
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&bind)).await,
            StatusCode::OK
        )["data"],
        bound
    );
    let stale = json!({"command_id":Uuid::new_v4(),"expected_version":1,"register_id":null});
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&stale)).await,
        StatusCode::CONFLICT,
    );
    assert!(
        sqlx::query("UPDATE pos.devices SET register_binding_version=1 WHERE id=$1")
            .bind(device_id)
            .execute(&admin)
            .await
            .is_err()
    );
    let identity = expect_status(
        catalog_request(&app, &staff_session, Method::GET, "/v1/me", None).await,
        StatusCode::OK,
    );
    assert_eq!(identity["data"]["register_id"], json!(register_id));
    assert_eq!(identity["data"]["register_binding_version"], 2);
    let managed = expect_status(
        catalog_request(&app, &owner, Method::GET, "/v1/devices", None).await,
        StatusCode::OK,
    );
    let bound_device = managed["data"]["devices"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == json!(device_id))
        .unwrap();
    assert_eq!(bound_device["register_id"], json!(register_id));
    assert_eq!(bound_device["register_binding_version"], 2);
    let checkout = Uuid::new_v4();
    sqlx::query("INSERT INTO pos.checkout_sessions (tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot,funds_review)
        VALUES ($1,$2,$3,$4,1,1000,'REVIEW',$5,clock_timestamp()+interval '10 minutes','{}',true)")
        .bind(tenant).bind(store).bind(checkout).bind(fixture(727)).bind(member).execute(&admin).await.unwrap();
    let unbind = json!({"command_id":Uuid::new_v4(),"expected_version":2,"register_id":null});
    let blocked = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&unbind)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(blocked["error"]["code"], "PAYMENT_REVIEW_REQUIRED");
    sqlx::query(
        "UPDATE pos.checkout_sessions SET status='CANCELLED',funds_review=false WHERE id=$1",
    )
    .bind(checkout)
    .execute(&admin)
    .await
    .unwrap();
    let unbound = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &bind_path, Some(&unbind)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(
        unbound,
        json!({"device_id":device_id,"register_id":null,"version":3})
    );
    let identity = expect_status(
        catalog_request(&app, &staff_session, Method::GET, "/v1/me", None).await,
        StatusCode::OK,
    );
    assert_eq!(identity["data"]["register_id"], Value::Null);
    assert_eq!(identity["data"]["register_binding_version"], 3);
    let binding_events:i64=sqlx::query_scalar("SELECT count(*) FROM pos.store_event_stream e JOIN pos.outbox_events o USING(tenant_id,store_id,event_id)
        WHERE e.aggregate_id=$1 AND e.event_type='device.register_changed'").bind(device_id).fetch_one(&admin).await.unwrap();
    assert_eq!(binding_events, 2);
    println!(
        "PASS MGT-03 versioned Owner Staff-device binding, scope/RLS direct Staff denial, current /me, unresolved checkout block, and unbind"
    );

    let employee_id = Uuid::new_v4();
    let employee_path = "/v1/employees";
    let employee = json!({"id":employee_id,"command_id":Uuid::new_v4(),"display_name":"QA Employee","role":"STAFF"});
    expect_status(
        catalog_request(&app, &staff_session, Method::GET, employee_path, None).await,
        StatusCode::UNAUTHORIZED,
    );
    expect_status(
        catalog_request(
            &app,
            &no_origin,
            Method::POST,
            employee_path,
            Some(&employee),
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let users_before: i64 = sqlx::query_scalar("SELECT count(*) FROM pos.users")
        .fetch_one(&admin)
        .await
        .unwrap();
    let mut invalid = employee.clone();
    invalid["role"] = json!("OWNER");
    expect_status(
        catalog_request(&app, &owner, Method::POST, employee_path, Some(&invalid)).await,
        StatusCode::BAD_REQUEST,
    );
    let created = expect_status(
        catalog_request(&app, &owner, Method::POST, employee_path, Some(&employee)).await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    assert_eq!(
        created,
        json!({"id":employee_id,"display_name":"QA Employee","role":"STAFF","status":"ACTIVE","version":1})
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::POST, employee_path, Some(&employee)).await,
            StatusCode::CREATED
        )["data"],
        created
    );
    let create_audit:Uuid=sqlx::query_scalar("SELECT id FROM pos.audit_events WHERE tenant_id=$1 AND store_id=$2 AND target_id=$3 AND action='EMPLOYEE_CREATED'")
        .bind(tenant).bind(store).bind(employee_id).fetch_one(&admin).await.unwrap();
    let summary = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{audit_path}/{create_audit}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        summary["data"]["change"],
        json!({"kind":"employee_state","before":null,
       "after":{"version":1,"role":"STAFF","status":"ACTIVE"}})
    );
    assert!(!summary.to_string().contains("QA Employee"));
    let mut changed = employee.clone();
    changed["display_name"] = json!("Changed payload");
    expect_status(
        catalog_request(&app, &owner, Method::POST, employee_path, Some(&changed)).await,
        StatusCode::CONFLICT,
    );
    let mut duplicate = employee.clone();
    duplicate["command_id"] = json!(Uuid::new_v4());
    expect_status(
        catalog_request(&app, &owner, Method::POST, employee_path, Some(&duplicate)).await,
        StatusCode::CONFLICT,
    );
    let kitchen_id = Uuid::new_v4();
    let kitchen_create = json!({"id":kitchen_id,"command_id":Uuid::new_v4(),"display_name":"QA Kitchen","role":"KITCHEN"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            employee_path,
            Some(&kitchen_create),
        )
        .await,
        StatusCode::CREATED,
    );
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM pos.users")
            .fetch_one(&admin)
            .await
            .unwrap(),
        users_before + 2
    );
    let (no_email, no_owner_credential, assignments):(bool,bool,i64)=sqlx::query_as("SELECT u.normalized_email IS NULL,
        NOT EXISTS (SELECT 1 FROM pos.owner_credentials c WHERE c.user_id=u.id),
        (SELECT count(*) FROM pos.store_memberships a WHERE (a.tenant_id,a.membership_id)=(m.tenant_id,m.id))
        FROM pos.memberships m JOIN pos.users u ON u.id=m.user_id WHERE (m.tenant_id,m.id)=($1,$2)")
        .bind(tenant).bind(employee_id).fetch_one(&admin).await.unwrap();
    assert_eq!(
        (no_email, no_owner_credential, assignments),
        (true, true, 1)
    );
    let owner_db = PgPool::connect(&env::var("CORE04_OWNER_DSN").unwrap())
        .await
        .unwrap();
    let unauthenticated: i64 =
        sqlx::query_scalar("SELECT count(*) FROM pos_private.list_owner_businesses(NULL,51)")
            .fetch_one(&owner_db)
            .await
            .unwrap();
    assert_eq!(unauthenticated, 0);
    assert!(
        sqlx::query("SELECT * FROM pos_private.owner_business_tenants($1,NULL,51)")
            .bind(fixture(710))
            .fetch_all(&owner_db)
            .await
            .is_err()
    );
    assert!(
        sqlx::query("INSERT INTO pos.users(id,normalized_email,status) VALUES ($1,NULL,'ACTIVE')")
            .bind(Uuid::new_v4())
            .execute(&owner_db)
            .await
            .is_err()
    );
    let page = expect_status(
        catalog_request(&app, &owner, Method::GET, employee_path, None).await,
        StatusCode::OK,
    );
    assert!(page["data"]["items"].as_array().unwrap().contains(&created));
    assert!(
        page["data"]["items"]
            .as_array()
            .unwrap()
            .iter()
            .all(|e| e["role"] != "OWNER" && e.get("user_id").is_none())
    );
    let edit_path = format!("{employee_path}/{employee_id}");
    let disabled = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA renamed","status":"INACTIVE"});
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&disabled)).await,
        StatusCode::NOT_FOUND,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let multi = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA multi store","status":"INACTIVE"});
    let denied = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &format!("{employee_path}/{member}"),
            Some(&multi),
        )
        .await,
        StatusCode::CONFLICT,
    );
    assert_eq!(
        denied["error"]["message_key"],
        "employee.multi_store_requires_explicit_scope"
    );
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &format!("{employee_path}/{}", fixture(711)),
            Some(&multi),
        )
        .await,
        StatusCode::NOT_FOUND,
    );
    let issued = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":employee_id})),
        )
        .await,
        StatusCode::CREATED,
    );
    let native = device
        .activate(
            Activation {
                code: issued["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA new staff".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(native.identity.membership_id, employee_id);
    use pos_application::authorization::{Capability, Decision};
    use pos_infrastructure::authorization::Target;
    let permission_path = format!("{edit_path}/permissions");
    // Legacy tenant-wide grants are retained and visible, never silently
    // erased by a store-specific replacement.
    sqlx::query(
        "INSERT INTO pos.employee_permissions
        (tenant_id,id,membership_id,store_id,permission_key,allowed)
        VALUES ($1,gen_random_uuid(),$2,NULL,'ticket.rename',false)",
    )
    .bind(tenant)
    .bind(employee_id)
    .execute(&admin)
    .await
    .unwrap();
    let native = device
        .refresh(
            &native.refresh.expose_for_delivery(),
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let first = expect_status(
        catalog_request(&app, &owner, Method::GET, &permission_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(first["overrides"], json!([]));
    assert_eq!(
        first["inherited"],
        json!([{"permission_key":"ticket.rename","allowed":false,"amount_limit_lak":null}])
    );
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::GET, &permission_path, None).await,
        StatusCode::NOT_FOUND,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let multi_path = format!("{employee_path}/{member}/permissions");
    let no_context: Option<i64> =
        sqlx::query_scalar("SELECT pos_private.lock_owner_staff_permission_target($1)")
            .bind(member)
            .fetch_one(&owner_db)
            .await
            .unwrap();
    assert!(no_context.is_none());
    let multi_view = expect_status(
        catalog_request(&app, &owner, Method::GET, &multi_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let sibling_before = expect_status(
        catalog_request(&app, &owner, Method::GET, &multi_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let mut overrides = multi_view["overrides"].as_array().unwrap().clone();
    overrides
        .push(json!({"permission_key":"ticket.rename","allowed":false,"amount_limit_lak":null}));
    let multi_edit = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":multi_view["permission_epoch"],"overrides":overrides});
    let multi_changed = expect_status(
        catalog_request(&app, &owner, Method::PUT, &multi_path, Some(&multi_edit)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert!(
        multi_changed["permission_epoch"].as_i64().unwrap()
            > multi_view["permission_epoch"].as_i64().unwrap()
    );
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let sibling_after = expect_status(
        catalog_request(&app, &owner, Method::GET, &multi_path, None).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(sibling_after["overrides"], sibling_before["overrides"]);
    assert_eq!(sibling_after["inherited"], sibling_before["inherited"]);
    assert_eq!(
        sibling_after["permission_epoch"],
        multi_changed["permission_epoch"]
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE04_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let mut refreshed_grants = Vec::new();
    for (grant, decision) in [
        (&staff, Decision::PermissionDenied),
        (&sibling, Decision::Allowed),
    ] {
        assert!(
            device
                .identify(&grant.access.expose_for_delivery())
                .await
                .is_err()
        );
        let fresh = device
            .refresh(
                &grant.refresh.expose_for_delivery(),
                "192.0.2.89".parse().unwrap(),
                Uuid::new_v4(),
            )
            .await
            .unwrap();
        let mut scope = auth
            .begin(StoreActor::from_device(&fresh.identity).unwrap())
            .await
            .unwrap();
        assert_eq!(
            scope
                .check(Capability::TicketRename, Target::Store, None)
                .await
                .unwrap(),
            decision
        );
        scope.commit().await.unwrap();
        refreshed_grants.push(fresh);
    }
    let restore = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":multi_changed["permission_epoch"],"overrides":multi_view["overrides"]});
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &multi_path, Some(&restore)).await,
        StatusCode::OK,
    );
    let staff = device
        .refresh(
            &refreshed_grants[0].refresh.expose_for_delivery(),
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let sibling = device
        .refresh(
            &refreshed_grants[1].refresh.expose_for_delivery(),
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let staff_access = staff.access.expose_for_delivery();
    let staff_session = Session::Native(&staff_access);
    println!(
        "PASS multi-store Staff selected-store override: both access epochs retire, fresh branch policies differ, sibling unchanged"
    );
    let mut scoped = auth
        .begin(StoreActor::from_device(&native.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        scoped
            .check(Capability::PaymentCollect, Target::Store, Some(1000))
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    scoped.commit().await.unwrap();
    let override_request = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":first["permission_epoch"],
        "overrides":[{"permission_key":"ticket.append","allowed":false,"amount_limit_lak":null},
                    {"permission_key":"payment.collect","allowed":true,"amount_limit_lak":1000},
                    {"permission_key":"ticket.cancel_started","allowed":true,"amount_limit_lak":1000}]});
    let bad = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":first["permission_epoch"],
        "overrides":[{"permission_key":"payment.refund","allowed":true,"amount_limit_lak":null}]});
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &permission_path, Some(&bad)).await,
        StatusCode::BAD_REQUEST,
    );
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::PUT,
            &permission_path,
            Some(&override_request),
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{employee_path}/{kitchen_id}/permissions"),
            None,
        )
        .await,
        StatusCode::NOT_FOUND,
    );
    let changed = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PUT,
            &permission_path,
            Some(&override_request),
        )
        .await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert!(
        changed["permission_epoch"].as_i64().unwrap() > first["permission_epoch"].as_i64().unwrap()
    );
    assert_eq!(changed["overrides"][0]["permission_key"], "payment.collect");
    let mut replay = override_request.clone();
    replay["overrides"].as_array_mut().unwrap().reverse();
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PUT, &permission_path, Some(&replay)).await,
            StatusCode::OK
        )["data"],
        changed
    );
    let mut stale = override_request.clone();
    stale["command_id"] = json!(Uuid::new_v4());
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &permission_path, Some(&stale)).await,
        StatusCode::CONFLICT,
    );
    assert!(
        device
            .identify(&native.access.expose_for_delivery())
            .await
            .is_err()
    );
    let native = device
        .refresh(
            &native.refresh.expose_for_delivery(),
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let mut scoped = auth
        .begin(StoreActor::from_device(&native.identity).unwrap())
        .await
        .unwrap();
    for (cap, amount, decision) in [
        (Capability::PaymentCollect, Some(1000), Decision::Allowed),
        (
            Capability::PaymentCollect,
            Some(1001),
            Decision::PermissionDenied,
        ),
        (Capability::TicketAppend, None, Decision::PermissionDenied),
        (
            Capability::TicketCancelStarted,
            Some(1000),
            Decision::OwnerApprovalRequired,
        ),
        (
            Capability::PaymentRefund,
            Some(1000),
            Decision::PermissionDenied,
        ),
    ] {
        assert_eq!(
            scoped.check(cap, Target::Store, amount).await.unwrap(),
            decision
        );
    }
    scoped.commit().await.unwrap();

    // Clearing store overrides restores existing default role policy.
    let clear = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":changed["permission_epoch"],"overrides":[]});
    let cleared = expect_status(
        catalog_request(&app, &owner, Method::PUT, &permission_path, Some(&clear)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(cleared["overrides"], json!([]));
    assert_eq!(cleared["inherited"], first["inherited"]);
    assert!(
        cleared["permission_epoch"].as_i64().unwrap()
            > changed["permission_epoch"].as_i64().unwrap()
    );
    let native = device
        .refresh(
            &native.refresh.expose_for_delivery(),
            "192.0.2.89".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let mut scoped = auth
        .begin(StoreActor::from_device(&native.identity).unwrap())
        .await
        .unwrap();
    assert_eq!(
        scoped
            .check(Capability::PaymentCollect, Target::Store, Some(1000))
            .await
            .unwrap(),
        Decision::PermissionDenied
    );
    assert_eq!(
        scoped
            .check(Capability::TicketAppend, Target::Store, None)
            .await
            .unwrap(),
        Decision::Allowed
    );
    scoped.commit().await.unwrap();
    println!(
        "PASS selected-store Staff permission overrides, current epoch, exact replay, approval and money cap, default restoration"
    );
    let inactive = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&disabled)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(inactive["status"], "INACTIVE");
    assert_eq!(inactive["version"], 2);
    let edit_audit:Uuid=sqlx::query_scalar("SELECT id FROM pos.audit_events WHERE tenant_id=$1 AND store_id=$2 AND target_id=$3 AND action='EMPLOYEE_EDITED' AND after_redacted->>'version'='2'")
        .bind(tenant).bind(store).bind(employee_id).fetch_one(&admin).await.unwrap();
    let summary = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{audit_path}/{edit_audit}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(
        summary["data"]["change"],
        json!({"kind":"employee_state",
        "before":{"version":1,"role":"STAFF","status":"ACTIVE"},
        "after":{"version":2,"role":"STAFF","status":"INACTIVE"}})
    );
    assert!(!summary.to_string().contains("QA renamed"));
    assert!(
        device
            .identify(&native.access.expose_for_delivery())
            .await
            .is_err()
    );
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&disabled)).await,
            StatusCode::OK
        )["data"],
        inactive
    );
    let stale = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"stale","status":"ACTIVE"});
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&stale)).await,
        StatusCode::CONFLICT,
    );
    let enabled = json!({"command_id":Uuid::new_v4(),"expected_version":2,"display_name":"QA renamed","status":"ACTIVE"});
    let active = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &edit_path, Some(&enabled)).await,
        StatusCode::OK,
    );
    assert_eq!(active["data"]["version"], 3);
    assert!(
        device
            .refresh(
                &native.refresh.expose_for_delivery(),
                "192.0.2.89".parse().unwrap(),
                Uuid::new_v4()
            )
            .await
            .is_err()
    );
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos.audit_events WHERE target_type='EMPLOYEE' AND target_id=$1",
    )
    .bind(employee_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(count, 5);
    // A role transition is deliberately a separate disabled-state action.
    let candidate_path = format!("{employee_path}/{kitchen_id}");
    let active_role = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA Kitchen","status":"ACTIVE","role":"STAFF"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&active_role),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    let invalid_role = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA Kitchen","status":"INACTIVE","role":"OWNER"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&invalid_role),
        )
        .await,
        StatusCode::BAD_REQUEST,
    );
    let code = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":kitchen_id})),
        )
        .await,
        StatusCode::CREATED,
    );
    let kitchen_native = device
        .activate(
            Activation {
                code: code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA role candidate".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.90".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let station_id = fixture(712);
    let station_path = format!("/v1/stations/{station_id}/members");
    let station_version: i64 = sqlx::query_scalar(
        "SELECT version FROM pos.stations WHERE (tenant_id,store_id,id)=($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store)
    .bind(station_id)
    .fetch_one(&admin)
    .await
    .unwrap();
    let station_assign = json!({"command_id":Uuid::new_v4(),"expected_version":station_version,"membership_ids":[kitchen_id]});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PUT,
            &station_path,
            Some(&station_assign),
        )
        .await,
        StatusCode::OK,
    );
    let disable_role = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA Kitchen","status":"INACTIVE"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&disable_role),
        )
        .await,
        StatusCode::OK,
    );
    let role = json!({"command_id":Uuid::new_v4(),"expected_version":2,"display_name":"QA Kitchen","status":"INACTIVE","role":"STAFF"});
    expect_status(
        catalog_request(&app, &owner, Method::PATCH, &candidate_path, Some(&role)).await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    let station_clear = json!({"command_id":Uuid::new_v4(),"expected_version":station_version+1,"membership_ids":[]});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PUT,
            &station_path,
            Some(&station_clear),
        )
        .await,
        StatusCode::OK,
    );
    let changed_role = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &candidate_path, Some(&role)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(changed_role["role"], "STAFF");
    assert_eq!(changed_role["version"], 3);
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PATCH, &candidate_path, Some(&role)).await,
            StatusCode::OK
        )["data"],
        changed_role
    );
    let enable_role = json!({"command_id":Uuid::new_v4(),"expected_version":3,"display_name":"QA Kitchen","status":"ACTIVE"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&enable_role),
        )
        .await,
        StatusCode::OK,
    );
    assert!(
        device
            .refresh(
                &kitchen_native.refresh.expose_for_delivery(),
                "192.0.2.90".parse().unwrap(),
                Uuid::new_v4()
            )
            .await
            .is_err()
    );
    let code = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":kitchen_id})),
        )
        .await,
        StatusCode::CREATED,
    );
    let staff_native = device
        .activate(
            Activation {
                code: code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA re-enrolled role".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.90".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(staff_native.identity.role, "STAFF");
    let disable_again = json!({"command_id":Uuid::new_v4(),"expected_version":4,"display_name":"QA Kitchen","status":"INACTIVE"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&disable_again),
        )
        .await,
        StatusCode::OK,
    );
    let role_back = json!({"command_id":Uuid::new_v4(),"expected_version":5,"display_name":"QA Kitchen","status":"INACTIVE","role":"KITCHEN"});
    let b = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &candidate_path,
            Some(&role_back),
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(b["data"]["role"], "KITCHEN");

    // A retained inherited grant prevents switching Staff into a Kitchen role.
    let disable_granted = json!({"command_id":Uuid::new_v4(),"expected_version":3,"display_name":"QA renamed","status":"INACTIVE"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &edit_path,
            Some(&disable_granted),
        )
        .await,
        StatusCode::OK,
    );
    let role_with_grant = json!({"command_id":Uuid::new_v4(),"expected_version":4,"display_name":"QA renamed","status":"INACTIVE","role":"KITCHEN"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &edit_path,
            Some(&role_with_grant),
        )
        .await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    assert!(
        sqlx::query("UPDATE pos.memberships SET role='OWNER' WHERE (tenant_id,id)=($1,$2)")
            .bind(tenant)
            .bind(kitchen_id)
            .execute(&owner_db)
            .await
            .is_err()
    );
    println!(
        "PASS disabled Staff/Kitchen role transitions, no Owner or live transition, old native session rejected, inherited grant blocks change"
    );
    println!(
        "PASS MGT-03 scoped employee create Staff/Kitchen, no Owner/user linking, replay/rollback, current activation and disable/re-enable revocation"
    );
    let bulk_first_cursor = snapshot(&app, &staff).await.cursor;
    let bulk_sibling_cursor = snapshot(&app, &sibling).await.cursor;
    let other_product = fixture(718);
    let read_products = || async {
        sqlx::query_as::<_, (Uuid, i64, i64, String, Uuid, Option<Uuid>)>(
            "SELECT id,version,base_price,name,category_id,tax_profile_id FROM pos.products
            WHERE tenant_id=$1 AND id=ANY($2) ORDER BY id",
        )
        .bind(tenant)
        .bind(vec![product, other_product])
        .fetch_all(&admin)
        .await
        .unwrap()
    };
    let before = read_products().await;
    assert_eq!(before.len(), 2);
    let command = Uuid::new_v4();
    let path = "/v1/products/bulk-update";
    let mut invalid = json!({"command_id":command,"rows":[
        {"id":before[0].0,"expected_version":before[0].1},
        {"id":before[1].0,"expected_version":before[1].1+1},
        {"id":fixture(722),"expected_version":1}],"patch":{"base_price_lak":12345}});
    expect_status(
        catalog_request(&app, &staff_session, Method::POST, path, Some(&invalid)).await,
        StatusCode::FORBIDDEN,
    );
    let rejected = expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&invalid)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(rejected["error"]["details"].as_array().unwrap().len(), 2);
    assert_eq!(read_products().await, before);
    assert!(!sqlx::query_scalar::<_,bool>("SELECT EXISTS(SELECT 1 FROM pos.processed_commands WHERE tenant_id=$1 AND command_id=$2)")
        .bind(tenant).bind(command).fetch_one(&admin).await.unwrap());
    invalid["rows"] = json!([{"id":before[0].0,"expected_version":before[0].1},{"id":before[1].0,"expected_version":before[1].1}]);
    let applied = expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&invalid)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(applied.as_array().unwrap().len(), 2);
    let updated = read_products().await;
    for (old, new) in before.iter().zip(&updated) {
        assert_eq!(
            (new.0, new.1, new.2, &new.3, new.4, new.5),
            (old.0, old.1 + 1, 12345, &old.3, old.4, old.5)
        );
    }
    invalid["rows"].as_array_mut().unwrap().reverse();
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::POST, path, Some(&invalid)).await,
            StatusCode::OK
        )["data"],
        applied
    );
    assert_eq!(read_products().await, updated);
    invalid["patch"]["base_price_lak"] = json!(12346);
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&invalid)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(read_products().await, updated);
    let first_after = snapshot(&app, &staff).await;
    let second_after = snapshot(&app, &sibling).await;
    assert_eq!(first_after.cursor, bulk_first_cursor + 2);
    assert_eq!(second_after.cursor, bulk_sibling_cursor + 2);
    let mut race_a = json!({"command_id":Uuid::new_v4(),"rows":[
        {"id":updated[0].0,"expected_version":updated[0].1},
        {"id":updated[1].0,"expected_version":updated[1].1}],"patch":{"base_price_lak":14000}});
    let mut race_b = race_a.clone();
    race_b["command_id"] = json!(Uuid::new_v4());
    race_b["patch"]["base_price_lak"] = json!(15000);
    let (a, b) = tokio::join!(
        catalog_request(&app, &owner, Method::POST, path, Some(&race_a)),
        catalog_request(&app, &owner, Method::POST, path, Some(&race_b))
    );
    assert!(
        (a.0 == StatusCode::OK && b.0 == StatusCode::CONFLICT)
            || (b.0 == StatusCode::OK && a.0 == StatusCode::CONFLICT)
    );
    let winner = read_products().await;
    assert_eq!(winner[0].2, winner[1].2);
    assert_eq!(winner[0].1, updated[0].1 + 1);
    assert_eq!(winner[1].1, updated[1].1 + 1);
    let read_branch = |branch| {
        let admin = &admin;
        async move {
            sqlx::query_as::<_,(Uuid,i64,Option<i64>,bool)>("SELECT p.id,COALESCE(s.version,0),s.price_override,COALESCE(s.availability,true)
            FROM pos.products p LEFT JOIN pos.store_products s ON (s.tenant_id,s.product_id,s.store_id)=(p.tenant_id,p.id,$3)
            WHERE p.tenant_id=$1 AND p.id=ANY($2) ORDER BY p.id").bind(tenant).bind(vec![fixture(718),fixture(719)]).bind(branch)
            .fetch_all(admin).await.unwrap()
        }
    };
    let branch_before = read_branch(store).await;
    let other_before = read_branch(other_store).await;
    let branch_cursor = snapshot(&app, &staff).await.cursor;
    let other_cursor = snapshot(&app, &sibling).await.cursor;
    let branch_cmd = json!({"command_id":Uuid::new_v4(),"rows":[
        {"id":branch_before[0].0,"expected_version":branch_before[0].1},
        {"id":branch_before[1].0,"expected_version":branch_before[1].1}],
        "patch":{"branch_price":{"kind":"override","price_lak":16000},"available":false}});
    let mut stale_branch = branch_cmd.clone();
    stale_branch["rows"][1]["expected_version"] = json!(branch_before[1].1 + 1);
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&stale_branch)).await,
        StatusCode::CONFLICT,
    );
    assert_eq!(read_branch(store).await, branch_before);
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&branch_cmd)).await,
        StatusCode::OK,
    );
    let branch_after = read_branch(store).await;
    assert!(
        branch_after
            .iter()
            .zip(&branch_before)
            .all(|(after, before)| after.1 == before.1 + 1 && after.2 == Some(16000) && !after.3)
    );
    assert_eq!(read_branch(other_store).await, other_before);
    assert_eq!(read_products().await, winner);
    assert_eq!(snapshot(&app, &staff).await.cursor, branch_cursor + 2);
    assert_eq!(snapshot(&app, &sibling).await.cursor, other_cursor);
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=false WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(tenant)
    .execute(&admin)
    .await
    .unwrap();
    // Historical successful bulk command remains recoverable while prospective
    // mixed price/availability and shared catalog writes fail atomically.
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&branch_cmd)).await,
        StatusCode::OK,
    );
    let denied_id = Uuid::new_v4();
    let denied = json!({"command_id":denied_id,"rows":[
        {"id":branch_after[0].0,"expected_version":branch_after[0].1},
        {"id":branch_after[1].0,"expected_version":branch_after[1].1}],
        "patch":{"branch_price":{"kind":"override","price_lak":17000},"available":true}});
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&denied)).await,
        StatusCode::FORBIDDEN,
    );
    let denied_shared = json!({"command_id":Uuid::new_v4(),"rows":[{"id":winner[0].0,"expected_version":winner[0].1}],"patch":{"base_price_lak":18000}});
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&denied_shared)).await,
        StatusCode::FORBIDDEN,
    );
    assert_eq!(read_branch(store).await, branch_after);
    assert_eq!(read_products().await, winner);
    assert!(!sqlx::query_scalar::<_,bool>("SELECT EXISTS(SELECT 1 FROM pos.processed_commands WHERE tenant_id=$1 AND command_id=$2)")
        .bind(tenant).bind(denied_id).fetch_one(&admin).await.unwrap());
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=true WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(tenant)
    .execute(&admin)
    .await
    .unwrap();
    let clear = json!({"command_id":Uuid::new_v4(),"rows":[
        {"id":branch_after[0].0,"expected_version":branch_after[0].1},
        {"id":branch_after[1].0,"expected_version":branch_after[1].1}],
        "patch":{"branch_price":{"kind":"base"}}});
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&clear)).await,
        StatusCode::OK,
    );
    assert!(
        read_branch(store)
            .await
            .iter()
            .all(|r| r.2.is_none() && !r.3)
    );
    let no_override = fixture(720);
    let new_branch = json!({"command_id":Uuid::new_v4(),"rows":[{"id":no_override,"expected_version":0}],
        "expected_scope":{"tenant_id":tenant,"store_id":store},"patch":{"available":false}});
    let mut stale_target = new_branch.clone();
    stale_target["expected_scope"]["store_id"] = json!(other_store);
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&stale_target)).await,
        StatusCode::CONFLICT,
    );
    // Same intended active branch command can proceed; a rejected stale scope
    // did not reserve a receipt. Other legacy batches above omit expected_scope.
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=false WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(tenant)
    .execute(&admin)
    .await
    .unwrap();
    // Pure availability is intentionally operational, not a paid entitlement.
    let created = expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&new_branch)).await,
        StatusCode::OK,
    );
    assert_eq!(created["data"][0]["version"], 1);
    let inserted: (i64, Option<i64>, bool) = sqlx::query_as(
        "SELECT version,price_override,availability FROM pos.store_products
        WHERE (tenant_id,store_id,product_id)=($1,$2,$3)",
    )
    .bind(tenant)
    .bind(store)
    .bind(no_override)
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(inserted, (1, None, false));
    sqlx::query(
        "UPDATE pos.tenant_modules SET enabled=true WHERE tenant_id=$1 AND module_key='CATALOG'",
    )
    .bind(tenant)
    .execute(&admin)
    .await
    .unwrap();
    race_a["command_id"] = json!(Uuid::new_v4());
    race_a["rows"] = json!([{"id":winner[0].0,"expected_version":winner[0].1},
        {"id":winner[1].0,"expected_version":winner[1].1}]);
    race_a["patch"] = json!({"category_id":category,"archived":true});
    expect_status(
        catalog_request(&app, &owner, Method::POST, path, Some(&race_a)).await,
        StatusCode::OK,
    );
    assert_eq!(sqlx::query_scalar::<_,i64>("SELECT count(*) FROM pos.products WHERE tenant_id=$1 AND id=ANY($2) AND category_id=$3 AND archived_at IS NOT NULL")
        .bind(tenant).bind(vec![product,other_product]).bind(category).fetch_one(&admin).await.unwrap(),2);
    println!(
        "PASS MGT01 atomic product bulk edit, all-row rejection, no orphan command, canonical replay and branch fanout"
    );

    let branch_member = Uuid::new_v4();
    let create_branch = json!({"id":branch_member,"command_id":Uuid::new_v4(),"display_name":"QA branch employee","role":"STAFF"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            employee_path,
            Some(&create_branch),
        )
        .await,
        StatusCode::CREATED,
    );
    let store_path = format!("{employee_path}/{branch_member}/stores");
    let listed = expect_status(
        catalog_request(&app, &owner, Method::GET, &store_path, None).await,
        StatusCode::OK,
    )["data"]["items"]
        .clone();
    assert_eq!(listed.as_array().unwrap().len(), 2);
    assert!(
        listed
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["store_id"] == json!(other_store)
                && r["version"] == 0
                && r["active"] == false)
    );
    let page = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{store_path}?limit=1"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(page["data"]["items"].as_array().unwrap().len(), 1);
    let cursor = page["data"]["next_after"].as_str().unwrap();
    let second_page = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::GET,
            &format!("{store_path}?limit=1&after={cursor}"),
            None,
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(second_page["data"]["items"].as_array().unwrap().len(), 1);
    assert!(second_page["data"]["next_after"].is_null());
    let target_path = format!("{store_path}/{other_store}");
    let add = json!({"command_id":Uuid::new_v4(),"expected_version":0,"active":true});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PUT,
            &format!("{store_path}/{}", fixture(705)),
            Some(&add),
        )
        .await,
        StatusCode::NOT_FOUND,
    );
    let attached = expect_status(
        catalog_request(&app, &owner, Method::PUT, &target_path, Some(&add)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(attached["version"], 1);
    assert_eq!(
        expect_status(
            catalog_request(&app, &owner, Method::PUT, &target_path, Some(&add)).await,
            StatusCode::OK
        )["data"],
        attached
    );
    // Replayed assignment results obey the same current visibility gate as
    // other reads. Temporarily change only the synthetic target branch.
    for status in ["INACTIVE", "ACTIVE"] {
        sqlx::query("UPDATE pos.stores SET status=$1 WHERE (tenant_id,id)=($2,$3)")
            .bind(status)
            .bind(tenant)
            .bind(other_store)
            .execute(&admin)
            .await
            .unwrap();
        let reply = catalog_request(&app, &owner, Method::PUT, &target_path, Some(&add)).await;
        if status == "INACTIVE" {
            expect_status(reply, StatusCode::NOT_FOUND);
            let branches = expect_status(
                catalog_request(&app, &owner, Method::GET, &stores_path, None).await,
                StatusCode::OK,
            );
            assert_eq!(branches["data"]["items"].as_array().unwrap().len(), 1);
            assert_eq!(branches["data"]["items"][0]["id"], json!(store));
        } else {
            assert_eq!(expect_status(reply, StatusCode::OK)["data"], attached);
        }
    }

    let primary_code = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    );
    let primary = device
        .activate(
            Activation {
                code: primary_code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA primary branch".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.93".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let target_code = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    );
    let target = device
        .activate(
            Activation {
                code: target_code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA target branch".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.94".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let unused = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    )["data"]["code"]
        .as_str()
        .unwrap()
        .to_owned();
    let perm_path = format!("{employee_path}/{branch_member}/permissions");
    let permissions = expect_status(
        catalog_request(&app, &owner, Method::GET, &perm_path, None).await,
        StatusCode::OK,
    );
    let assign_grant = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":permissions["data"]["permission_epoch"],
        "overrides":[{"permission_key":"receipt.read","allowed":true}]});
    let grant_saved = expect_status(
        catalog_request(&app, &owner, Method::PUT, &perm_path, Some(&assign_grant)).await,
        StatusCode::OK,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let remove = json!({"command_id":Uuid::new_v4(),"expected_version":1,"active":false});
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &target_path, Some(&remove)).await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let clear_grant = json!({"command_id":Uuid::new_v4(),"expected_permission_epoch":grant_saved["data"]["permission_epoch"],"overrides":[]});
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &perm_path, Some(&clear_grant)).await,
        StatusCode::OK,
    );
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();

    let fixture_ticket = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO pos.tickets(tenant_id,store_id,id,name,normalized_name,opened_by)
        VALUES($1,$2,$3,'QA assignment checkout','qa assignment checkout',$4)",
    )
    .bind(tenant)
    .bind(other_store)
    .bind(fixture_ticket)
    .bind(branch_member)
    .execute(&admin)
    .await
    .unwrap();
    let fixture_checkout = Uuid::new_v4();
    sqlx::query("INSERT INTO pos.checkout_sessions(tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot,funds_review)
        VALUES($1,$2,$3,$4,1,1000,'REVIEW',$5,clock_timestamp()+interval '10 minutes','{}',true)")
        .bind(tenant).bind(other_store).bind(fixture_checkout).bind(fixture_ticket).bind(branch_member).execute(&admin).await.unwrap();
    expect_status(
        catalog_request(&app, &owner, Method::PUT, &target_path, Some(&remove)).await,
        StatusCode::UNPROCESSABLE_ENTITY,
    );
    sqlx::query(
        "UPDATE pos.checkout_sessions SET status='CANCELLED',funds_review=false WHERE id=$1",
    )
    .bind(fixture_checkout)
    .execute(&admin)
    .await
    .unwrap();

    let primary = device
        .refresh(
            &primary.refresh.expose_for_delivery(),
            "192.0.2.93".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let target = device
        .refresh(
            &target.refresh.expose_for_delivery(),
            "192.0.2.94".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    let locked = auth
        .begin(StoreActor::from_device(&target.identity).unwrap())
        .await
        .unwrap();
    let (removed, ()) = tokio::join!(
        catalog_request(&app, &owner, Method::PUT, &target_path, Some(&remove)),
        async {
            wait_for_catalog_lock(&admin, "SELECT pos_private.change_employee_assignment").await;
            locked.commit().await.unwrap();
        }
    );
    let removed = expect_status(removed, StatusCode::OK)["data"].clone();
    assert_eq!(removed["active"], false);
    assert_eq!(removed["version"], 2);
    assert!(
        device
            .identify(&target.access.expose_for_delivery())
            .await
            .is_err()
    );
    assert!(
        device
            .refresh(
                &target.refresh.expose_for_delivery(),
                "192.0.2.94".parse().unwrap(),
                Uuid::new_v4()
            )
            .await
            .is_err()
    );
    assert!(
        device
            .identify(&primary.access.expose_for_delivery())
            .await
            .is_err()
    );
    let primary = device
        .refresh(
            &primary.refresh.expose_for_delivery(),
            "192.0.2.93".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(primary.identity.store_id, store);
    let reactivate = json!({"command_id":Uuid::new_v4(),"expected_version":2,"active":true});
    let active = expect_status(
        catalog_request(&app, &owner, Method::PUT, &target_path, Some(&reactivate)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(active["version"], 3);
    assert!(
        device
            .activate(
                Activation {
                    code: unused,
                    pin: "516209".to_owned(),
                    name: "Expired activation".to_owned(),
                    platform: "android".to_owned()
                },
                "192.0.2.94".parse().unwrap(),
                Uuid::new_v4()
            )
            .await
            .is_err()
    );
    assert!(
        device
            .refresh(
                &target.refresh.expose_for_delivery(),
                "192.0.2.94".parse().unwrap(),
                Uuid::new_v4()
            )
            .await
            .is_err()
    );
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let fresh_code = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    );
    let fresh = device
        .activate(
            Activation {
                code: fresh_code["data"]["code"].as_str().unwrap().to_owned(),
                pin: "516209".to_owned(),
                name: "QA new branch device".to_owned(),
                platform: "android".to_owned(),
            },
            "192.0.2.94".parse().unwrap(),
            Uuid::new_v4(),
        )
        .await
        .unwrap();
    assert_eq!(fresh.identity.store_id, other_store);
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    println!(
        "PASS branch assignment add, grant/checkout guard, in-flight lock, device/code revocation, preserved sibling session and explicit reactivation"
    );
    let branch_edit_path = format!("{employee_path}/{branch_member}");
    let no_explicit = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA branch employee","status":"INACTIVE"});
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &branch_edit_path,
            Some(&no_explicit),
        )
        .await,
        StatusCode::CONFLICT,
    );
    let mut incomplete = no_explicit.clone();
    incomplete["affected_store_ids"] = json!([store]);
    expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &branch_edit_path,
            Some(&incomplete),
        )
        .await,
        StatusCode::CONFLICT,
    );
    let unused_primary = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    )["data"]["code"]
        .as_str()
        .unwrap()
        .to_owned();
    owner_auth
        .select_store(&owner_access, tenant, other_store, Uuid::new_v4())
        .await
        .unwrap();
    let unused_sibling = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::POST,
            "/v1/activation-codes",
            Some(&json!({"membership_id":branch_member})),
        )
        .await,
        StatusCode::CREATED,
    )["data"]["code"]
        .as_str()
        .unwrap()
        .to_owned();
    owner_auth
        .select_store(&owner_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    let full = json!({"command_id":Uuid::new_v4(),"expected_version":1,"display_name":"QA global disabled","status":"INACTIVE","affected_store_ids":[other_store,store]});
    let closed = expect_status(
        catalog_request(&app, &owner, Method::PATCH, &branch_edit_path, Some(&full)).await,
        StatusCode::OK,
    )["data"]
        .clone();
    assert_eq!(closed["version"], 2);
    let mut replay_full = full.clone();
    replay_full["affected_store_ids"] = json!([store, other_store]);
    assert_eq!(
        expect_status(
            catalog_request(
                &app,
                &owner,
                Method::PATCH,
                &branch_edit_path,
                Some(&replay_full)
            )
            .await,
            StatusCode::OK
        )["data"],
        closed
    );
    let restore_global = json!({"command_id":Uuid::new_v4(),"expected_version":2,"display_name":"QA global disabled","status":"ACTIVE","affected_store_ids":[store,other_store]});
    let restored = expect_status(
        catalog_request(
            &app,
            &owner,
            Method::PATCH,
            &branch_edit_path,
            Some(&restore_global),
        )
        .await,
        StatusCode::OK,
    );
    assert_eq!(restored["data"]["version"], 3);
    for grant in [&primary, &fresh] {
        assert!(
            device
                .refresh(
                    &grant.refresh.expose_for_delivery(),
                    "192.0.2.93".parse().unwrap(),
                    Uuid::new_v4()
                )
                .await
                .is_err()
        );
    }
    for code in [unused_primary, unused_sibling] {
        assert!(
            device
                .activate(
                    Activation {
                        code,
                        pin: "516209".to_owned(),
                        name: "Revoked global activation".to_owned(),
                        platform: "android".to_owned()
                    },
                    "192.0.2.93".parse().unwrap(),
                    Uuid::new_v4()
                )
                .await
                .is_err()
        );
    }
    println!(
        "PASS explicit full active-store global edit, incomplete scope rejected, canonical replay, old sessions and unused codes revoked"
    );
    let recipient_access = owner_session_for(
        &admin,
        &owner_auth,
        fixture(610),
        "catalog-read@example.test",
        fixture(601),
        fixture(603),
        "192.0.2.91".parse().unwrap(),
    )
    .await;
    let recipient = Session::Owner {
        access: &recipient_access,
        origin: true,
    };
    let request = json!({"email":"catalog-read@example.test"});
    let invite_path = "/v1/owner-invitations";
    let accept_path = "/v1/owner-invitations/accept";
    expect_status(
        catalog_request(
            &app,
            &staff_session,
            Method::POST,
            invite_path,
            Some(&request),
        )
        .await,
        StatusCode::UNAUTHORIZED,
    );
    let own = json!({"email":OWNER_EMAIL});
    expect_status(
        catalog_request(&app, &owner, Method::POST, invite_path, Some(&own)).await,
        StatusCode::BAD_REQUEST,
    );
    let issued = expect_status(
        catalog_request(&app, &owner, Method::POST, invite_path, Some(&request)).await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    let accept = json!({"code":issued["code"],"display_name":"QA Co-owner"});
    expect_status(
        catalog_request(&app, &owner, Method::POST, accept_path, Some(&accept)).await,
        StatusCode::FORBIDDEN,
    );
    let revoke_path = format!(
        "{invite_path}/{}/revoke",
        issued["invitation_id"].as_str().unwrap()
    );
    expect_status(
        catalog_request(&app, &owner, Method::POST, &revoke_path, None).await,
        StatusCode::OK,
    );
    expect_status(
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&accept)).await,
        StatusCode::FORBIDDEN,
    );
    let expired = expect_status(
        catalog_request(&app, &owner, Method::POST, invite_path, Some(&request)).await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    let expired_id = Uuid::parse_str(expired["invitation_id"].as_str().unwrap()).unwrap();
    sqlx::query("UPDATE pos_private.owner_invitations SET expires_at=clock_timestamp()-interval '1 sec' WHERE id=$1")
        .bind(expired_id).execute(&admin).await.unwrap();
    let expired_accept = json!({"code":expired["code"],"display_name":"QA Co-owner"});
    expect_status(
        catalog_request(
            &app,
            &recipient,
            Method::POST,
            accept_path,
            Some(&expired_accept),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    assert!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM pos_private.owner_invitations")
            .fetch_one(&owner_db)
            .await
            .is_err()
    );
    let issued = expect_status(
        catalog_request(&app, &owner, Method::POST, invite_path, Some(&request)).await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    let accept = json!({"code":issued["code"],"display_name":"QA Co-owner"});
    let (one, two) = tokio::join!(
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&accept)),
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&accept))
    );
    let (ok, replay) = if one.0 == StatusCode::CREATED {
        (one, two)
    } else {
        (two, one)
    };
    let accepted = expect_status(ok, StatusCode::CREATED)["data"].clone();
    expect_status(replay, StatusCode::FORBIDDEN);
    assert_eq!(accepted["tenant_id"], json!(tenant));
    assert_eq!(accepted["store_id"], json!(store));
    let added = Uuid::parse_str(accepted["membership_id"].as_str().unwrap()).unwrap();
    let row:(Uuid,String,i64)=sqlx::query_as("SELECT user_id,role,(SELECT count(*) FROM pos.store_memberships a WHERE (a.tenant_id,a.membership_id)=(m.tenant_id,m.id))
        FROM pos.memberships m WHERE (tenant_id,id)=($1,$2)").bind(tenant).bind(added).fetch_one(&admin).await.unwrap();
    assert_eq!(row, (fixture(610), "OWNER".to_owned(), 1));
    expect_status(
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&accept)).await,
        StatusCode::FORBIDDEN,
    );
    owner_auth
        .select_store(&recipient_access, tenant, store, Uuid::new_v4())
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &recipient, Method::GET, employee_path, None).await,
        StatusCode::OK,
    );
    assert!(
        owner_auth
            .select_store(&recipient_access, tenant, other_store, Uuid::new_v4())
            .await
            .is_err()
    );
    let received_branches = expect_status(
        catalog_request(&app, &recipient, Method::GET, &stores_path, None).await,
        StatusCode::OK,
    );
    assert_eq!(
        received_branches["data"]["items"].as_array().unwrap().len(),
        1
    );
    assert_eq!(received_branches["data"]["items"][0]["id"], json!(store));
    let partial_setup = json!({"command_id":Uuid::new_v4(),"tenant_id":tenant,
        "branch_name":"QA partial owner branch","register_name":"QA register","timezone":"Asia/Vientiane","day_cutoff":"04:00"});
    expect_status(
        catalog_request(
            &app,
            &recipient,
            Method::POST,
            "/v1/stores",
            Some(&partial_setup),
        )
        .await,
        StatusCode::FORBIDDEN,
    );
    let partial_scope = json!({"command_id":Uuid::new_v4(),"expected_version":3,"display_name":"Unauthorized global rename",
        "status":"ACTIVE","affected_store_ids":[store,other_store]});
    expect_status(
        catalog_request(
            &app,
            &recipient,
            Method::PATCH,
            &branch_edit_path,
            Some(&partial_scope),
        )
        .await,
        StatusCode::CONFLICT,
    );
    let issued_again = expect_status(
        catalog_request(&app, &owner, Method::POST, invite_path, Some(&request)).await,
        StatusCode::CREATED,
    )["data"]
        .clone();
    let again = json!({"code":issued_again["code"],"display_name":"QA duplicate"});
    expect_status(
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&again)).await,
        StatusCode::CONFLICT,
    );
    // There are now two Owners, so the fixture can disable the issuer without
    // violating the last-owner guard. Acceptance must fail, not silently add
    // authority after the issuer lost it.
    sqlx::query("UPDATE pos.memberships SET status='INACTIVE' WHERE (tenant_id,id)=($1,$2)")
        .bind(tenant)
        .bind(fixture(711))
        .execute(&admin)
        .await
        .unwrap();
    expect_status(
        catalog_request(&app, &recipient, Method::POST, accept_path, Some(&again)).await,
        StatusCode::FORBIDDEN,
    );
    sqlx::query("UPDATE pos.memberships SET status='ACTIVE' WHERE (tenant_id,id)=($1,$2)")
        .bind(tenant)
        .bind(fixture(711))
        .execute(&admin)
        .await
        .unwrap();
    println!(
        "PASS second Owner verified recipient, wrong account denied, expiry/revoke, single-use accept, scoped branch, duplicate and retired issuer denied"
    );
    if env::var("POS_QA_PRODUCT_FILTER_BENCHMARK").as_deref() == Ok("1") {
        owner_auth
            .select_store(&recipient_access, tenant, store, Uuid::new_v4())
            .await
            .unwrap();
        benchmark_owner_product_filters(&app, &admin, &recipient, &owner_auth, tenant, store).await;
    }
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL from core04_catalog_postgres.py"]
async fn authorized_sales_catalog_and_historical_price_snapshot() {
    let admin = PgPool::connect(&env::var("CORE04_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let device = PgDeviceAuth::connect(&env::var("CORE04_DEVICE_DSN").unwrap(), PEPPER)
        .await
        .unwrap();
    let auth = PgAuthorization::connect(&env::var("CORE04_RUNTIME_DSN").unwrap())
        .await
        .unwrap();
    let tenant = fixture(601);
    let first = activate(&admin, &device, tenant, fixture(603), fixture(607)).await;
    let second = activate(&admin, &device, tenant, fixture(604), fixture(607)).await;
    let kitchen = activate(&admin, &device, tenant, fixture(603), fixture(609)).await;
    let app = pos_api::catalog::routes(auth.clone(), Some(device), None);
    assert_eq!(get(&app, None).await.0, StatusCode::UNAUTHORIZED);
    let (status, limited) = get(&app, Some(&kitchen.access.expose_for_delivery())).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert!(limited.get("data").is_none());

    let a = snapshot(&app, &first).await;
    let b = snapshot(&app, &second).await;
    assert_eq!(a.store_id, fixture(603));
    assert_eq!(b.store_id, fixture(604));
    assert_eq!(a.currency, "LAK");
    assert_eq!(a.products.len(), 3);
    assert!(
        a.products
            .iter()
            .all(|product| !matches!(product.sku.as_str(), "archived" | "outside"))
    );
    let wings_a = a
        .products
        .iter()
        .find(|product| product.id == fixture(618))
        .unwrap();
    let wings_b = b
        .products
        .iter()
        .find(|product| product.id == fixture(618))
        .unwrap();
    assert_eq!(wings_a.name, "ປີກໄກ່");
    assert_eq!(wings_a.effective_base_price_lak, 35_000);
    assert_eq!(wings_b.effective_base_price_lak, 30_000);
    assert!(
        matches!(wings_a.route, SaleRoute::Station { station_id, target_seconds:480, .. } if station_id == fixture(612))
    );
    assert!(
        matches!(wings_b.route, SaleRoute::Station { station_id, target_seconds:240, .. } if station_id == fixture(613))
    );
    assert!(matches!(
        a.products
            .iter()
            .find(|product| product.id == fixture(620))
            .unwrap()
            .route,
        SaleRoute::NoProduction { .. }
    ));
    assert!(
        !a.products
            .iter()
            .find(|product| product.id == fixture(619))
            .unwrap()
            .available
    );
    assert!(
        b.products
            .iter()
            .find(|product| product.id == fixture(619))
            .unwrap()
            .available
    );
    assert_eq!(a.modifier_groups[0].options.len(), 2);
    assert!(
        a.modifier_groups[0]
            .options
            .iter()
            .all(|option| option.id != fixture(625))
    );

    let mut scope = auth
        .begin(StoreActor::from_device(&first.identity).unwrap())
        .await
        .unwrap();
    let mut item = SaleItem {
        product_id: fixture(618),
        quantity: 2,
        expected_unit_price_lak: 37_000,
        expected_route_version: a.routing_version,
        modifier_option_ids: vec![fixture(624)],
    };
    let line = scope
        .resolve_sale_item(a.catalog_version, &item)
        .await
        .unwrap();
    assert_eq!(line.base_unit_price_lak, 35_000);
    assert_eq!(line.unit_price_lak, 37_000);
    assert_eq!(line.quantity, 2);
    assert_eq!(line.modifiers[0].option.price_delta_lak, 2_000);
    assert_eq!(line.tax_profile.as_ref().unwrap().rate_bps, 700);
    assert_eq!(line.tax_profile.as_ref().unwrap().version, 1);
    // Historical unsupported catalog profiles cannot produce new order snapshots.
    // The read model remains inspectable for explicit owner remediation.
    let mut retained: SalesCatalog =
        serde_json::from_value(serde_json::to_value(&a).unwrap()).unwrap();
    let profile = retained
        .tax_profiles
        .iter_mut()
        .find(|profile| profile.id == fixture(617))
        .unwrap();
    profile.rounding_policy = "unsupported_legacy".to_owned();
    assert!(matches!(
        retained.resolve(retained.catalog_version, &item),
        Err(CatalogError::CatalogRuleViolation)
    ));
    let profile = retained
        .tax_profiles
        .iter_mut()
        .find(|profile| profile.id == fixture(617))
        .unwrap();
    profile.rounding_policy = "group_half_up".to_owned();
    profile.rate_bps = 10001;
    assert!(matches!(
        retained.resolve(retained.catalog_version, &item),
        Err(CatalogError::CatalogRuleViolation)
    ));
    item.modifier_option_ids = vec![];
    assert!(matches!(
        scope.resolve_sale_item(a.catalog_version, &item).await,
        Err(CatalogError::ModifierSelectionInvalid)
    ));
    item.modifier_option_ids = vec![fixture(625)];
    assert!(matches!(
        scope.resolve_sale_item(a.catalog_version, &item).await,
        Err(CatalogError::ModifierSelectionInvalid)
    ));
    item.modifier_option_ids = vec![fixture(624), fixture(626)];
    assert!(matches!(
        scope.resolve_sale_item(a.catalog_version, &item).await,
        Err(CatalogError::ModifierSelectionInvalid)
    ));
    item.modifier_option_ids = vec![fixture(624)];
    scope.commit().await.unwrap();

    sqlx::query(
        "UPDATE pos.store_products SET price_override = 40000, version = version + 1
         WHERE (tenant_id,store_id,product_id) = ($1,$2,$3)",
    )
    .bind(fixture(601))
    .bind(fixture(603))
    .bind(fixture(618))
    .execute(&admin)
    .await
    .unwrap();
    let after = snapshot(&app, &first).await;
    let other = snapshot(&app, &second).await;
    assert_eq!(after.catalog_version, a.catalog_version + 1);
    assert_eq!(after.routing_version, a.routing_version);
    assert_eq!(other.catalog_version, b.catalog_version);
    let mut scope = auth
        .begin(StoreActor::from_device(&first.identity).unwrap())
        .await
        .unwrap();
    assert!(matches!(
        scope.resolve_sale_item(a.catalog_version, &item).await,
        Err(CatalogError::PriceChanged)
    ));
    item.expected_unit_price_lak = 42_000;
    assert!(matches!(
        scope.resolve_sale_item(a.catalog_version, &item).await,
        Err(CatalogError::VersionConflict)
    ));
    assert_eq!(
        scope
            .resolve_sale_item(after.catalog_version, &item)
            .await
            .unwrap()
            .unit_price_lak,
        42_000
    );
    scope.commit().await.unwrap();

    sqlx::query(
        "UPDATE pos.stations SET active = false WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
    )
    .bind(fixture(601))
    .bind(fixture(603))
    .bind(fixture(612))
    .execute(&admin)
    .await
    .unwrap();
    let routed = snapshot(&app, &first).await;
    assert_eq!(routed.routing_version, after.routing_version + 1);
    assert!(matches!(
        routed
            .products
            .iter()
            .find(|product| product.id == fixture(618))
            .unwrap()
            .route,
        SaleRoute::Unconfigured { .. }
    ));
    let mut scope = auth
        .begin(StoreActor::from_device(&first.identity).unwrap())
        .await
        .unwrap();
    item.expected_route_version = routed.routing_version;
    assert!(matches!(
        scope.resolve_sale_item(routed.catalog_version, &item).await,
        Err(CatalogError::RouteChanged)
    ));
    item.product_id = fixture(619);
    assert!(matches!(
        scope.resolve_sale_item(routed.catalog_version, &item).await,
        Err(CatalogError::ProductUnavailable)
    ));
    item.product_id = fixture(622);
    assert!(matches!(
        scope.resolve_sale_item(routed.catalog_version, &item).await,
        Err(CatalogError::ProductUnavailable)
    ));
    scope.commit().await.unwrap();

    let historical: (i64, Uuid, Value, Value) = sqlx::query_as(
        "SELECT unit_price, station_id, tax_snapshot, modifiers_snapshot
         FROM pos.order_lines WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
    )
    .bind(fixture(601))
    .bind(fixture(603))
    .bind(fixture(630))
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(historical.0, 37_000);
    assert_eq!(historical.1, fixture(612));
    assert_eq!(historical.2["rate_bps"], 700);
    assert_eq!(historical.3[0]["price_delta_lak"], 2_000);
}

#[tokio::test]
#[ignore = "requires disposable PostgreSQL from core04_catalog_postgres.py"]
async fn readiness_checks_every_configured_pool_and_keeps_liveness_independent() {
    use axum::{body::Body, body::to_bytes, http::Request};
    use tower::ServiceExt;

    let live = pos_infrastructure::Postgres::connect_lazy(&env::var("CORE04_RUNTIME_DSN").unwrap())
        .unwrap();
    let dead = pos_infrastructure::Postgres::connect_lazy(
        "postgresql://synthetic:synthetic@127.0.0.1:1/unavailable",
    )
    .unwrap();
    let mut ready = pos_api::Readiness::new(live.clone());
    ready.require(live.clone());
    let app = pos_api::router_with_readiness(ready);
    let ok = app
        .oneshot(
            Request::get("/v1/health/ready")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(ok.status(), StatusCode::OK);
    let body: Value =
        serde_json::from_slice(&to_bytes(ok.into_body(), 2048).await.unwrap()).unwrap();
    assert_eq!(body["data"]["status"], "ready");

    let mut partial = pos_api::Readiness::new(live);
    partial.require(dead.clone());
    partial.require(dead);
    let app = pos_api::router_with_readiness(partial);
    let not_ready = app
        .clone()
        .oneshot(
            Request::get("/v1/health/ready")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(not_ready.status(), StatusCode::SERVICE_UNAVAILABLE);
    let body: Value =
        serde_json::from_slice(&to_bytes(not_ready.into_body(), 2048).await.unwrap()).unwrap();
    assert_eq!(body["error"]["code"], "TEMPORARY_UNAVAILABLE");
    assert_eq!(body["error"]["details"], json!([]));
    assert!(!body.to_string().contains("synthetic"));
    let live = app
        .oneshot(Request::get("/v1/health/live").body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(live.status(), StatusCode::OK);
    println!(
        "PASS readiness: healthy DB and all configured role probes; any failed role pool returns redacted 503; liveness independent"
    );
}
