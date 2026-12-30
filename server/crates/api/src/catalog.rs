//! HTTP entry point for the selected branch's sales catalog.

use std::sync::Arc;

use axum::{
    Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use pos_application::{authentication::AuthError, catalog::CatalogError};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
    device_auth::PgDeviceAuth,
    owner_auth::{OwnerIdentity, OwnerStoreGuard, PgOwnerAuth},
    product_media_storage::ProductMediaBackend,
};
use serde::Serialize;
use uuid::Uuid;

use crate::{
    ErrorData, ErrorResponse,
    device_auth::bearer,
    owner_auth::{SESSION_COOKIE, check_origin, cookie},
};

mod editing;
mod media;

#[derive(Clone)]
struct Routes {
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
    media: Option<Arc<dyn ProductMediaBackend>>,
    media_slots: Arc<tokio::sync::Semaphore>,
}

struct OwnerCommand<'a> {
    auth: &'a PgOwnerAuth,
    access: &'a str,
    identity: OwnerIdentity,
}

impl OwnerCommand<'_> {
    async fn lock(self) -> Result<OwnerStoreGuard, AuthError> {
        self.auth
            .lock_store_scope(self.access, &self.identity)
            .await
    }
}

pub fn routes(
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
) -> Router {
    routes_with_media(auth, device, owner, None)
}

pub fn routes_with_media(
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
    media: Option<Arc<dyn ProductMediaBackend>>,
) -> Router {
    Router::new()
        .route("/v1/catalog/snapshot", get(snapshot))
        .merge(editing::routes())
        .merge(media::routes())
        .with_state(Routes {
            auth,
            device,
            owner,
            media,
            media_slots: Arc::new(tokio::sync::Semaphore::new(2)),
        })
}

impl Routes {
    async fn read_actor(&self, headers: &HeaderMap) -> Result<StoreActor, AuthError> {
        if let Some(access) = cookie(headers, SESSION_COOKIE)? {
            let owner = self.owner.as_ref().ok_or(AuthError::Rejected)?;
            check_origin(headers, owner, false)?;
            return StoreActor::from_owner(&owner.identify(access).await?);
        }
        if headers.contains_key(header::ORIGIN) {
            return Err(AuthError::Rejected);
        }
        let device = self.device.as_ref().ok_or(AuthError::Rejected)?;
        StoreActor::from_device(&device.identify(bearer(headers)?).await?)
    }

    async fn command_actor<'a>(
        &'a self,
        headers: &'a HeaderMap,
    ) -> Result<(StoreActor, Option<OwnerCommand<'a>>), AuthError> {
        if let Some(access) = cookie(headers, SESSION_COOKIE)? {
            let owner = self.owner.as_ref().ok_or(AuthError::Rejected)?;
            check_origin(headers, owner, true)?;
            let identity = owner.identify(access).await?;
            let actor = StoreActor::from_owner(&identity)?;
            return Ok((
                actor,
                Some(OwnerCommand {
                    auth: owner,
                    access,
                    identity,
                }),
            ));
        }
        Ok((self.read_actor(headers).await?, None))
    }
}

async fn snapshot(State(state): State<Routes>, headers: HeaderMap) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin(actor).await?;
    let catalog = scope.sales_catalog().await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), catalog))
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

struct Failure(CatalogError);

impl From<AuthError> for Failure {
    fn from(error: AuthError) -> Self {
        Self(error.into())
    }
}

impl From<CatalogError> for Failure {
    fn from(error: CatalogError) -> Self {
        Self(error)
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        use CatalogError::*;
        let (status, code, message_key) = match self.0 {
            Auth(AuthError::InvalidRequest) => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "catalog.invalid_request",
            ),
            Auth(AuthError::Rejected) => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.session_rejected",
            ),
            Auth(AuthError::Forbidden) => (
                StatusCode::FORBIDDEN,
                "PERMISSION_DENIED",
                "catalog.permission_denied",
            ),
            Auth(AuthError::ReauthenticationRequired) => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "catalog.reauthentication_required",
            ),
            Auth(AuthError::Conflict) => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "catalog.command_conflict",
            ),
            NotFound => (
                StatusCode::NOT_FOUND,
                "RESOURCE_NOT_FOUND",
                "catalog.not_found",
            ),
            VersionConflict => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "catalog.version_conflict",
            ),
            PriceChanged => (
                StatusCode::CONFLICT,
                "PRICE_CHANGED",
                "catalog.price_changed",
            ),
            RouteChanged => (
                StatusCode::CONFLICT,
                "ROUTE_CHANGED",
                "catalog.route_changed",
            ),
            ProductUnavailable => (
                StatusCode::CONFLICT,
                "PRODUCT_UNAVAILABLE",
                "catalog.product_unavailable",
            ),
            ModifierSelectionInvalid => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "catalog.modifier_selection",
            ),
            CatalogRuleViolation => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "catalog.business_rule",
            ),
            Auth(AuthError::Unavailable | AuthError::RateLimited { .. }) => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "catalog.unavailable",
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
