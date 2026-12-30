//! Owner business selector, before or after branch selection.
use axum::{
    Json, Router,
    extract::{
        Query, State,
        rejection::{JsonRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::get,
};
use pos_application::authentication::AuthError;
use pos_infrastructure::owner_auth::business::{BranchCreate, BusinessCreate};
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, SESSION_COOKIE, Sessions, check_command_id, check_origin, cookie, success};

pub(super) fn routes() -> Router<Sessions> {
    Router::new()
        .route("/v1/tenants", get(tenants).post(create))
        .route("/v1/stores", get(stores).post(create_branch))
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

async fn create(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<BusinessCreate>, JsonRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let result = owner.create_owner_business(access, input, request).await?;
    let mut response = success(request, result);
    *response.status_mut() = StatusCode::CREATED;
    Ok(response)
}

async fn create_branch(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<BranchCreate>, JsonRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let result = owner.create_owner_branch(access, input, request).await?;
    let mut response = success(request, result);
    *response.status_mut() = StatusCode::CREATED;
    Ok(response)
}
