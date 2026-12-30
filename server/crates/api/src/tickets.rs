//! HTTP entry points for named tickets, order rounds, rename, and presets (OPS-01).

use axum::{
    Json, Router,
    extract::{
        DefaultBodyLimit, Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, patch, post},
};
use pos_application::{
    authentication::AuthError,
    catalog::CatalogError,
    tickets::{
        AppendRoundInput, BillRequestInput, CancelUnitsInput, CreatePresetInput, CreateTicketInput,
        DuplicateTicketConflict, MergeTicketsInput, RenameTicketInput, SplitTicketInput,
        TicketError, TicketStatusFilter, UpdatePresetInput, VoidTicketInput,
    },
};
use pos_infrastructure::{
    authorization::{PgAuthorization, StoreActor},
    device_auth::PgDeviceAuth,
    owner_auth::{OwnerIdentity, OwnerStoreGuard, PgOwnerAuth},
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    device_auth::bearer,
    owner_auth::{SESSION_COOKIE, check_command_id, check_origin, cookie},
};

mod checkout;
mod finance;
mod production;

#[derive(Clone)]
struct Routes {
    auth: PgAuthorization,
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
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
    Router::new()
        .route("/v1/tickets", get(list_tickets).post(create_ticket))
        .route("/v1/tickets/merge", post(merge_tickets))
        .route("/v1/tickets/{id}/split", post(split_ticket))
        .route("/v1/tickets/{id}", get(get_ticket))
        .route("/v1/tickets/{id}/rounds", post(append_round))
        .route("/v1/tickets/{id}/rename", post(rename_ticket))
        .route("/v1/tickets/{id}/bill-request", post(request_bill))
        .route("/v1/tickets/{id}/void", post(void_ticket))
        .route("/v1/tickets/{id}/cancel-units", post(cancel_units))
        .route(
            "/v1/ticket-name-presets",
            get(list_presets).post(create_preset),
        )
        .route("/v1/ticket-name-presets/{id}", patch(update_preset))
        .merge(checkout::routes())
        .merge(finance::routes())
        .merge(production::routes())
        .layer(DefaultBodyLimit::max(65_536))
        .with_state(Routes {
            auth,
            device,
            owner,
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

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TicketListQuery {
    status: Option<TicketStatusFilter>,
    query: Option<String>,
    after: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PresetListQuery {
    include_inactive: Option<bool>,
}

async fn list_tickets(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<TicketListQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let page = scope
        .list_tickets(
            query.status.unwrap_or_default(),
            query.query.as_deref(),
            query.after,
            query.limit.unwrap_or(50),
        )
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), page))
}

async fn get_ticket(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let detail = scope.get_ticket(ticket_id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), detail))
}

async fn create_ticket(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<CreateTicketInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.create_ticket(input, request_id).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::CREATED, request_id, receipt))
}

async fn append_round(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<AppendRoundInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope
        .append_ticket_round(ticket_id, input, request_id)
        .await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn rename_ticket(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<RenameTicketInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.rename_ticket(ticket_id, input, request_id).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn request_bill(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<BillRequestInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.request_bill(ticket_id, input, request_id).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn merge_tickets(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<MergeTicketsInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.merge_tickets(input, request_id).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn split_ticket(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<SplitTicketInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, true)?;
        StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?
    } else {
        state.read_actor(&headers).await?;
        return Err(AuthError::Forbidden.into());
    };
    let Path(ticket) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.split_ticket(ticket, input, request_id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn cancel_units(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<CancelUnitsInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, true)?;
        StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?
    } else {
        state.read_actor(&headers).await?
    };
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.cancel_units(ticket_id, input, request_id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn void_ticket(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<VoidTicketInput>, JsonRejection>,
) -> Result<Response, Failure> {
    // Native Staff and Kitchen have no authority for a full void.
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, true)?;
        StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?
    } else {
        state.read_actor(&headers).await?;
        return Err(AuthError::Forbidden.into());
    };
    let Path(ticket_id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let receipt = scope.void_ticket(ticket_id, input, request_id).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, receipt))
}

async fn list_presets(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<PresetListQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let presets = scope
        .list_ticket_name_presets(query.include_inactive.unwrap_or(false))
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), presets))
}

