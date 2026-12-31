//! Owner-only selected-store management metadata routes, without mutation.
use axum::{
    Router,
    extract::{
        Path, Query, State,
        rejection::{PathRejection, QueryRejection},
    },
    http::HeaderMap,
    response::Response,
    routing::get,
};
use pos_application::authentication::AuthError;
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
    owner_auth::PgOwnerAuth,
};
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, SESSION_COOKIE, check_origin, cookie, success};

#[derive(Clone)]
struct Routes {
    authorization: PgAuthorization,
    owner: Option<PgOwnerAuth>,
}

pub(super) fn routes(authorization: PgAuthorization, owner: Option<PgOwnerAuth>) -> Router {
    Router::new()
        .route("/v1/modules", get(list))
        .route("/v1/modules/catalog-policy", get(catalog_policy))
        .route("/v1/audit-events", get(audit_list))
        .route("/v1/audit-events/{id}", get(audit_detail))
        .with_state(Routes {
            authorization,
            owner,
        })
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Page {
    after: Option<String>,
    limit: Option<u16>,
}

async fn list(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<Page>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    let actor = StoreActor::from_owner(&owner.identify(access).await?)?;
    let mut scope = state.authorization.begin(actor).await?;
    let rows = scope
        .list_modules(page.after, page.limit.unwrap_or(50))
        .await?;
    scope.commit().await?;
    Ok(success(Uuid::new_v4(), rows))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct AuditQuery {
    after: Option<Uuid>,
    limit: Option<u16>,
}

async fn audit_list(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<AuditQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    let actor = StoreActor::from_owner(&owner.identify(access).await?)?;
    let mut scope = state.authorization.begin(actor).await?;
    let rows = scope
        .list_audit_events(page.after, page.limit.unwrap_or(50))
        .await?;
    scope.commit().await?;
    Ok(success(Uuid::new_v4(), rows))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NoQuery {}

async fn audit_detail(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    query: Result<Query<NoQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    query.map_err(|_| AuthError::InvalidRequest)?;
    let actor = StoreActor::from_owner(&owner.identify(access).await?)?;
    let mut scope = state.authorization.begin(actor).await?;
    let detail = scope.audit_event_detail(id).await?;
    scope.commit().await?;
    Ok(success(Uuid::new_v4(), detail))
}

async fn catalog_policy(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<NoQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    query.map_err(|_| AuthError::InvalidRequest)?;
    let actor = StoreActor::from_owner(&owner.identify(access).await?)?;
    let mut scope = state.authorization.begin(actor).await?;
    let policy = scope.catalog_policy().await?;
    scope.commit().await?;
    Ok(success(Uuid::new_v4(), policy))
}
