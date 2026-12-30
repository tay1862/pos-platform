//! FIN-03 commands and authorized recovery use the existing ticket identity envelope.
use pos_application::finance::operations::{
    CloseShift, ManualMovement, MoveCash, OpenShift, RefundReturn,
};

use super::*;

pub(super) fn routes() -> Router<Routes> {
    Router::new()
        .route("/v1/shifts", get(list))
        .route("/v1/shifts/open", post(open))
        .route("/v1/shifts/{id}/movements", post(movement))
        .route("/v1/shifts/{id}/close", post(close))
        .route("/v1/receipts/{id}/refund", get(current_refund).post(refund))
        .route("/v1/receipts/{id}/refunds/{refund_id}", get(refund_status))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ShiftsQuery {
    register_id: Option<Uuid>,
    after: Option<Uuid>,
    limit: Option<u16>,
}

async fn list(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<ShiftsQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let result = scope
        .finance_shifts(query.register_id, query.after, query.limit.unwrap_or(50))
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn open(
    State(state): State<Routes>,
    headers: HeaderMap,
    input: Result<Json<OpenShift>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (actor, owner) = state.command_actor(&headers).await?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.open_finance_shift(input, request).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, result))
}

async fn movement(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<MoveCash>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(shift) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (actor, owner) = if matches!(input.kind, ManualMovement::Adjustment) {
        (recent_owner(&state, &headers).await?, None)
    } else {
        state.command_actor(&headers).await?
    };
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.move_finance_cash(shift, input, request).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, result))
}

async fn close(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<CloseShift>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(shift) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (actor, owner) = state.command_actor(&headers).await?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.close_finance_shift(shift, input, request).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, result))
}

async fn refund(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<RefundReturn>, JsonRejection>,
) -> Result<Response, Failure> {
    let Path(receipt) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let actor = recent_owner(&state, &headers).await?;
    check_command_id(&headers, input.command_id())?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.change_refund_return(receipt, input, request).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, result))
}

async fn current_refund(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let Path(receipt) = path.map_err(|_| AuthError::InvalidRequest)?;
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let result = scope.current_refund_return(receipt).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn refund_status(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<(Uuid, Uuid)>, PathRejection>,
) -> Result<Response, Failure> {
    let Path((receipt, refund)) = path.map_err(|_| AuthError::InvalidRequest)?;
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin_read_snapshot(actor).await?;
    let result = scope.read_refund_return(receipt, refund).await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), result))
}

async fn recent_owner(state: &Routes, headers: &HeaderMap) -> Result<StoreActor, AuthError> {
    if let Some(access) = cookie(headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(headers, owner, true)?;
        return StoreActor::from_recent_owner(owner.recent_store_owner(access).await?);
    }
    // Keep the actual device authentication error when that credential is invalid.
    state.read_actor(headers).await?;
    Err(AuthError::Forbidden)
}
