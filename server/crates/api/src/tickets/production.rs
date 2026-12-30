//! Versioned station administration and kitchen commands.

use axum::{
    Json, Router,
    extract::{
        Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::{get, patch, post, put},
};
use pos_application::{
    authentication::AuthError,
    tickets::production::{EmployeeStationEdit, JobAction, JobVersion, StationInput},
};
use pos_infrastructure::authorization::{StoreActor, StoreAuthorization};
use serde::Deserialize;
use uuid::Uuid;

use super::{Failure, OwnerCommand, Routes, success};
use crate::owner_auth::{SESSION_COOKIE, check_command_id, check_origin, cookie};

pub(super) fn routes() -> Router<Routes> {
    Router::new()
        .route("/v1/stations", get(stations).post(create_station))
        .route("/v1/stations/{id}", patch(update_station))
        .route("/v1/stations/{id}/members", put(assign_members))
        .route(
            "/v1/employees/{id}/stations",
            get(employee_stations).put(edit_employee_stations),
        )
        .route("/v1/stations/{id}/jobs", get(station_jobs))
        .route("/v1/jobs/{id}/{action}", post(transition_one))
        .route("/v1/jobs/batch-transition", post(transition_batch))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct JobQuery {
    after: Option<Uuid>,
    include_completed: Option<bool>,
    limit: Option<u16>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct OneJob {
    command_id: Uuid,
    expected_version: i64,
    reason: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BatchJobs {
    command_id: Uuid,
    action: JobAction,
    jobs: Vec<JobVersion>,
    reason: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateStation {
    command_id: Uuid,
    id: Uuid,
    data: StationInput,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct EditStation {
    command_id: Uuid,
    expected_version: i64,
    data: StationInput,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct AssignMembers {
    command_id: Uuid,
    expected_version: i64,
    membership_ids: Vec<Uuid>,
}

async fn stations(State(state): State<Routes>, headers: HeaderMap) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let stations = scope.list_stations().await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), stations))
}

async fn station_jobs(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    query: Result<Query<JobQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let jobs = scope
        .station_job_page(
            id,
            query.after,
            query.include_completed.unwrap_or(false),
            query.limit.unwrap_or(50),
        )
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), jobs))
}

async fn transition_one(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<(Uuid, JobAction)>, PathRejection>,
    input: Result<Json<OneJob>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path((job_id, action)) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    transition(
        &state,
        &headers,
        BatchJobs {
            command_id: input.command_id,
            action,
            jobs: vec![JobVersion {
                job_id,
                expected_version: input.expected_version,
            }],
            reason: input.reason,
        },
    )
    .await
}

async fn transition_batch(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<BatchJobs>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    transition(&state, &headers, input).await
}

async fn transition(
    state: &Routes,
    headers: &HeaderMap,
    input: BatchJobs,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(headers).await?;
    check_command_id(headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope
        .transition_jobs(
            input.command_id,
            input.action,
            input.jobs,
            input.reason.as_deref(),
            request_id,
        )
        .await?;
    commit_command(scope, owner).await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn create_station(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<CreateStation>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    save_station(
        &state,
        &headers,
        input.id,
        EditStation {
            command_id: input.command_id,
            expected_version: 0,
            data: input.data,
        },
        StatusCode::CREATED,
    )
    .await
}

async fn update_station(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<EditStation>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    if input.expected_version < 1 {
        return Err(AuthError::InvalidRequest.into());
    }
    save_station(&state, &headers, id, input, StatusCode::OK).await
}

async fn save_station(
    state: &Routes,
    headers: &HeaderMap,
    id: Uuid,
    input: EditStation,
    status: StatusCode,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(headers).await?;
    check_command_id(headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let saved = scope
        .save_station(
            input.command_id,
            id,
            input.expected_version,
            input.data,
            request_id,
        )
        .await?;
    commit_command(scope, owner).await?;
    Ok(success(status, request_id, saved))
}

async fn assign_members(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<AssignMembers>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (actor, owner) = state.command_actor(&headers).await?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let assigned = scope
        .assign_station_members(
            input.command_id,
            id,
            input.expected_version,
            input.membership_ids,
            request_id,
        )
        .await?;
    commit_command(scope, owner).await?;
    Ok(success(StatusCode::OK, request_id, assigned))
}

async fn employee_stations(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let saved = scope.list_employee_stations(id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), saved))
}
async fn edit_employee_stations(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<EmployeeStationEdit>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, true)?;
        StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?
    } else {
        state.read_actor(&headers).await?
    };
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let saved = scope.replace_employee_stations(id, input, request).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, saved))
}

async fn commit_command(
    scope: StoreAuthorization<'_>,
    owner: Option<OwnerCommand<'_>>,
) -> Result<(), Failure> {
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(())
}
