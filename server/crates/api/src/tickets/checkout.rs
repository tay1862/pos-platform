//! FIN-02 routes reuse the ticket scope, Origin checks and command envelope.
use pos_application::tickets::checkout::{
    CancelCheckout, CheckoutChange, CommitCheckout, CreateCheckout, ReviewCheckout,
};
use serde::de::DeserializeOwned;

use super::*;

pub(super) fn routes() -> Router<Routes> {
    Router::new()
        .route("/v1/tickets/{id}/checkout", post(create))
        .route("/v1/checkouts/{id}", get(read))
        .route("/v1/checkouts/{id}/cancel", post(change::<CancelCheckout>))
        .route("/v1/checkouts/{id}/review", post(change::<ReviewCheckout>))
        .route("/v1/checkouts/{id}/commit", post(change::<CommitCheckout>))
        .route("/v1/receipts", get(receipt_list))
        .route("/v1/receipts/{id}", get(receipt))
}

async fn create(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<CreateCheckout>, JsonRejection>,
) -> Result<Response, Failure> {
    let (actor, owner) = state.command_actor(&headers).await?;
    let Path(ticket) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let view = scope.create_checkout(ticket, input, request).await?;
    let _guard = match owner {
        Some(owner) => Some(owner.lock().await?),
        None => None,
    };
    scope.commit().await?;
    Ok(success(StatusCode::OK, request, view))
}

async fn change<T: DeserializeOwned + Into<CheckoutChange> + Send>(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    input: Result<Json<T>, JsonRejection>,
) -> Result<Response, Failure> {
    let actor = if let Some(access) = cookie(&headers, SESSION_COOKIE)? {
        let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
        check_origin(&headers, owner, true)?;
        StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?
    } else {
        state.read_actor(&headers).await?
    };
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let change: CheckoutChange = input.into();
    check_command_id(&headers, change.identity().0)?;
    let request = Uuid::new_v4();
    let mut scope = state.auth.begin(actor).await?;
    let result = scope.change_checkout(id, change, request).await?;
    scope.commit().await?;
    if result.transfer_reference_conflict {
        return Err(TicketError::PaymentReviewRequired.into());
    }
    Ok(success(StatusCode::OK, request, result.view))
}

async fn read(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    Ok(success(
        StatusCode::OK,
        Uuid::new_v4(),
        scope.get_checkout(id).await?,
    ))
}

async fn receipt(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    Ok(success(
        StatusCode::OK,
        Uuid::new_v4(),
        scope.checkout_receipt(id).await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ReceiptQuery {
    after: Option<Uuid>,
    limit: Option<u16>,
}
async fn receipt_list(
    State(state): State<Routes>,
    headers: HeaderMap,
    query: Result<Query<ReceiptQuery>, QueryRejection>,
) -> Result<Response, Failure> {
    let actor = state.read_actor(&headers).await?;
    let Query(page) = query.map_err(|_| AuthError::InvalidRequest)?;
    let mut scope = state.auth.begin(actor).await?;
    let items = scope
        .list_receipts(page.after, page.limit.unwrap_or(50))
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, Uuid::new_v4(), items))
}