async fn create_preset(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<CreatePresetInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let preset = scope.create_ticket_name_preset(input, request_id).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::CREATED, request_id, preset))
}

async fn update_preset(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<UpdatePresetInput>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request_id = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let preset = scope
        .update_ticket_name_preset(id, input, request_id)
        .await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, preset))
}

#[derive(Serialize)]
struct Envelope<T> {
    data: T,
    request_id: Uuid,
}

#[derive(Serialize)]
struct TicketErrorResponse {
    error: TicketErrorData,
    request_id: String,
}

#[derive(Serialize)]
struct TicketErrorData {
    code: &'static str,
    message_key: &'static str,
    details: Vec<DuplicateTicketConflict>,
}

fn success<T: Serialize>(status: StatusCode, request_id: Uuid, data: T) -> Response {
    (
        status,
        [(header::CACHE_CONTROL, "no-store")],
        Json(Envelope { data, request_id }),
    )
        .into_response()
}

struct Failure(TicketError);

impl From<AuthError> for Failure {
    fn from(error: AuthError) -> Self {
        Self(error.into())
    }
}

impl From<TicketError> for Failure {
    fn from(error: TicketError) -> Self {
        Self(error)
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        use TicketError::*;
        let mut details = Vec::new();
        let (status, code, message_key) = match self.0 {
            Auth(AuthError::InvalidRequest) => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "tickets.invalid_request",
            ),
            Auth(AuthError::Rejected) => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.session_rejected",
            ),
            Auth(AuthError::Forbidden) => (
                StatusCode::FORBIDDEN,
                "PERMISSION_DENIED",
                "tickets.permission_denied",
            ),
            Auth(AuthError::ReauthenticationRequired) => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "tickets.reauthentication_required",
            ),
            Auth(AuthError::Conflict) => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "tickets.command_conflict",
            ),
            NotFound | Catalog(CatalogError::NotFound) => (
                StatusCode::NOT_FOUND,
                "RESOURCE_NOT_FOUND",
                "tickets.not_found",
            ),
            VersionConflict | Catalog(CatalogError::VersionConflict) => (
                StatusCode::CONFLICT,
                "VERSION_CONFLICT",
                "tickets.version_conflict",
            ),
            TicketLocked => (StatusCode::CONFLICT, "TICKET_LOCKED", "tickets.locked"),
            PaymentReviewRequired => (
                StatusCode::CONFLICT,
                "PAYMENT_REVIEW_REQUIRED",
                "checkout.review_required",
            ),
            ApprovalUnavailable => (
                StatusCode::CONFLICT,
                "APPROVAL_EXPIRED",
                "approval.no_longer_available",
            ),
            StationDenied => (
                StatusCode::FORBIDDEN,
                "STATION_DENIED",
                "production.station_denied",
            ),
            DuplicateTicketName(conflict) => {
                if let Some(conflict) = conflict {
                    details.push(conflict);
                }
                (
                    StatusCode::CONFLICT,
                    "DUPLICATE_TICKET_NAME",
                    "tickets.duplicate_name",
                )
            }
            Catalog(CatalogError::PriceChanged) => (
                StatusCode::CONFLICT,
                "PRICE_CHANGED",
                "catalog.price_changed",
            ),
            Catalog(CatalogError::RouteChanged) => (
                StatusCode::CONFLICT,
                "ROUTE_CHANGED",
                "catalog.route_changed",
            ),
            Catalog(CatalogError::ProductUnavailable) => (
                StatusCode::CONFLICT,
                "PRODUCT_UNAVAILABLE",
                "catalog.product_unavailable",
            ),
            BusinessRuleViolation
            | Catalog(
                CatalogError::ModifierSelectionInvalid | CatalogError::CatalogRuleViolation,
            ) => (
                StatusCode::UNPROCESSABLE_ENTITY,
                "BUSINESS_RULE_VIOLATION",
                "tickets.business_rule",
            ),
            Auth(AuthError::Unavailable | AuthError::RateLimited { .. })
            | Catalog(CatalogError::Auth(_)) => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "tickets.unavailable",
            ),
        };
        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(TicketErrorResponse {
                error: TicketErrorData {
                    code,
                    message_key,
                    details,
                },
                request_id: Uuid::new_v4().to_string(),
            }),
        )
            .into_response()
    }
}
