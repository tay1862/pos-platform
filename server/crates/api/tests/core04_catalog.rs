use std::env;

use axum::{
    Router,
    body::{Body, to_bytes},
    http::{Request, StatusCode, header},
};
use pos_application::{
    authentication::OpaqueToken,
    catalog::{CatalogError, SaleItem, SaleRoute, SalesCatalog},
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
    device_auth::{Activation, DeviceGrant, PgDeviceAuth},
};
use serde_json::Value;
use sqlx::PgPool;
use tower::ServiceExt;
use uuid::Uuid;

const PEPPER: [u8; 32] = [29; 32];
const PATH: &str = "/v1/catalog/snapshot";

fn fixture(number: u32) -> Uuid {
    Uuid::parse_str(&format!("00000000-0000-4000-8000-{number:012}")).unwrap()
}

async fn activate(admin: &PgPool, auth: &PgDeviceAuth, store: Uuid, member: Uuid) -> DeviceGrant {
    let code = OpaqueToken::generate().unwrap();
    sqlx::query(
        "INSERT INTO pos.activation_codes
            (tenant_id,store_id,id,membership_id,token_hash,expires_at)
         VALUES ($1,$2,$3,$4,$5,now() + INTERVAL '15 minutes')",
    )
    .bind(fixture(601))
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
    let first = activate(&admin, &device, fixture(603), fixture(607)).await;
    let second = activate(&admin, &device, fixture(604), fixture(607)).await;
    let kitchen = activate(&admin, &device, fixture(603), fixture(609)).await;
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
    assert_eq!(line.unit_price_lak, 37_000);
    assert_eq!(line.quantity, 2);
    assert_eq!(line.modifiers[0].option.price_delta_lak, 2_000);
    assert_eq!(line.tax_profile.as_ref().unwrap().rate_bps, 700);
    assert_eq!(line.tax_profile.as_ref().unwrap().version, 1);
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
