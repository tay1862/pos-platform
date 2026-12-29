//! Same-origin Owner sign-in and an unscoped browser session.

use axum::{
    Json, Router,
    extract::{
        DefaultBodyLimit, Path, Query, State,
        rejection::{JsonRejection, PathRejection, QueryRejection},
    },
    http::{HeaderMap, HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use pos_application::{
    authentication::{AuthError, Result},
    owner_factors::{PasskeySetupMail, RecoveryMail},
};
use pos_infrastructure::{
    device_auth::PgDeviceAuth,
    owner_auth::{
        BrowserCredential, BrowserGrant, LoginStep, OwnerIdentity, PgOwnerAuth,
        devices::{ACTIVATION_SECONDS, DeviceListItem},
    },
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use webauthn_rs::prelude::{
    CreationChallengeResponse, PublicKeyCredential, RegisterPublicKeyCredential,
    RequestChallengeResponse,
};

use crate::{ErrorData, ErrorResponse, auth_peer::AuthClientIp};

pub(crate) const SESSION_COOKIE: &str = "__Host-pos-owner";
const REFRESH_COOKIE: &str = "__Host-pos-owner-refresh";

#[derive(Clone)]
struct OwnerRoutes<Mail> {
    auth: PgOwnerAuth,
    mail: Mail,
}

pub fn routes<Mail: PasskeySetupMail + RecoveryMail + Clone + 'static>(
    auth: PgOwnerAuth,
    mail: Mail,
) -> Router {
    Router::new()
        .route("/v1/auth/login", post(login::<Mail>))
        .route("/v1/auth/mfa/enroll/start", post(start_enrollment::<Mail>))
        .route(
            "/v1/auth/mfa/enroll/complete",
            post(finish_enrollment::<Mail>),
        )
        .route("/v1/auth/mfa/verify", post(verify::<Mail>))
        .route("/v1/auth/recovery/code", post(issue_recovery_code::<Mail>))
        .route("/v1/auth/recovery/start", post(start_recovery::<Mail>))
        .route(
            "/v1/auth/recovery/complete",
            post(complete_recovery::<Mail>),
        )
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
        .route("/v1/auth/refresh", post(refresh))
        .route("/v1/auth/select-store", post(select_store))
        .route("/v1/stores", get(list_stores))
        .route("/v1/me", get(me))
        .route("/v1/activation-codes", post(issue_activation))
        .route("/v1/auth/pin/reset", post(reset_employee_pin))
        .route("/v1/devices", get(list_devices))
        .route("/v1/devices/{id}/revoke", post(revoke_device))
        .layer(DefaultBodyLimit::max(4096))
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

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SelectStore {
    tenant_id: Uuid,
    store_id: Uuid,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct OwnerStoreQuery {
    after_tenant_id: Option<Uuid>,
    after_store_id: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Serialize)]
struct OwnerIdentityData {
    user_id: Uuid,
    #[serde(flatten)]
    scope: OwnerScopeData,
}

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum OwnerScopeData {
    StoreSelectionRequired,
    StoreSelected {
        tenant_id: Uuid,
        store_id: Uuid,
        membership_id: Uuid,
        permission_epoch: i64,
        role: &'static str,
    },
}

impl From<OwnerIdentity> for OwnerIdentityData {
    fn from(identity: OwnerIdentity) -> Self {
        let scope = identity
            .scope
            .map_or(OwnerScopeData::StoreSelectionRequired, |scope| {
                OwnerScopeData::StoreSelected {
                    tenant_id: scope.tenant_id,
                    store_id: scope.store_id,
                    membership_id: scope.membership_id,
                    permission_epoch: scope.permission_epoch,
                    role: "OWNER",
                }
            });
        Self {
            user_id: identity.user_id,
            scope,
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ActivationRequest {
    membership_id: Uuid,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ResetPin {
    membership_id: Uuid,
    command_id: Uuid,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DeviceQuery {
    after: Option<Uuid>,
    limit: Option<u16>,
}

#[derive(Serialize)]
struct IssuedActivation<'a> {
    activation_id: Uuid,
    code: &'a str,
    expires_in: i32,
}

#[derive(Serialize)]
struct DeviceList {
    devices: Vec<ManagedDevice>,
    next: Option<Uuid>,
}

#[derive(Serialize)]
struct ManagedDevice {
    id: Uuid,
    membership_id: Uuid,
    name: String,
    platform: String,
    status: String,
}

impl From<DeviceListItem> for ManagedDevice {
    fn from(device: DeviceListItem) -> Self {
        Self {
            id: device.id,
            membership_id: device.membership_id,
            name: device.name,
            platform: device.platform,
            status: device.status,
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RecoveryRequest {
    email: String,
    recovery_code: String,
}

#[derive(Deserialize)]
#[serde(tag = "step", rename_all = "snake_case", deny_unknown_fields)]
enum RecoveryAction {
    Prepare {
        recovery: String,
        email_code: String,
    },
    Replace {
        registration: String,
        password: String,
        credential: RegisterPublicKeyCredential,
    },
}

#[derive(Serialize)]
struct RecoveryChallenge<'a> {
    status: &'static str,
    recovery: &'a str,
}

#[derive(Serialize)]
struct RecoveryCode<'a> {
    status: &'static str,
    recovery_code: &'a str,
}

async fn login<Mail: PasskeySetupMail>(
    State(state): State<OwnerRoutes<Mail>>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<Login>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let step = state.auth.login(&input.email, input.password, peer).await?;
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
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<Setup>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let (registration, options) = state
        .auth
        .start_enrollment(&input.login, &input.code, peer)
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
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<Registration>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    state
        .auth
        .finish_enrollment(&input.registration, &input.credential, peer, request)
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
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<Verify>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let grant = state
        .auth
        .verify(&input.login, &input.credential, peer, request)
        .await?;
    Ok(browser_grant(request, "signed_in", grant)?)
}

async fn issue_recovery_code<Mail>(
    State(state): State<OwnerRoutes<Mail>>,
    headers: HeaderMap,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let request = Uuid::new_v4();
    let code = state.auth.issue_recovery_code(access, request).await?;
    Ok(success(
        request,
        RecoveryCode {
            status: "recovery_code_created",
            recovery_code: &code.expose_for_delivery(),
        },
    ))
}

async fn start_recovery<Mail: RecoveryMail + 'static>(
    State(state): State<OwnerRoutes<Mail>>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<RecoveryRequest>, JsonRejection>,
) -> std::result::Result<(StatusCode, Response), Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let start = state
        .auth
        .start_recovery(&input.email, &input.recovery_code, peer)
        .await?;
    if let Some((address, code)) = start.mail {
        tokio::spawn(async move {
            if state
                .mail
                .send_recovery_code(&address, &code.expose_for_delivery())
                .await
                .is_err()
            {
                eprintln!("Owner recovery mail delivery failed for request {request}");
            }
        });
    }
    Ok((
        StatusCode::ACCEPTED,
        success(
            request,
            RecoveryChallenge {
                status: "recovery_requested",
                recovery: &start.handle.expose_for_delivery(),
            },
        ),
    ))
}

async fn complete_recovery<Mail>(
    State(state): State<OwnerRoutes<Mail>>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<RecoveryAction>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    check_origin(&headers, &state.auth, true)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let response = match input {
        RecoveryAction::Prepare {
            recovery,
            email_code,
        } => {
            let (registration, options) = state
                .auth
                .prepare_recovery(&recovery, &email_code, peer)
                .await?;
            success(
                request,
                RegistrationData {
                    registration: &registration.expose_for_delivery(),
                    options,
                },
            )
        }
        RecoveryAction::Replace {
            registration,
            password,
            credential,
        } => {
            let code = state
                .auth
                .finish_recovery(&registration, password, &credential, peer, request)
                .await?;
            let mut response = success(
                request,
                RecoveryCode {
                    status: "recovered",
                    recovery_code: &code.expose_for_delivery(),
                },
            );
            set_cookie(&mut response, SESSION_COOKIE, "", 0)?;
            set_cookie(&mut response, REFRESH_COOKIE, "", 0)?;
            response
        }
    };
    Ok(response)
}

async fn me(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
) -> std::result::Result<Response, Failure> {
    if let Some(token) = cookie(&headers, SESSION_COOKIE)? {
        let owner = sessions.owner.ok_or(AuthError::Rejected)?;
        check_origin(&headers, &owner, false)?;
        let identity = owner.identify(token).await?;
        return Ok(success(Uuid::new_v4(), OwnerIdentityData::from(identity)));
    }
    let device = sessions.device.ok_or(AuthError::Rejected)?;
    Ok(crate::device_auth::me(State(device), headers).await)
}

async fn select_store(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    input: std::result::Result<Json<SelectStore>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let token = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let identity = owner
        .select_store(token, input.tenant_id, input.store_id, request)
        .await?;
    Ok(success(request, OwnerIdentityData::from(identity)))
}

async fn list_stores(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    query: std::result::Result<Query<OwnerStoreQuery>, QueryRejection>,
) -> std::result::Result<Response, Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let token = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let after = match (query.after_tenant_id, query.after_store_id) {
        (None, None) => None,
        (Some(tenant), Some(store)) => Some((tenant, store)),
        _ => return Err(AuthError::InvalidRequest.into()),
    };
    let stores = owner
        .store_choices(token, after, query.limit.unwrap_or(25))
        .await?;
    Ok(success(Uuid::new_v4(), stores))
}

async fn refresh(
    State(sessions): State<Sessions>,
    AuthClientIp(peer): AuthClientIp,
    headers: HeaderMap,
    input: std::result::Result<Json<crate::device_auth::Refresh>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    if let Some(token) = cookie(&headers, REFRESH_COOKIE)? {
        let owner = sessions.owner.ok_or(AuthError::Rejected)?;
        check_origin(&headers, &owner, true)?;
        let request = Uuid::new_v4();
        let grant = owner.refresh(token, peer, request).await?;
        return Ok(browser_grant(request, "refreshed", grant)?);
    }
    let device = sessions.device.ok_or(AuthError::Rejected)?;
    Ok(crate::device_auth::refresh(State(device), AuthClientIp(peer), headers, input).await)
}

async fn logout(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
) -> std::result::Result<Response, Failure> {
    let access = cookie(&headers, SESSION_COOKIE)?;
    let refresh = cookie(&headers, REFRESH_COOKIE)?;
    let credential = refresh
        .map(BrowserCredential::Refresh)
        .or_else(|| access.map(BrowserCredential::Access));
    if credential.is_some()
        || (sessions.owner.is_some()
            && headers.contains_key(header::ORIGIN)
            && !headers.contains_key(header::AUTHORIZATION))
    {
        let owner = sessions.owner.ok_or(AuthError::Rejected)?;
        check_origin(&headers, &owner, true)?;
        let request = Uuid::new_v4();
        if let Some(credential) = credential {
            owner.logout(credential, request).await?;
        }
        let mut response = success(
            request,
            Status {
                status: "logged_out",
            },
        );
        set_cookie(&mut response, SESSION_COOKIE, "", 0)?;
        set_cookie(&mut response, REFRESH_COOKIE, "", 0)?;
        return Ok(response);
    }
    let device = sessions.device.ok_or(AuthError::Rejected)?;
    Ok(crate::device_auth::logout(State(device), headers).await)
}

async fn issue_activation(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    input: std::result::Result<Json<ActivationRequest>, JsonRejection>,
) -> std::result::Result<(StatusCode, Response), Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let token = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    let (activation_id, code) = owner
        .issue_activation_code(token, input.membership_id, request)
        .await?;
    Ok((
        StatusCode::CREATED,
        success(
            request,
            IssuedActivation {
                activation_id,
                code: &code.expose_for_delivery(),
                expires_in: ACTIVATION_SECONDS,
            },
        ),
    ))
}

async fn reset_employee_pin(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    input: std::result::Result<Json<ResetPin>, JsonRejection>,
) -> std::result::Result<Response, Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let access = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Json(input) = input.map_err(|_| AuthError::InvalidRequest)?;
    check_command_id(&headers, input.command_id)?;
    let request = Uuid::new_v4();
    owner
        .reset_employee_pin(access, input.membership_id, input.command_id, request)
        .await?;
    Ok(success(
        request,
        Status {
            status: "pin_reset",
        },
    ))
}

pub(crate) fn check_command_id(headers: &HeaderMap, command: Uuid) -> Result<()> {
    let mut keys = headers.get_all("idempotency-key").iter();
    if let Some(key) = keys.next()
        && (keys.next().is_some()
            || key
                .to_str()
                .ok()
                .and_then(|value| Uuid::parse_str(value).ok())
                != Some(command))
    {
        return Err(AuthError::InvalidRequest);
    }
    Ok(())
}

async fn list_devices(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    query: std::result::Result<Query<DeviceQuery>, QueryRejection>,
) -> std::result::Result<Response, Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, false)?;
    let token = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Query(query) = query.map_err(|_| AuthError::InvalidRequest)?;
    let limit = query.limit.unwrap_or(25);
    let mut devices = owner.list_devices(token, query.after, limit).await?;
    let next = if devices.len() > usize::from(limit) {
        devices.pop();
        devices.last().map(|device| device.id)
    } else {
        None
    };
    Ok(success(
        Uuid::new_v4(),
        DeviceList {
            devices: devices.into_iter().map(Into::into).collect(),
            next,
        },
    ))
}

async fn revoke_device(
    State(sessions): State<Sessions>,
    headers: HeaderMap,
    target: std::result::Result<Path<Uuid>, PathRejection>,
) -> std::result::Result<Response, Failure> {
    let owner = sessions.owner.ok_or(AuthError::Rejected)?;
    check_origin(&headers, &owner, true)?;
    let token = cookie(&headers, SESSION_COOKIE)?.ok_or(AuthError::Rejected)?;
    let Path(device_id) = target.map_err(|_| AuthError::InvalidRequest)?;
    let request = Uuid::new_v4();
    owner.revoke_device(token, device_id, request).await?;
    Ok(success(
        request,
        Status {
            status: "device_revoked",
        },
    ))
}

fn browser_grant(request: Uuid, status: &'static str, grant: BrowserGrant) -> Result<Response> {
    let mut response = success(request, Status { status });
    set_cookie(
        &mut response,
        SESSION_COOKIE,
        &grant.access.expose_for_delivery(),
        grant.access_seconds,
    )?;
    set_cookie(
        &mut response,
        REFRESH_COOKIE,
        &grant.refresh.expose_for_delivery(),
        grant.refresh_seconds,
    )?;
    Ok(response)
}

pub(crate) fn check_origin(headers: &HeaderMap, auth: &PgOwnerAuth, required: bool) -> Result<()> {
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

pub(crate) fn cookie<'a>(headers: &'a HeaderMap, expected: &str) -> Result<Option<&'a str>> {
    let mut found = None;
    for line in headers.get_all(header::COOKIE) {
        let value = line.to_str().map_err(|_| AuthError::InvalidRequest)?;
        for entry in value.split(';') {
            if let Some((name, token)) = entry.trim().split_once('=')
                && name == expected
                && found.replace(token).is_some()
            {
                return Err(AuthError::Rejected);
            }
        }
    }
    Ok(found)
}

fn set_cookie(response: &mut Response, name: &str, token: &str, age: i32) -> Result<()> {
    let value = HeaderValue::from_str(&format!(
        "{name}={token}; Path=/; Max-Age={age}; Secure; HttpOnly; SameSite=Strict"
    ))
    .map_err(|_| AuthError::Unavailable)?;
    response.headers_mut().append(header::SET_COOKIE, value);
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
            AuthError::Forbidden => (
                StatusCode::FORBIDDEN,
                "SCOPE_DENIED",
                "auth.owner_scope_denied",
            ),
            AuthError::Conflict => (
                StatusCode::CONFLICT,
                "IDEMPOTENCY_CONFLICT",
                "auth.owner_command_conflict",
            ),
            AuthError::ReauthenticationRequired => (
                StatusCode::FORBIDDEN,
                "REAUTHENTICATION_REQUIRED",
                "auth.owner_reauthentication_required",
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
