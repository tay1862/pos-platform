//! Owner business selector, before or after branch selection.
use axum::{
    Router,
    extract::{Query, State, rejection::QueryRejection},
    http::HeaderMap,
    response::Response,
    routing::get,
};
use pos_application::authentication::AuthError;
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, SESSION_COOKIE, Sessions, check_origin, cookie, success};

pub(super) fn routes() -> Router<Sessions> {
    Router::new()
        .route("/v1/tenants", get(tenants))
        .route("/v1/stores", get(stores))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TenantPage {
    after: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct StorePage {
    tenant_id: Uuid,
    after: Option<Uuid>,
    limit: Option<u16>,
}

async fn tenants(
    State(state): State<Sessions>,
    headers: HeaderMap,
    query: Result<Query<TenantPage>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner
            .owner_businesses(access, page.after, page.limit.unwrap_or(50))
            .await?,
    ))
}

async fn stores(
    State(state): State<Sessions>,
    headers: HeaderMap,
    query: Result<Query<StorePage>, QueryRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner
            .owner_business_stores(access, page.tenant_id, page.after, page.limit.unwrap_or(50))
            .await?,
    ))
}
