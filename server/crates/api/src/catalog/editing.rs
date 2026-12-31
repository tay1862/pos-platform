//! Catalog management routes and their versioned inputs.

use axum::{
    Json, Router,
    extract::{
        DefaultBodyLimit, Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post, put},
};
use pos_application::{
    authentication::AuthError,
    catalog::editing::{
        AvailabilityInput, BranchPrice, BulkProductUpdate, CatalogChange, CategoryInput,
        ModifierGroupInput, ProductInput, ProductListQuery, RouteInput, RouteTarget, TaxInput,
    },
};
use pos_infrastructure::authorization::catalog::inspection::CatalogResource;
use serde::{Deserialize, de::DeserializeOwned};
use uuid::Uuid;

use super::{Failure, Routes, success};
use crate::owner_auth::check_command_id;

pub(super) fn routes() -> Router<Routes> {
    Router::new()
        .route(
            "/v1/categories",
            get(list::<CategoryInput>).post(create::<CategoryInput>),
        )
        .route(
            "/v1/categories/{id}",
            get(detail::<CategoryInput>).patch(edit::<CategoryInput>),
        )
        .route(
            "/v1/products",
            get(list_products).post(create::<ProductInput>),
        )
        .route("/v1/products/bulk-update", post(bulk_update))
        .route(
            "/v1/products/{id}",
            get(detail::<ProductInput>).patch(edit::<ProductInput>),
        )
        .route(
            "/v1/products/{id}/availability",
            put(branch::<AvailabilityInput>),
        )
        .route("/v1/products/{id}/store-price", put(branch::<BranchPrice>))
        .route(
            "/v1/modifier-groups",
            get(list::<ModifierGroupInput>).post(create::<ModifierGroupInput>),
        )
        .route(
            "/v1/modifier-groups/{id}",
            get(detail::<ModifierGroupInput>).patch(edit::<ModifierGroupInput>),
        )
        .route(
            "/v1/tax-profiles",
            get(list::<TaxInput>).post(create::<TaxInput>),
        )
        .route(
            "/v1/tax-profiles/{id}",
            get(detail::<TaxInput>).patch(edit::<TaxInput>),
        )
        .route("/v1/station-routes", get(read_routes).put(save_route))
        .layer(DefaultBodyLimit::max(65_536))
}

trait Draft: DeserializeOwned + Send {
    fn change(self) -> CatalogChange;
}

trait ManagedDraft: Draft {
    const RESOURCE: CatalogResource;
}

macro_rules! managed_draft {
    ($kind:ty, $change:ident, $resource:ident) => {
        impl Draft for $kind {
            fn change(self) -> CatalogChange {
                CatalogChange::$change(self)
            }
        }
        impl ManagedDraft for $kind {
            const RESOURCE: CatalogResource = CatalogResource::$resource;
        }
    };
}

managed_draft!(CategoryInput, Category, Category);
managed_draft!(ProductInput, Product, Product);
managed_draft!(ModifierGroupInput, ModifierGroup, ModifierGroup);
managed_draft!(TaxInput, Tax, Tax);

impl Draft for BranchPrice {
    fn change(self) -> CatalogChange {
        CatalogChange::BranchPrice(self)
    }
}

impl Draft for AvailabilityInput {
    fn change(self) -> CatalogChange {
        CatalogChange::Availability(self)
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Create<T> {
    command_id: Uuid,
    id: Uuid,
    data: T,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Edit<T> {
    command_id: Uuid,
    expected_version: i64,
    data: T,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PageQuery {
    after: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RouteCommand {
    command_id: Uuid,
    target_id: Uuid,
    expected_version: i64,
    target: RouteTarget,
    route: RouteInput,
}

async fn list<T: ManagedDraft>(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<PageQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let result = scope
        .catalog_resources(T::RESOURCE, query.after, query.limit.unwrap_or(25))
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn list_products(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<ProductListQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.catalog_product_page(&query).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn detail<T: ManagedDraft>(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.catalog_resource(T::RESOURCE, id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn create<T: ManagedDraft>(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<Create<T>>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    save(
        &state,
        &headers,
        input.command_id,
        input.id,
        0,
        input.data.change(),
        StatusCode::CREATED,
    )
    .await
}

async fn edit<T: ManagedDraft>(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<Edit<T>>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    if input.expected_version < 1 {
        return Err(AuthError::InvalidRequest.into());
    }
    save(
        &state,
        &headers,
        input.command_id,
        id,
        input.expected_version,
        input.data.change(),
        StatusCode::OK,
    )
    .await
}

async fn branch<T: Draft>(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<Edit<T>>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    save(
        &state,
        &headers,
        input.command_id,
        id,
        input.expected_version,
        input.data.change(),
        StatusCode::OK,
    )
    .await
}

async fn read_routes(State(state): State<Routes>, headers: HeaderMap) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.catalog_routes().await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn save_route(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<RouteCommand>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    save(
        &state,
        &headers,
        input.command_id,
        input.target_id,
        input.expected_version,
        CatalogChange::Route {
            target: input.target,
            route: input.route,
        },
        StatusCode::OK,
    )
    .await
}

async fn save(
    state: &Routes,
    headers: &HeaderMap,
    command: Uuid,
    id: Uuid,
    expected: i64,
    change: CatalogChange,
    status: StatusCode,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(headers).await?;
    check_command_id(headers, command)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let stored = scope
        .save_catalog_resource(command, id, expected, change, request_id)
        .await?;
    let guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    drop(guard);
    Ok(success(status, request_id, stored))
}

async fn bulk_update(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<BulkProductUpdate>, JsonRejection>,
) -> Result<Response, Failure> {
    use pos_infrastructure::authorization::catalog::editing::BulkProductOutcome;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (actor, owner) = state.command_actor(&headers).await?;
    let owner = owner.ok_or(AuthError::Forbidden)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    match scope.bulk_update_products(input, request).await? {
        BulkProductOutcome::Applied(items) => {
            let guard = owner.lock().await?;
            scope.commit().await?;
            drop(guard);
            Ok(success(StatusCode::OK, request, items))
        }
        BulkProductOutcome::Rejected(issues) => {
            // No command result or edit commits on a rejected batch.
            let guard = owner.lock().await?;
            drop(scope);
            drop(guard);
            #[derive(serde::Serialize)]
            struct ErrorEnvelope {
                request_id: Uuid,
                error: BulkError,
            }
            #[derive(serde::Serialize)]
            struct BulkError {
                code: &'static str,
                message_key: &'static str,
                details: Vec<pos_infrastructure::authorization::catalog::editing::BulkProductIssue>,
            }
            Ok((
                StatusCode::CONFLICT,
                [(axum::http::header::CACHE_CONTROL, "no-store")],
                Json(ErrorEnvelope {
                    request_id: request,
                    error: BulkError {
                        code: "VERSION_CONFLICT",
                        message_key: "catalog.bulk_rejected",
                        details: issues,
                    },
                }),
            )
                .into_response())
        }
    }
}
