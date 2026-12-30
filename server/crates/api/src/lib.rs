//! HTTP boundary and redacted operational probes.

use axum::{Json, Router, extract::State, http::StatusCode, response::IntoResponse, routing::get};
use pos_infrastructure::Postgres;
use serde::Serialize;
use uuid::Uuid;

pub mod approvals;
mod auth_peer;
pub mod catalog;
pub mod device_auth;
pub mod owner_auth;
pub mod owner_enrollment;
pub mod registers;
pub mod tickets;

pub use auth_peer::with_trusted_auth_proxy;

#[derive(Clone)]
pub struct Readiness {
    probes: Vec<Postgres>,
}

impl Readiness {
    pub fn new(postgres: Postgres) -> Self {
        Self {
            probes: vec![postgres],
        }
    }

    /// Only service startup supplies its configured role pools.
    pub fn require(&mut self, probe: Postgres) {
        self.probes.push(probe);
    }

    async fn is_ready(&self) -> bool {
        // Each pool probe already has a two-second timeout. Run in parallel
        // so a multi-role outage cannot add up five sequential timeouts.
        let mut tasks = tokio::task::JoinSet::new();
        for probe in &self.probes {
            let probe = probe.clone();
            tasks.spawn(async move { probe.is_ready().await });
        }
        while let Some(result) = tasks.join_next().await {
            if !matches!(result, Ok(true)) {
                return false;
            }
        }
        true
    }
}

pub fn router(postgres: Postgres) -> Router {
    router_with_readiness(Readiness::new(postgres))
}

pub fn router_with_readiness(readiness: Readiness) -> Router {
    Router::new()
        .route("/v1/health/live", get(live))
        .route("/v1/health/ready", get(ready))
        .with_state(readiness)
}

#[derive(Serialize)]
struct HealthResponse {
    data: HealthData,
    request_id: String,
}

impl HealthResponse {
    fn new(status: &'static str) -> Self {
        Self {
            data: HealthData { status },
            request_id: Uuid::new_v4().to_string(),
        }
    }
}

#[derive(Serialize)]
struct HealthData {
    status: &'static str,
}

#[derive(Serialize)]
struct ErrorResponse {
    error: ErrorData,
    request_id: String,
}

#[derive(Serialize)]
struct ErrorData {
    code: &'static str,
    message_key: &'static str,
    details: [(); 0],
}

async fn live() -> Json<HealthResponse> {
    Json(HealthResponse::new("live"))
}

async fn ready(State(readiness): State<Readiness>) -> impl IntoResponse {
    if readiness.is_ready().await {
        return Json(HealthResponse::new("ready")).into_response();
    }

    let response = ErrorResponse {
        error: ErrorData {
            code: "TEMPORARY_UNAVAILABLE",
            message_key: "health.not_ready",
            details: [],
        },
        request_id: Uuid::new_v4().to_string(),
    };
    (StatusCode::SERVICE_UNAVAILABLE, Json(response)).into_response()
}

#[cfg(test)]
mod tests {
    use axum::{
        body::{Body, to_bytes},
        http::{Request, StatusCode},
    };
    use tower::ServiceExt;

    use super::*;

    #[tokio::test]
    async fn liveness_does_not_require_a_database_connection() {
        let postgres = Postgres::connect_lazy("postgresql://test:test@127.0.0.1:1/test")
            .expect("parse test connection URL");
        let request = Request::get("/v1/health/live")
            .body(Body::empty())
            .expect("build liveness request");
        let response = router(postgres)
            .oneshot(request)
            .await
            .expect("request reaches the health handler");

        assert_eq!(response.status(), StatusCode::OK);
        let bytes = to_bytes(response.into_body(), 1024)
            .await
            .expect("read response");
        let json: serde_json::Value = serde_json::from_slice(&bytes).expect("parse response");
        assert_eq!(json["data"]["status"], "live");
        let request_id = json["request_id"].as_str().expect("get request ID");
        assert!(Uuid::parse_str(request_id).is_ok());
    }
}
