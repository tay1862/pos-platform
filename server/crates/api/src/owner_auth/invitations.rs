//! Owner invitation delivery is out-of-band. Never send mail or grant authority
//! until the recipient authenticates and explicitly accepts.
use super::{Failure, SESSION_COOKIE, Sessions, check_origin, cookie, success};
use axum::{
    Json, Router,
    extract::{
        Path, State,
        rejection::{JsonRejection, PathRejection},
    },
    http::{HeaderMap, StatusCode},
    response::Response,
    routing::post,
};
use pos_application::authentication::AuthError;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

pub(super) fn routes() -> Router<Sessions> {
    Router::new()
        .route("/v1/owner-invitations", post(issue))
        .route("/v1/owner-invitations/accept", post(accept))
        .route("/v1/owner-invitations/{id}/revoke", post(revoke))
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Invite {
    email: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Accept {
    code: String,
    display_name: String,
}
#[derive(Serialize)]
struct Issued<'a> {
    invitation_id: Uuid,
    code: &'a str,
    expires_in: u32,
}
#[derive(Serialize)]
struct Revoked {
    status: &'static str,
}

async fn issue(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<Invite>, JsonRejection>,
) -> Result<(StatusCode, Response), Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let (id, token) = owner
        .issue_owner_invitation(access, &input.email, request)
        .await?;
    Ok((
        StatusCode::CREATED,
        success(
            request,
            Issued {
                invitation_id: id,
                code: &token.expose_for_delivery(),
                expires_in: 900,
            },
        ),
    ))
}
async fn accept(
    State(state): State<Sessions>,
    headers: HeaderMap,
    input: Result<Json<Accept>, JsonRejection>,
) -> Result<(StatusCode, Response), Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let result = owner
        .accept_owner_invitation(access, &input.code, &input.display_name, request)
        .await?;
    Ok((StatusCode::CREATED, success(request, result)))
}
async fn revoke(
    State(state): State<Sessions>,
    headers: HeaderMap,
    path: Result<Path<Uuid>, PathRejection>,
) -> Result<Response, Failure> {
    let owner = state.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(id) = path.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    owner.revoke_owner_invitation(access, id, request).await?;
    Ok(success(request, Revoked { status: "revoked" }))
}
