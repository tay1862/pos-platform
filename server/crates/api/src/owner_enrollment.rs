//! Two unauthenticated operations for proof of email and an initial password verifier.

use std::net::SocketAddr;

use axum::{
    Json, Router,
    extract::{ConnectInfo, DefaultBodyLimit, State, rejection::JsonRejection},
    http::{StatusCode, header},
    response::{IntoResponse, Response},
    routing::post,
};
use pos_application::owner_enrollment::{
    EnrollmentError, EnrollmentStore, OwnerEnrollment, VerificationMail,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{ErrorData, ErrorResponse};

pub fn routes<Store, Mail>(enrollment: OwnerEnrollment<Store, Mail>) -> Router
where
    Store: EnrollmentStore + Clone + 'static,
    Mail: VerificationMail + Clone + 'static,
{
    Router::new()
        .route("/v1/auth/register", post(register::<Store, Mail>))
        .route("/v1/auth/verify-email", post(verify::<Store, Mail>))
        .layer(DefaultBodyLimit::max(4096))
        .with_state(enrollment)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Register {
    email: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Verify {
    code: String,
    password: String,
}

#[derive(Serialize)]
struct EnrollmentPayload {
    data: EnrollmentStatus,
    request_id: String,
}

#[derive(Serialize)]
struct EnrollmentStatus {
    status: &'static str,
}

async fn register<Store: EnrollmentStore, Mail: VerificationMail>(
    State(enrollment): State<OwnerEnrollment<Store, Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    input: Result<Json<Register>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(command) = input.map_err(|_| EnrollmentError::InvalidInput)?;
    enrollment.register(command.email, peer.ip()).await?;
    Ok(success(StatusCode::ACCEPTED, "verification_required"))
}

async fn verify<Store: EnrollmentStore, Mail: VerificationMail>(
    State(enrollment): State<OwnerEnrollment<Store, Mail>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    input: Result<Json<Verify>, JsonRejection>,
) -> Result<Response, Failure> {
    let Json(command) = input.map_err(|_| EnrollmentError::InvalidInput)?;
    enrollment
        .verify_email(command.code, command.password, peer.ip())
        .await?;
    Ok(success(StatusCode::OK, "email_verified"))
}

fn success(http_status: StatusCode, status: &'static str) -> Response {
    (
        http_status,
        [(header::CACHE_CONTROL, "no-store")],
        Json(EnrollmentPayload {
            data: EnrollmentStatus { status },
            request_id: Uuid::new_v4().to_string(),
        }),
    )
        .into_response()
}

struct Failure(EnrollmentError);

impl From<EnrollmentError> for Failure {
    fn from(error: EnrollmentError) -> Self {
        Self(error)
    }
}

impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        let (status, code, message_key) = match self.0 {
            EnrollmentError::InvalidInput => (
                StatusCode::BAD_REQUEST,
                "INVALID_REQUEST",
                "auth.invalid_registration",
            ),
            EnrollmentError::InvalidProof => (
                StatusCode::BAD_REQUEST,
                "INVALID_VERIFICATION",
                "auth.invalid_email_proof",
            ),
            EnrollmentError::RateLimited => (
                StatusCode::TOO_MANY_REQUESTS,
                "RATE_LIMITED",
                "auth.rate_limited",
            ),
            EnrollmentError::Unavailable => (
                StatusCode::SERVICE_UNAVAILABLE,
                "TEMPORARY_UNAVAILABLE",
                "auth.enrollment_unavailable",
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
                request_id: Uuid::new_v4().to_string(),
            }),
        )
            .into_response();
        if self.0 == EnrollmentError::RateLimited {
            response.headers_mut().insert(
                header::RETRY_AFTER,
                "900".parse().expect("valid retry delay"),
            );
        }
        response
    }
}
