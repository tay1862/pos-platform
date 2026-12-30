//! Product media endpoints. The server resolves scope, keys and immutable
//! storage; clients never submit storage paths or credentials.
use super::{Failure, Routes, success};
use crate::owner_auth::{SESSION_COOKIE, check_command_id, check_origin, cookie};
use axum::{
    Router,
    body::to_bytes,
    extract::{
        Path, Query, Request, State,
        rejection::{PathRejection, QueryRejection},
    },
    http::{HeaderMap, StatusCode, header},
    response::Response,
    routing::get,
};
use pos_application::{authentication::AuthError, catalog::CatalogError};
use pos_infrastructure::{
    authorization::StoreActor,
    product_media::{MAX_PRODUCT_IMAGE_BYTES, prepare_product_image, product_image_identity},
    product_media_storage::MediaStorageError,
};
use serde::{Deserialize, Serialize};
use std::time::Duration;
use uuid::Uuid;

pub(super) fn routes() -> Router<Routes> {
    Router::new().route("/v1/products/{id}/image", get(thumbnail).post(upload))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Upload {
    command_id: Uuid,
    expected_version: i64,
}

#[derive(Serialize)]
struct Thumbnail {
    image_key: String,
    url: String,
    expires_in: u32,
}

fn storage_failure(error: MediaStorageError) -> Failure {
    match error {
        MediaStorageError::Conflict => AuthError::Conflict.into(),
        MediaStorageError::InvalidMedia => CatalogError::CatalogRuleViolation.into(),
        _ => AuthError::Unavailable.into(),
    }
}

// A cancelled request cannot interrupt an already-running blocking decode.
// Transfer the owned permit into the work and return it with the result, so
// cancellation does not free capacity until the worker has actually stopped.
async fn blocking_with_slot<T: Send + 'static>(
    slot: tokio::sync::OwnedSemaphorePermit,
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<(tokio::sync::OwnedSemaphorePermit, T), tokio::task::JoinError> {
    tokio::task::spawn_blocking(move || {
        let result = work();
        (slot, result)
    })
    .await
}

async fn upload(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
    query: Result<Query<Upload>, QueryRejection>,
    request: Request,
) -> Result<Response, Failure> {
    let owner = state.owner.as_ref().ok_or(AuthError::Rejected)?;
    check_origin(&headers, owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(product) = path.map_err(|_| AuthError::InvalidRequest)?;
    let Query(input) = query.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let mime = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .ok_or(AuthError::InvalidRequest)?;
    if !matches!(mime, "image/jpeg" | "image/png") {
        return Err(AuthError::InvalidRequest.into());
    }
    let actor = StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?;
    let mut scope = state.auth.begin(actor).await?;
    let key = scope
        .media_upload_key(product, input.command_id, input.expected_version)
        .await?;
    scope.commit().await?;
    // Bound simultaneous authorized bodies, decoding and external writes.
    let slot = state
        .media_slots
        .clone()
        .try_acquire_owned()
        .map_err(|_| AuthError::RateLimited { retry_seconds: 2 })?;
    let bytes = tokio::time::timeout(
        Duration::from_secs(15),
        to_bytes(request.into_body(), MAX_PRODUCT_IMAGE_BYTES),
    )
    .await
    .map_err(|_| AuthError::InvalidRequest)?
    .map_err(|_| AuthError::InvalidRequest)?;
    let (slot, (bytes, identity)) = blocking_with_slot(slot, move || {
        let identity = product_image_identity(&bytes);
        (bytes, identity)
    })
    .await
    .map_err(|_| AuthError::Unavailable)?;
    let (source_digest, actual_mime) = identity.map_err(|_| CatalogError::CatalogRuleViolation)?;
    if actual_mime != mime {
        return Err(CatalogError::CatalogRuleViolation.into());
    }
    // Resolve a current exact command receipt and recheck the prospective
    // entitlement before any provider I/O. A committed replay returns its
    // immutable result even without provider configuration.
    let actor = StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?;
    let mut scope = state.auth.begin(actor).await?;
    let recovered = scope
        .recover_product_media(
            product,
            input.command_id,
            input.expected_version,
            key,
            source_digest,
        )
        .await?;
    scope.commit().await?;
    if let Some(saved) = recovered {
        return Ok(success(StatusCode::OK, Uuid::new_v4(), saved));
    }
    let backend = state.media.as_ref().ok_or(AuthError::Unavailable)?;
    let (_slot, (bytes, prepared)) = blocking_with_slot(slot, move || {
        let prepared = prepare_product_image(&bytes);
        (bytes, prepared)
    })
    .await
    .map_err(|_| AuthError::Unavailable)?;
    let prepared = prepared.map_err(|_| CatalogError::CatalogRuleViolation)?;
    if prepared.original_mime != mime || prepared.original_sha256 != source_digest {
        return Err(CatalogError::CatalogRuleViolation.into());
    }
    // Decode may take time. Recheck current entitlement/target immediately
    // before provider I/O, and recover a concurrent exact committed command.
    let actor = StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?;
    let mut scope = state.auth.begin(actor).await?;
    let recovered = scope
        .recover_product_media(
            product,
            input.command_id,
            input.expected_version,
            key,
            source_digest,
        )
        .await?;
    scope.commit().await?;
    if let Some(saved) = recovered {
        return Ok(success(StatusCode::OK, Uuid::new_v4(), saved));
    }
    backend
        .store(key, &bytes, &prepared)
        .await
        .map_err(storage_failure)?;
    // Never hold an open SQL transaction during image processing or S3 I/O.
    // Re-authenticate before the atomic reference update; the key must still
    // belong to the current selected business and product.
    let actor = StoreActor::from_recent_owner(owner.recent_store_owner(access).await?)?;
    let mut scope = state.auth.begin(actor).await?;
    let request_id = Uuid::new_v4();
    let saved = scope
        .attach_product_media(
            product,
            input.command_id,
            input.expected_version,
            key,
            prepared.original_sha256,
            request_id,
        )
        .await?;
    scope.commit().await?;
    Ok(success(StatusCode::OK, request_id, saved))
}

async fn thumbnail(
    State(state): State<Routes>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let Path(product) = path.map_err(|_| AuthError::InvalidRequest)?;
    let actor = state.read_actor(&headers).await?;
    let mut scope = state.auth.begin(actor).await?;
    let key = scope.catalog_thumbnail_key(product).await?;
    scope.commit().await?;
    let backend = state.media.as_ref().ok_or(AuthError::Unavailable)?;
    let url = backend.thumbnail(key).await.map_err(storage_failure)?;
    // Recheck the current authenticated projection before returning the
    // short-lived bearer URL; a concurrent permission/image change must not
    // hand out the old object reference.
    let actor = state.read_actor(&headers).await?;
    let mut current_scope = state.auth.begin(actor).await?;
    let current = current_scope.catalog_thumbnail_key(product).await?;
    current_scope.commit().await?;
    if current != key {
        return Err(CatalogError::VersionConflict.into());
    }
    Ok(success(
        StatusCode::OK,
        Uuid::new_v4(),
        Thumbnail {
            image_key: key.thumbnail(),
            url,
            expires_in: 60,
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn cancelled_decode_keeps_its_capacity_until_blocking_work_finishes() {
        use std::sync::Arc;
        let slots = Arc::new(tokio::sync::Semaphore::new(1));
        let slot = slots.clone().try_acquire_owned().unwrap();
        let (started, started_rx) = tokio::sync::oneshot::channel();
        let (finish, finish_rx) = std::sync::mpsc::channel();
        let request = tokio::spawn(blocking_with_slot(slot, move || {
            started.send(()).unwrap();
            finish_rx.recv().unwrap();
        }));
        started_rx.await.unwrap();
        request.abort();
        assert!(request.await.unwrap_err().is_cancelled());
        assert!(slots.clone().try_acquire_owned().is_err());
        finish.send(()).unwrap();
        let regained = tokio::time::timeout(Duration::from_secs(2), slots.acquire())
            .await
            .unwrap();
        assert!(regained.is_ok());
    }
}
