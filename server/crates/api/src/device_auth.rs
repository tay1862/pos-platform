//! Native device activation and opaque access/refresh credentials.

use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, State, rejection::JsonRejection},
    http::{HeaderMap, HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
    routing::post,
};
use pos_application::authentication::AuthError;
use pos_infrastructure::device_auth::{Activation, DeviceGrant, DeviceIdentity, PgDeviceAuth};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{ErrorData, ErrorResponse, auth_peer::AuthClientIp};

pub fn routes(auth: PgDeviceAuth) -> Router {
    native_routes(auth.clone()).merge(crate::owner_auth::sessions(Some(auth), None))
}

pub fn native_routes(auth: PgDeviceAuth) -> Router {
    Router::new()
        .route("/v1/auth/activate", post(activate))
        .route("/v1/auth/pin/verify", post(verify_pin))
        .layer(DefaultBodyLimit::max(4096))
        .with_state(auth)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Activate {
    code: String,
    pin: String,
    name: String,
    platform: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Refresh {
    refresh_token: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct VerifyPin {
    pin: String,
}

#[derive(Serialize)]
struct Envelope<T> {
    data: T,
    request_id: Uuid,
}

#[derive(Serialize)]
struct Identity {
    tenant_id: Uuid,
    store_id: Uuid,
    device_id: Uuid,
    register_id: Option<Uuid>,
    register_binding_version: i64,
    membership_id: Uuid,
    user_id: Uuid,
    role: String,
    permission_epoch: i64,
}

impl From<DeviceIdentity> for Identity {
    fn from(identity: DeviceIdentity) -> Self {
        Self {
            tenant_id: identity.tenant_id,
            store_id: identity.store_id,
            device_id: identity.device_id,
            register_id: identity.register_id,
            register_binding_version: identity.register_binding_version,
            membership_id: identity.membership_id,
            user_id: identity.user_id,
            role: identity.role,
            permission_epoch: identity.permission_epoch,
        }
    }
}

#[derive(Serialize)]
struct Credentials<'a> {
    identity: Identity,
    access_token: &'a str,
    refresh_token: &'a str,
    expires_in: i32,
}

#[derive(Serialize)]
struct DeviceStatus {
    status: &'static str,
}

async fn activate(
    State(auth): State<PgDeviceAuth>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: Result<Json<Activate>, JsonRejection>,
) -> Response {
    let request = RequestContext::new();
    let result = async {
        request.native(&headers)?;
        let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
        let grant = auth
            .activate(
                Activation {
                    code: input.code,
                    pin: input.pin,
                    name: input.name,
                    platform: input.platform,
                },
                peer,
                request.id,
            )
            .await?;
        Ok(request.grant(StatusCode::CREATED, grant))
    }
    .await;
    request.finish(result)
}

pub(crate) async fn refresh(
    State(auth): State<PgDeviceAuth>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: Result<Json<Refresh>, JsonRejection>,
) -> Response {
    let request = RequestContext::new();
    let result = async {
        request.native(&headers)?;
        let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
        let token = zeroize::Zeroizing::new(input.refresh_token);
        let grant = auth.refresh(&token, peer, request.id).await?;
        Ok(request.grant(StatusCode::OK, grant))
    }
    .await;
    request.finish(result)
}

async fn verify_pin(
    State(auth): State<PgDeviceAuth>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: Result<Json<VerifyPin>, JsonRejection>,
) -> Response {
    let request = RequestContext::new();
    let result = async {
        request.native(&headers)?;
        let Json(command) = input.map_err(|_| AuthError::InvalidRequest)?;
        auth.verify_device_pin(bearer(&headers)?, command.pin, peer)
            .await?;
        Ok(request.success(
            StatusCode::OK,
            DeviceStatus {
                status: "pin_verified",
            },
        ))
    }
    .await;
    request.finish(result)
}

pub(crate) async fn logout(State(auth): State<PgDeviceAuth>, headers: HeaderMap) -> Response {
    let request = RequestContext::new();
    let result = async {
        request.native(&headers)?;
        auth.logout(bearer(&headers)?, request.id).await?;
        Ok(request.success(StatusCode::OK, DeviceStatus { status: "revoked" }))
    }
    .await;
    request.finish(result)
}

pub(crate) async fn me(State(auth): State<PgDeviceAuth>, headers: HeaderMap) -> Response {
    let request = RequestContext::new();
    let result = async {
        request.native(&headers)?;
        let identity = auth.identify(bearer(&headers)?).await?;
        Ok(request.success(StatusCode::OK, Identity::from(identity)))
    }
    .await;
    request.finish(result)
}

pub(crate) fn bearer(headers: &HeaderMap) -> Result<&str, AuthError> {
    let value = headers
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .ok_or(AuthError::Rejected)?;
    let (scheme, token) = value.split_once(' ').ok_or(AuthError::Rejected)?;
    if !scheme.eq_ignore_ascii_case("bearer") {
        return Err(AuthError::Rejected);
    }
    Ok(token)
}

struct RequestContext {
    id: Uuid,
}

impl RequestContext {
    fn new() -> Self {
        Self { id: Uuid::new_v4() }
    }

    fn native(&self, headers: &HeaderMap) -> Result<(), AuthError> {
        if headers.contains_key(header::ORIGIN) {
            return Err(AuthError::InvalidRequest);
        }
        Ok(())
    }

    fn grant(&self, status: StatusCode, grant: DeviceGrant) -> Response {
        let access = grant.access.expose_for_delivery();
        let refresh = grant.refresh.expose_for_delivery();
        self.success(
            status,
            Credentials {
                identity: grant.identity.into(),
                access_token: &access,
                refresh_token: &refresh,
                expires_in: grant.expires_in,
            },
        )
    }

    fn success<T: Serialize>(&self, status: StatusCode, data: T) -> Response {
        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(Envelope {
                data,
                request_id: self.id,
            }),
        )
            .into_response()
    }

    fn finish(&self, result: Result<Response, AuthError>) -> Response {
        let error = match result {
            Ok(response) => return response,
            Err(error) => error,
        };
        let (status, code, message_key) = match error {
            AuthError::InvalidRequest => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "auth.invalid_device_input",
            ),
            AuthError::Rejected => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.device_proof_rejected",
            ),
            AuthError::Forbidden => (
                StatusCode::FORBIDDEN,
                "SCOPE_DENIED",
                "auth.device_scope_denied",
            ),
            AuthError::Conflict => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "auth.device_command_conflict",
            ),
            AuthError::ReauthenticationRequired => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "auth.device_reauthentication_required",
            ),
            AuthError::RateLimited { .. } => (
                StatusCode::TOO_MANY_REQUESTS,
                "RATE_LIMITED",
                "auth.device_rate_limited",
            ),
            AuthError::Unavailable => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "auth.device_unavailable",
            ),
        };
        let mut response = (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorResponse {
                error: ErrorData {
                    code,
                    message_key,
                    details: [],
                },
                request_id: self.id.to_string(),
            }),
        )
            .into_response();
        if let AuthError::RateLimited { retry_seconds } = error {
            response.headers_mut().insert(
                header::RETRY_AFTER,
                HeaderValue::from_str(&retry_seconds.to_string()).expect("integer retry delay"),
            );
        }
        response
    }
}
