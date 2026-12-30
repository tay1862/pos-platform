//! Owner business selector, before or after branch selection.
use axum::{
    Json, Router,
    extract::{
        Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use pos_application::authentication::AuthError;
use pos_infrastructure::owner_auth::business::{
    BranchCreate, BusinessCreate, StoreProfileEdit, StoreProfileError, StoreSettingsEdit,
    StoreSettingsError,
};
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, SESSION_COOKIE, Sessions, check_command_id, check_origin, cookie, success};

pub(super) fn routes() -> Router<Sessions> {
    Router::new()
        .route("/v1/tenants", get(tenants).post(create))
        .route("/v1/stores", get(stores).post(create_branch))
        .route("/v1/stores/{id}", get(profile).patch(edit_profile))
        .route("/v1/settings", get(settings).patch(edit_settings))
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

async fn profile(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner.store_profile(access, id).await?,
    ))
}

struct ProfileFailure(StoreProfileError);
impl From<AuthError> for ProfileFailure {
    fn from(e: AuthError) -> Self {
        Self(e.into())
    }
}
impl From<StoreProfileError> for ProfileFailure {
    fn from(e: StoreProfileError) -> Self {
        Self(e)
    }
}
impl IntoResponse for ProfileFailure {
    fn into_response(self) -> Response {
        let (status, code, message_key) = match self.0 {
            StoreProfileError::Auth(auth) => return Failure::from(auth).into_response(),
            StoreProfileError::VersionConflict => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "store.profile_version_conflict",
            ),
            StoreProfileError::OutstandingWork => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "store.business_time_change_requires_closed_shifts",
            ),
        };
        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(crate::ErrorResponse {
                error: crate::ErrorData {
                    code,
                    message_key,
                    details: [],
                },
                request_id: Uuid::new_v4().to_string(),
            }),
        )
            .into_response()
    }
}
async fn edit_profile(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<StoreProfileEdit>, JsonRejection>,
) -> Result<Response, ProfileFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    Ok(success(
        request,
        owner.edit_store_profile(access, id, input, request).await?,
    ))
}

async fn settings(State(state): State<Sessions>, headers: HeaderMap) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    Ok(success(Uuid::new_v4(), owner.store_settings(access).await?))
}

struct SettingsFailure(StoreSettingsError);
impl From<AuthError> for SettingsFailure {
    fn from(e: AuthError) -> Self {
        Self(e.into())
    }
}
impl From<StoreSettingsError> for SettingsFailure {
    fn from(e: StoreSettingsError) -> Self {
        Self(e)
    }
}
impl IntoResponse for SettingsFailure {
    fn into_response(self) -> Response {
        match self.0 {
            StoreSettingsError::Auth(auth) => Failure::from(auth).into_response(),
            StoreSettingsError::VersionConflict => (
                StatusCode::CONFLICT,
                [(header::CACHE_CONTROL, "no-store")],
                Json(crate::ErrorResponse {
                    error: crate::ErrorData {
                        code: "VERSION_CONFLICT",
                        message_key: "store.settings_version_conflict",
                        details: [],
                    },
                    request_id: Uuid::new_v4().to_string(),
                }),
            )
                .into_response(),
        }
    }
}

async fn edit_settings(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<StoreSettingsEdit>, JsonRejection>,
) -> Result<Response, SettingsFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    Ok(success(
        request,
        owner.edit_store_settings(access, input, request).await?,
    ))
}
