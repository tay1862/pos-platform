//! Owner-only store register management; read/write scope resolved by server identity.
use axum::{
    Json, Router,
    extract::{
        DefaultBodyLimit, Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use pos_application::{
    authentication::AuthError,
    registers::{DeviceRegisterEdit, RegisterCreate, RegisterEdit, RegisterError},
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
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

impl Routes {
    async fn actor(&self, headers: &HeaderMap, mutation: bool) -> Result<StoreActor, AuthError> {
        if let Some(access) = cookie(headers, SESSION_COOKIE)? {
            let owner = self.owner.as_ref().ok_or(AuthError::Rejected)?;
            check_origin(headers, owner, mutation)?;
            return if mutation {
                StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)
            } else {
                StoreActor::from_owner(&owner.identify(access).await?)
            };
        }
        if headers.contains_key(header::ORIGIN) {
            return Err(AuthError::Rejected);
        }
        let device = self.device.as_ref().ok_or(AuthError::Rejected)?;
        StoreActor::from_device(&device.identify(bearer(headers)?).await?)
    }
}

pub fn routes(
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
) -> Router {
    Router::new()
        .route("/v1/registers", get(list).post(create))
        .route("/v1/registers/{id}", axum::routing::patch(edit))
        .route(
            "/v1/devices/{id}/register",
            axum::routing::patch(bind_device),
        )
        .layer(DefaultBodyLimit::max(8192))
        .with_state(Routes {
            auth,
            device,
            owner,
        })
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Page {
    after: Option<Uuid>,
    limit: Option<u16>,
}

async fn list(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<Page>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.actor(&headers, false).await?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let rows = scope
        .list_registers(page.after, page.limit.unwrap_or(50))
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), rows))
}

async fn create(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<RegisterCreate>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = state.actor(&headers, true).await?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let saved = scope.create_register(input, request).await?;
    scope.commit().await?;
    Ok(success(StatusCode::CREATED, request, saved))
}

async fn edit(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<RegisterEdit>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = state.actor(&headers, true).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let saved = scope.edit_register(id, input, request).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, saved))
}

async fn bind_device(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<DeviceRegisterEdit>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = state.actor(&headers, true).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let saved = scope.bind_device_register(id, input, request).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, saved))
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

struct Failure(RegisterError);
impl From<AuthError> for Failure {
    fn from(error: AuthError) -> Self {
        Self(error.into())
    }
}
impl From<RegisterError> for Failure {
    fn from(error: RegisterError) -> Self {
        Self(error)
    }
}
impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        let (status, code, message_key) = match self.0 {
            RegisterError::Auth(AuthError::InvalidRequest) => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "register.invalid_request",
            ),
            RegisterError::Auth(AuthError::Rejected) => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.session_rejected",
            ),
            RegisterError::Auth(AuthError::Forbidden) => (
                StatusCode::FORBIDDEN,
                "PERMISSION_DENIED",
                "register.permission_denied",
            ),
            RegisterError::Auth(AuthError::ReauthenticationRequired) => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "auth.reauthentication_required",
            ),
            RegisterError::Auth(AuthError::Conflict) => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "register.command_conflict",
            ),
            RegisterError::NotFound => (
                StatusCode::NOT_FOUND,
                "RESOURCE_NOT_FOUND",
                "register.not_found",
            ),
            RegisterError::VersionConflict => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "register.version_conflict",
            ),
            RegisterError::UnresolvedCheckout => (
                StatusCode::CONFLICT,
                "PAYMENT_REVIEW_REQUIRED",
                "register.unresolved_checkout",
            ),
            RegisterError::InvalidBinding => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "register.invalid_binding",
            ),
            RegisterError::ActiveShift => (
                StatusCode::CONFLICT,
                "BUSINESS_RULE_VIOLATION",
                "register.active_shift",
            ),
            RegisterError::Auth(AuthError::Unavailable | AuthError::RateLimited { .. }) => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "register.unavailable",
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
