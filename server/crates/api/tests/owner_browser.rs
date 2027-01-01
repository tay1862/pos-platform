use std::{env, fs, net::SocketAddr, path::PathBuf, process::Command};

use pos_application::{
    authentication::{AuthError, Result},
    owner_enrollment::{EnrollmentError, OwnerEnrollment, VerificationMail},
    owner_factors::{OwnerFactors, PasskeySetupMail, RecoveryMail},
};
use pos_infrastructure::{
    authorization::PgAuthorization, owner_auth::PgOwnerAuth, owner_enrollment::PgEnrollment,
};
use tokio::net::TcpListener;

#[derive(Clone)]
struct MailFixture(PathBuf);

impl VerificationMail for MailFixture {
    async fn send_email_proof(
        &self,
        _address: &str,
        proof: &str,
    ) -> std::result::Result<(), EnrollmentError> {
        fs::write(self.0.join("register.code"), proof).map_err(|_| EnrollmentError::Unavailable)
    }
}

impl PasskeySetupMail for MailFixture {
    async fn send_setup_code(&self, _address: &str, code: &str) -> Result<()> {
        fs::write(self.0.join("setup.code"), code).map_err(|_| AuthError::Unavailable)
    }
}

impl RecoveryMail for MailFixture {
    async fn send_recovery_code(&self, _address: &str, code: &str) -> Result<()> {
        fs::write(self.0.join("recovery.code"), code).map_err(|_| AuthError::Unavailable)
    }
}

#[tokio::test]
#[ignore = "requires Chromium, Node and disposable PostgreSQL; use core02_enrollment_postgres.py --browser"]
async fn owner_passkeys_and_session_cookies_work_in_chromium() {
    let https_port = TcpListener::bind("127.0.0.1:0")
        .await
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let origin = format!("https://pos-browser.example.test:{https_port}");
    let address = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let api_port = address.local_addr().unwrap().port();
    let captures = PathBuf::from(env::var_os("CORE02_BROWSER_TEMP").unwrap());
    let mail = MailFixture(captures.clone());
    let enrollment = PgEnrollment::connect(&env::var("CORE02_ENROLLMENT_DSN").unwrap())
        .await
        .unwrap();
    let auth = PgOwnerAuth::connect(
        &env::var("CORE02_OWNER_DSN").unwrap(),
        OwnerFactors::new(&origin).unwrap(),
    )
    .await
    .unwrap();
    let mut router =
        pos_api::owner_enrollment::routes(OwnerEnrollment::new(enrollment, mail.clone()))
            .merge(pos_api::owner_auth::routes(auth.clone(), mail))
            .merge(pos_api::owner_auth::sessions(None, Some(auth.clone())));
    if let Ok(dsn) = env::var("CORE02_CATALOG_DSN") {
        let catalog = PgAuthorization::connect(&dsn).await.unwrap();
        router = router
            .merge(pos_api::catalog::routes(
                catalog.clone(),
                None,
                Some(auth.clone()),
            ))
            .merge(pos_api::registers::routes(
                catalog.clone(),
                None,
                Some(auth.clone()),
            ))
            .merge(pos_api::tickets::routes(catalog, None, Some(auth)));
    }
    let router = pos_api::with_trusted_auth_proxy(router, "127.0.0.1".parse().unwrap());
    let api = tokio::spawn(async move {
        axum::serve(
            address,
            router.into_make_service_with_connect_info::<SocketAddr>(),
        )
        .await
        .unwrap();
    });
    let script = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../tests/integration/core02_browser.mjs");
    let outcome = tokio::task::spawn_blocking(move || {
        let mut browser = Command::new("node");
        browser
            .arg(script)
            .arg(origin)
            .arg(api_port.to_string())
            .arg(captures)
            .env_clear()
            .env("PATH", env::var_os("PATH").unwrap_or_default());
        if let Some(chromium) = env::var_os("POS_TEST_CHROMIUM") {
            browser.env("POS_TEST_CHROMIUM", chromium);
        }
        if let Some(dist) = env::var_os("POS_TEST_OWNER_WEB_DIST") {
            browser.env("POS_TEST_OWNER_WEB_DIST", dist);
        }
        if let Some(report) = env::var_os("POS_TEST_OWNER_WEB_REPORT") {
            browser.env("POS_TEST_OWNER_WEB_REPORT", report);
        }
        browser.status()
    })
    .await;
    api.abort();
    assert!(outcome.unwrap().expect("start browser harness").success());

    let admin = sqlx::PgPool::connect(&env::var("CORE02_ADMIN_DSN").unwrap())
        .await
        .unwrap();
    let buckets: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM pos_private.owner_auth_limits WHERE kind = 'login_peer'
         AND subject_hash IN (sha256(convert_to($1, 'UTF8')), sha256(convert_to($2, 'UTF8')))",
    )
    .bind("198.51.100.31")
    .bind("198.51.100.32")
    .fetch_one(&admin)
    .await
    .unwrap();
    assert_eq!(buckets, 2);
    println!("PASS real PostgreSQL records separate login rate buckets behind the trusted proxy");
}
