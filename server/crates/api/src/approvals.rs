//! HTTP routes for exact cancellation requests and Owner decisions.

use axum::{
    Json, Router,
    extract::{
        DefaultBodyLimit, Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use pos_application::{
    approval::{Cancellation, ExactCancellation, OwnerDecision},
    authentication::AuthError,
};
use pos_infrastructure::{
    authorization::{
        PgAuthorization, StoreActor,
        approvals::{ApprovalError, ApprovalView},
    },
    device_auth::PgDeviceAuth,
    owner_auth::PgOwnerAuth,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    ErrorData, ErrorResponse,
    device_auth::bearer,
    owner_auth::{SESSION_COOKIE, check_command_id, check_origin, cookie},
};

#[derive(Clone)]
struct Routes {
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
}

pub fn routes(
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
) -> Router {
    Router::new()
        .route("/v1/approvals", get(list).post(request))
        .route("/v1/approvals/{id}/decision", post(decide))
        .layer(DefaultBodyLimit::max(16_384))
        .with_state(Routes {
            auth,
            device,
            owner,
        })
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ApprovalQuery {
    after: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RequestApproval {
    command_id: Uuid,
    operation: Cancellation,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DecideApproval {
    command_id: Uuid,
    payload_hash: String,
    decision: OwnerDecision,
}

#[derive(Serialize)]
struct Page {
    approvals: Vec<ApprovalView>,
    next: Option<Uuid>,
}

#[derive(Serialize)]
struct ApprovalReceipt {
    approval_id: Uuid,
}

#[derive(Serialize)]
struct Envelope<T> {
    data: T,
    request_id: Uuid,
}

fn success<T: Serialize>(status: StatusCode, request_id: Uuid, data: T) -> Response {
    (
        status,
        [(header::CACHE_CONTROL, "no-store")],
        Json(Envelope { data, request_id }),
    )
        .into_response()
}

async fn native_actor(state: &Routes, headers: &HeaderMap) -> Result<StoreActor, Failure> {
    if headers.contains_key(header::ORIGIN) || cookie(headers, SESSION_COOKIE)?.is_some() {
        return Err(AuthError::Rejected.into());
    }
    let auth = state.device.as_ref().ok_or(AuthError::Rejected)?;
    let identity = auth.identify(bearer(headers)?).await?;
    Ok(StoreActor::from_device(&identity)?)
}

async fn list(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Query<ApprovalQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, false)?;
        StoreActor::from_owner(&owner.identify(access).await?)?
    } else {
        native_actor(&state, &headers).await?
    };
    let Query(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let limit = input.limit.unwrap_or(20);
    let mut scope = state.auth.begin(actor).await?;
    let mut approvals = scope.list_approvals(input.after, limit).await?;
    let next = approval_page(&mut approvals, usize::from(limit));
    scope.commit().await?;
    Ok(success(
        StatusCode::OK,
        Uuid::new_v4(),
        Page { approvals, next },
    ))
}

fn approval_page(approvals: &mut Vec<ApprovalView>, limit: usize) -> Option<Uuid> {
    if approvals.len() <= limit {
        return None;
    }
    approvals.truncate(limit);
    approvals.last().map(|item| item.approval_id)
}

async fn request(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<RequestApproval>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = native_actor(&state, &headers).await?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let operation = ExactCancellation::new(input.operation)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let approval_id = scope
        .request_cancellation_approval(input.command_id, &operation, request)
        .await?;
    scope.commit().await?;
    Ok(success(
        StatusCode::CREATED,
        request,
        ApprovalReceipt { approval_id },
    ))
}

async fn decide(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<DecideApproval>, JsonRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
    check_origin(&headers, owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let identity = owner.recent_store_owner(access).await?;
    let actor = StoreActor::from_recent_owner(&identity)?;
    let Path(approval_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    scope
        .decide_cancellation_approval(
            approval_id,
            input.command_id,
            &input.payload_hash,
            input.decision,
            request,
        )
        .await?;
    scope.commit().await?;
    Ok(success(
        StatusCode::OK,
        request,
        ApprovalReceipt { approval_id },
    ))
}

struct Failure(ApprovalError);

impl From<ApprovalError> for Failure {
    fn from(value: ApprovalError) -> Self {
        Self(value)
    }
}

impl From<AuthError> for Failure {
    fn from(value: AuthError) -> Self {
        Self(value.into())
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        let (status, code, message_key) = match self.0 {
            ApprovalError::Auth(AuthError::InvalidRequest) => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "approval.invalid_request",
            ),
            ApprovalError::Auth(AuthError::Rejected) => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.session_rejected",
            ),
            ApprovalError::Auth(AuthError::Forbidden) => (
                StatusCode::FORBIDDEN,
                "PERMISSION_DENIED",
                "approval.permission_denied",
            ),
            ApprovalError::Auth(AuthError::ReauthenticationRequired) => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "approval.reauthentication_required",
            ),
            ApprovalError::Auth(AuthError::Conflict) => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "approval.command_conflict",
            ),
            ApprovalError::NotFound => (
                StatusCode::NOT_FOUND,
                "RESOURCE_NOT_FOUND",
                "approval.resource_not_found",
            ),
            ApprovalError::VersionConflict => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "approval.target_changed",
            ),
            ApprovalError::ApprovalUnavailable => (
                StatusCode::CONFLICT,
                "APPROVAL_EXPIRED",
                "approval.no_longer_available",
            ),
            ApprovalError::Auth(AuthError::Unavailable | AuthError::RateLimited { .. }) => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "approval.unavailable",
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
