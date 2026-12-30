//! Owner employee membership administration. No password/PIN/user email is exposed.
use axum::{
    Json, Router,
    extract::{
        Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, patch},
};
use pos_application::{
    authentication::AuthError,
    employees::{
        EmployeeCreate, EmployeeEdit, EmployeeError, EmployeePermissionsEdit,
        EmployeeStoreAssignmentEdit,
    },
};
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, SESSION_COOKIE, Sessions, check_command_id, check_origin, cookie, success};
use crate::{ErrorData, ErrorResponse};

pub(super) fn routes() -> Router<Sessions> {
    Router::new()
        .route("/v1/employees", get(list).post(create))
        .route("/v1/employees/{id}", patch(edit))
        .route("/v1/employees/{id}/stores", get(stores))
        .route(
            "/v1/employees/{id}/stores/{store}",
            axum::routing::put(edit_store),
        )
        .route(
            "/v1/employees/{id}/permissions",
            get(permissions).put(edit_permissions),
        )
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Page {
    after: Option<Uuid>,
    limit: Option<u16>,
}
async fn list(
    State(state): State<Sessions>,
    headers: HeaderMap,
    query: Result<Query<Page>, QueryRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner
            .list_employees(access, page.after, page.limit.unwrap_or(50))
            .await?,
    ))
}
async fn create(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<EmployeeCreate>, JsonRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut response = success(
        request,
        owner.create_employee(access, input, request).await?,
    );
    *response.status_mut() = StatusCode::CREATED;
    Ok(response)
}
async fn edit(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<EmployeeEdit>, JsonRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    Ok(success(
        request,
        owner.edit_employee(access, id, input, request).await?,
    ))
}
struct EmployeeFailure(EmployeeError);
impl From<AuthError> for EmployeeFailure {
    fn from(e: AuthError) -> Self {
        Self(e.into())
    }
}
impl From<EmployeeError> for EmployeeFailure {
    fn from(e: EmployeeError) -> Self {
        Self(e)
    }
}
impl IntoResponse for EmployeeFailure {
    fn into_response(self) -> Response {
        let (status, code, message_key) = match self.0 {
            EmployeeError::Auth(auth) => return Failure::from(auth).into_response(),
            EmployeeError::NotFound => (
                StatusCode::NOT_FOUND,
                "RESOURCE_NOT_FOUND",
                "employee.not_found",
            ),
            EmployeeError::VersionConflict => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "employee.version_conflict",
            ),
            EmployeeError::MultiStore => (
                StatusCode::CONFLICT,
                "BUSINESS_RULE_VIOLATION",
                "employee.multi_store_requires_explicit_scope",
            ),
            EmployeeError::AssignmentBlocked => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "employee.assignment_blocked",
            ),
            EmployeeError::Ineligible => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "employee.ineligible_change",
            ),
        };
        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorResponse {
                error: ErrorData {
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

async fn permissions(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner.employee_permissions(access, id).await?,
    ))
}
async fn edit_permissions(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<EmployeePermissionsEdit>, JsonRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    Ok(success(
        request,
        owner
            .edit_employee_permissions(access, id, input, request)
            .await?,
    ))
}

async fn stores(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    query: Result<Query<Page>, QueryRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    Ok(success(
        Uuid::new_v4(),
        owner
            .employee_store_assignments(access, id, page.after, page.limit.unwrap_or(50))
            .await?,
    ))
}
async fn edit_store(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<(Uuid, Uuid)>, PathRejection>,
    input: Result<Json<EmployeeStoreAssignmentEdit>, JsonRejection>,
) -> Result<Response, EmployeeFailure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path((id, store)) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    Ok(success(
        request,
        owner
            .edit_employee_store_assignment(access, id, store, input, request)
            .await?,
    ))
}
