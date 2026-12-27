//! Same-origin Owner sign-in and an unscoped browser session.

use std::net::SocketAddr;

use axum::{
    Json, Router,
    extract::{ConnectInfo, DefaultBodyLimit, State, rejection::JsonRejection},
    http::{HeaderMap, HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use pos_application::{
    authentication::{AuthError, Result},
    owner_factors::PasskeySetupMail,
};
use pos_infrastructure::{
    device_auth::PgDeviceAuth,
    owner_auth::{ACCESS_SECONDS, LoginStep, PgOwnerAuth},
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use webauthn_rs::prelude::{
    CreationChallengeResponse, PublicKeyCredential, RegisterPublicKeyCredential,
    RequestChallengeResponse,
};

use crate::{ErrorData, ErrorResponse};

const SESSION_COOKIE: &str = "__Host-pos-owner";

#[derive(Clone)]
struct OwnerRoutes<Mail> {
    auth: PgOwnerAuth,
    mail: Mail,
}

pub fn routes<Mail: PasskeySetupMail + Clone + 'static>(auth: PgOwnerAuth, mail: Mail) -> Router {
    Router::new()
        .route("/v1/auth/login", post(login::<Mail>))
        .route("/v1/auth/mfa/enroll/start", post(start_enrollment::<Mail>))
        .route(
            "/v1/auth/mfa/enroll/complete",
            post(finish_enrollment::<Mail>),
        )
        .route("/v1/auth/mfa/verify", post(verify::<Mail>))
        .layer(DefaultBodyLimit::max(16_384))
        .with_state(OwnerRoutes { auth, mail })
}

#[derive(Clone)]
struct Sessions {
    device: Option<PgDeviceAuth>,
    owner: Option<PgOwnerAuth>,
}

pub fn sessions(device: Option<PgDeviceAuth>, owner: Option<PgOwnerAuth>) -> Router {
    Router::new()
        .route("/v1/auth/logout", post(logout))
        .route("/v1/me", get(me))
        .with_state(Sessions { device, owner })
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Login {
    email: String,
    password: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Setup {
    login: String,
    code: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Registration {
    registration: String,
    credential: RegisterPublicKeyCredential,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Verify {
    login: String,
    credential: PublicKeyCredential,
}

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum LoginData<'a> {
    PasskeySetupRequired {
        login: &'a str,
    },
    MfaRequired {
        login: &'a str,
        options: RequestChallengeResponse,
    },
}

#[derive(Serialize)]
struct RegistrationData<'a> {
    registration: &'a str,
    options: CreationChallengeResponse,
}

#[derive(Serialize)]
struct Status {
    status: &'static str,
}

#[derive(Serialize)]
struct OwnerIdentity {
    user_id: Uuid,
    status: &'static str,
}

async fn login<Mail: PasskeySetupMail>(
    State(state): State<OwnerRoutes<Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    input: std::result::Result<Json<Login>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let step = state
        .auth
        .login(&input.email, input.password, peer.ip())
        .await?;
    let request = Uuid::new_v4();
    let response = match step {
        LoginStep::Setup {
            login,
            address,
            code,
        } => {
            state
                .mail
                .send_setup_code(&address, &code.expose_for_delivery())
                .await?;
            success(
                request,
                LoginData::PasskeySetupRequired {
                    login: &login.expose_for_delivery(),
                },
            )
        }
        LoginStep::SignIn { login, options } => success(
            request,
            LoginData::MfaRequired {
                login: &login.expose_for_delivery(),
                options,
            },
        ),
    };
    Ok(response)
}

async fn start_enrollment<Mail: PasskeySetupMail>(
    State(state): State<OwnerRoutes<Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    input: std::result::Result<Json<Setup>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (registration, options) = state
        .auth
        .start_enrollment(&input.login, &input.code, peer.ip())
        .await?;
    Ok(success(
        Uuid::new_v4(),
        RegistrationData {
            registration: &registration.expose_for_delivery(),
            options,
        },
    ))
}

async fn finish_enrollment<Mail: PasskeySetupMail>(
    State(state): State<OwnerRoutes<Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    input: std::result::Result<Json<Registration>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    state
        .auth
        .finish_enrollment(&input.registration, &input.credential, peer.ip(), request)
        .await?;
    Ok(success(
        request,
        Status {
            status: "passkey_enrolled",
        },
    ))
}

async fn verify<Mail: PasskeySetupMail>(
    State(state): State<OwnerRoutes<Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    input: std::result::Result<Json<Verify>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let token = state
        .auth
        .verify(&input.login, &input.credential, peer.ip(), request)
        .await?;
    let token = token.expose_for_delivery();
    let mut response = success(
        request,
        Status {
            status: "signed_in",
        },
    );
    set_cookie(&mut response, &token, ACCESS_SECONDS)?;
    Ok(response)
}

async fn me(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
) -> std::result::Result<Response, Failure> {
    if let Some(token) = cookie(&headers)? {
        let owner = sessions.owner.ok_or(AuthError::Rejected)?;
        check_origin(&headers, &owner, false)?;
        let user_id = owner.identify(token).await?;
        return Ok(success(
            Uuid::new_v4(),
            OwnerIdentity {
                user_id,
                status: "store_selection_required",
            },
        ));
    }
    let device = sessions.device.ok_or(AuthError::Rejected)?;
    Ok(crate::device_auth::me(State(device), headers).await)
}

async fn logout(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
) -> std::result::Result<Response, Failure> {
    if let Some(token) = cookie(&headers)? {
        let owner = sessions.owner.ok_or(AuthError::Rejected)?;
        check_origin(&headers, &owner, true)?;
        let request = Uuid::new_v4();
        owner.logout(token, request).await?;
        let mut response = success(
            request,
            Status {
                status: "logged_out",
            },
        );
        set_cookie(&mut response, "", 0)?;
        return Ok(response);
    }
    let device = sessions.device.ok_or(AuthError::Rejected)?;
    Ok(crate::device_auth::logout(State(device), headers).await)
}

fn check_origin(headers: &HeaderMap, auth: &PgOwnerAuth, required: bool) -> Result<()> {
    let mut origins = headers.get_all(header::ORIGIN).iter();
    let valid = match origins.next() {
        Some(first) => first.as_bytes() == auth.origin().as_bytes() && origins.next().is_none(),
        None => !required,
    };
    if !valid || headers.contains_key(header::AUTHORIZATION) {
        return Err(AuthError::Rejected);
    }
    Ok(())
}

fn cookie(headers: &HeaderMap) -> Result<Option<&str>> {
    let mut found = None;
    for line in headers.get_all(header::COOKIE) {
        let value = line.to_str().map_err(|_| AuthError::InvalidRequest)?;
        for entry in value.split(';') {
            if let Some((name, token)) = entry.trim().split_once('=')
                && name == SESSION_COOKIE
                && found.replace(token).is_some()
            {
                return Err(AuthError::Rejected);
            }
        }
    }
    Ok(found)
}

fn set_cookie(response: &mut Response, token: &str, age: i32) -> Result<()> {
    let value = HeaderValue::from_str(&format!(
        "{SESSION_COOKIE}={token}; Path=/; Max-Age={age}; Secure; HttpOnly; SameSite=Strict"
    ))
    .map_err(|_| AuthError::Unavailable)?;
    response.headers_mut().insert(header::SET_COOKIE, value);
    Ok(())
}

#[derive(Serialize)]
struct Envelope<T> {
    data: T,
    request_id: Uuid,
}

fn success<T: Serialize>(request_id: Uuid, data: T) -> Response {
    (
        [(header::CACHE_CONTROL, "no-store")],
        Json(Envelope { data, request_id }),
    )
        .into_response()
}

struct Failure(AuthError);

impl From<AuthError> for Failure {
    fn from(error: AuthError) -> Self {
        Self(error)
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        let (status, code, key) = match self.0 {
            AuthError::InvalidRequest => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "auth.owner_invalid_request",
            ),
            AuthError::Rejected => (
                StatusCode::UNAUTHORIZED,
                "INVALID_CREDENTIAL",
                "auth.owner_proof_rejected",
            ),
            AuthError::RateLimited { .. } => (
                StatusCode::TOO_MANY_REQUESTS,
                "RATE_LIMITED",
                "auth.owner_rate_limited",
            ),
            AuthError::Unavailable => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "auth.owner_unavailable",
            ),
        };
        let mut response = (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorResponse {
                error: ErrorData {
                    code,
                    message_key: key,
                    details: [],
                },
                request_id: Uuid::new_v4().to_string(),
            }),
        )
            .into_response();
        if let AuthError::RateLimited { retry_seconds } = self.0 {
            response
                .headers_mut()
                .insert(header::RETRY_AFTER, HeaderValue::from(retry_seconds));
        }
        response
    }
}
