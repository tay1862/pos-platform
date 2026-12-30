use std::{
    env, io,
    net::{IpAddr, SocketAddr},
    sync::Arc,
};

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use pos_application::{owner_enrollment::OwnerEnrollment, owner_factors::OwnerFactors};
use pos_infrastructure::{
    Postgres,
    authorization::PgAuthorization,
    device_auth::PgDeviceAuth,
    owner_auth::PgOwnerAuth,
    owner_enrollment::{PgEnrollment, SmtpVerificationMail},
    product_media_storage::{ProductMediaBackend, ProductMediaS3Config, ProductMediaStorage},
};
use tokio::net::TcpListener;

#[tokio::main]
async fn main() -> io::Result<()> {
    validate_service_configuration()?;
    let database_url = env::var("DATABASE_URL")
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "DATABASE_URL is required"))?;
    let postgres = Postgres::connect_lazy(&database_url).map_err(|_| {
        io::Error::new(
            io::ErrorKind::InvalidInput,
            "DATABASE_URL must be a valid PostgreSQL URL",
        )
    })?;
    let address: SocketAddr = env::var("POS_BIND_ADDR")
        .unwrap_or_else(|_| "127.0.0.1:3001".to_owned())
        .parse()
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "POS_BIND_ADDR is invalid"))?;

    let enrollment_url = env::var_os("POS_OWNER_ENROLLMENT_DATABASE_URL");
    let owner_url = env::var_os("POS_OWNER_AUTH_DATABASE_URL");
    let mail = (enrollment_url.is_some() || owner_url.is_some())
        .then(owner_mail)
        .transpose()?;
    let media = configured_media()?;
    let mut readiness = pos_api::Readiness::new(postgres);
    let mut app = axum::Router::new();
    if let Some(database_url) = enrollment_url {
        let database_url = database_url.into_string().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Owner enrollment database URL is invalid",
            )
        })?;
        let mail = mail.clone().expect("configured owner enrollment mail");
        let store = PgEnrollment::connect(&database_url).await.map_err(|_| {
            io::Error::other("Owner enrollment database is unavailable or misconfigured")
        })?;
        readiness.require(store.readiness_probe());
        app = app.merge(pos_api::owner_enrollment::routes(OwnerEnrollment::new(
            store, mail,
        )));
    }

    let mut owner = None;
    if let Some(database_url) = owner_url {
        let database_url = database_url.into_string().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Owner auth database URL is invalid",
            )
        })?;
        let factors =
            OwnerFactors::new(&required_env("POS_OWNER_HTTPS_ORIGIN")?).map_err(|_| {
                io::Error::new(io::ErrorKind::InvalidInput, "Owner HTTPS origin is invalid")
            })?;
        let auth = PgOwnerAuth::connect(&database_url, factors)
            .await
            .map_err(|_| io::Error::other("Owner auth database is unavailable or misconfigured"))?;
        readiness.require(auth.readiness_probe());
        app = app.merge(pos_api::owner_auth::routes(
            auth.clone(),
            mail.expect("configured Owner auth mail"),
        ));
        owner = Some(auth);
    }

    let mut device = None;
    if let Some(database_url) = env::var_os("POS_DEVICE_AUTH_DATABASE_URL") {
        let database_url = database_url.into_string().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Device auth database URL is invalid",
            )
        })?;
        let encoded = zeroize::Zeroizing::new(required_env("POS_DEVICE_PIN_PEPPER")?);
        let mut pepper = [0u8; 32];
        if URL_SAFE_NO_PAD
            .decode_slice(encoded.as_bytes(), &mut pepper)
            .ok()
            != Some(32)
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "Device PIN pepper must encode 32 random bytes",
            ));
        }
        let auth = PgDeviceAuth::connect(&database_url, pepper)
            .await
            .map_err(|_| {
                io::Error::other("Device auth database is unavailable or misconfigured")
            })?;
        readiness.require(auth.readiness_probe());
        app = app.merge(pos_api::device_auth::native_routes(auth.clone()));
        device = Some(auth);
    }
    if let Some(url) = env::var_os("POS_RUNTIME_DATABASE_URL") {
        let url = url.into_string().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Runtime database URL is invalid",
            )
        })?;
        let authorization = PgAuthorization::connect(&url)
            .await
            .map_err(|_| io::Error::other("Runtime database is unavailable or misconfigured"))?;
        readiness.require(authorization.readiness_probe());
        app = app
            .merge(pos_api::approvals::routes(
                authorization.clone(),
                device.clone(),
                owner.clone(),
            ))
            .merge(pos_api::catalog::routes_with_media(
                authorization.clone(),
                device.clone(),
                owner.clone(),
                media,
            ))
            .merge(pos_api::owner_auth::management_read_routes(
                authorization.clone(),
                owner.clone(),
            ))
            .merge(pos_api::registers::routes(
                authorization.clone(),
                device.clone(),
                owner.clone(),
            ))
            .merge(pos_api::tickets::routes(
                authorization,
                device.clone(),
                owner.clone(),
            ));
    }
    if device.is_some() || owner.is_some() {
        app = app.merge(pos_api::owner_auth::sessions(device, owner));
    }

    app = app.merge(pos_api::router_with_readiness(readiness));

    if let Some(value) = env::var_os("POS_AUTH_TRUSTED_PROXY_IP") {
        let proxy = value
            .to_str()
            .and_then(|value| value.parse::<IpAddr>().ok())
            .map(|ip| ip.to_canonical())
            .filter(|ip| !ip.is_unspecified() && !ip.is_multicast())
            .ok_or_else(|| {
                io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "POS_AUTH_TRUSTED_PROXY_IP must be an exact proxy IP",
                )
            })?;
        app = pos_api::with_trusted_auth_proxy(app, proxy);
    }

    let listener = TcpListener::bind(address).await?;
    println!("Listening on {}", listener.local_addr()?);
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .await
}

const ROLE_DATABASES: [&str; 4] = [
    "POS_OWNER_ENROLLMENT_DATABASE_URL",
    "POS_OWNER_AUTH_DATABASE_URL",
    "POS_DEVICE_AUTH_DATABASE_URL",
    "POS_RUNTIME_DATABASE_URL",
];

fn validate_deployment_mode(mode: &str, configured: [bool; 4]) -> io::Result<()> {
    match mode {
        "development" => Ok(()),
        "staging" | "production" => {
            if let Some((name, _)) = ROLE_DATABASES
                .iter()
                .zip(configured)
                .find(|(_, present)| !present)
            {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    format!("{name} is required for {mode}"),
                ));
            }
            Ok(())
        }
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "POS_DEPLOYMENT_MODE must be development, staging, or production",
        )),
    }
}

fn validate_service_configuration() -> io::Result<()> {
    let mode = match env::var("POS_DEPLOYMENT_MODE") {
        Ok(value) => value,
        Err(env::VarError::NotPresent) => "development".to_owned(),
        Err(_) => {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "POS_DEPLOYMENT_MODE is invalid",
            ));
        }
    };
    let configured =
        ROLE_DATABASES.map(|name| env::var_os(name).is_some_and(|value| !value.is_empty()));
    validate_deployment_mode(&mode, configured)
}

const MEDIA_NAMES: [&str; 5] = [
    "POS_MEDIA_S3_ENDPOINT",
    "POS_MEDIA_S3_BUCKET",
    "POS_MEDIA_S3_REGION",
    "POS_MEDIA_S3_ACCESS_KEY",
    "POS_MEDIA_S3_SECRET_KEY",
];

fn optional_env(name: &'static str) -> io::Result<Option<String>> {
    match env::var(name) {
        Ok(value) => Ok(Some(value)),
        Err(env::VarError::NotPresent) => Ok(None),
        Err(_) => Err(io::Error::new(io::ErrorKind::InvalidInput, name)),
    }
}

fn configured_media() -> io::Result<Option<Arc<dyn ProductMediaBackend>>> {
    let mode = optional_env("POS_DEPLOYMENT_MODE")?.unwrap_or_else(|| "development".to_owned());
    let mut values: [Option<String>; 5] = std::array::from_fn(|_| None);
    for (i, name) in MEDIA_NAMES.into_iter().enumerate() {
        values[i] = optional_env(name)?;
    }
    configured_media_values(
        &mode,
        values,
        optional_env("POS_MEDIA_ALLOW_LOOPBACK_HTTP")?.as_deref(),
    )
}

// Pure configuration input boundary, separate from global process environment
// for executable startup validation. Creating the client does not contact S3.
fn configured_media_values(
    mode: &str,
    values: [Option<String>; 5],
    loopback_flag: Option<&str>,
) -> io::Result<Option<Arc<dyn ProductMediaBackend>>> {
    let invalid = |message| io::Error::new(io::ErrorKind::InvalidInput, message);
    if !matches!(mode, "development" | "staging" | "production") {
        return Err(invalid("POS_DEPLOYMENT_MODE is invalid"));
    }
    let allow_loopback = match loopback_flag {
        None | Some("0") => false,
        Some("1") => true,
        _ => return Err(invalid("POS_MEDIA_ALLOW_LOOPBACK_HTTP is invalid")),
    };
    if mode == "production" && allow_loopback {
        return Err(invalid("Production media requires HTTPS"));
    }
    if values.iter().all(Option::is_none) && mode != "production" {
        if allow_loopback {
            return Err(invalid(
                "Private media storage configuration must be complete",
            ));
        }
        return Ok(None);
    }
    let [
        Some(endpoint),
        Some(bucket),
        Some(region),
        Some(access_key),
        Some(secret_key),
    ] = values
    else {
        return Err(invalid(
            "Private media storage configuration must be complete",
        ));
    };
    if [&endpoint, &bucket, &region, &access_key, &secret_key]
        .iter()
        .any(|v| v.trim().is_empty())
    {
        return Err(invalid(
            "Private media storage configuration must be complete",
        ));
    }
    let storage = ProductMediaStorage::connect(ProductMediaS3Config {
        endpoint,
        bucket,
        region,
        access_key,
        secret_key,
        allow_loopback_http: allow_loopback,
    })
    .map_err(|_| invalid("Private media storage configuration is invalid"))?;
    Ok(Some(Arc::new(storage)))
}

fn required_env(name: &'static str) -> io::Result<String> {
    env::var(name).map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, name))
}

fn owner_mail() -> io::Result<SmtpVerificationMail> {
    SmtpVerificationMail::new(
        &required_env("POS_ENROLLMENT_SMTP_RELAY")?,
        &required_env("POS_ENROLLMENT_SMTP_FROM")?,
        required_env("POS_ENROLLMENT_SMTP_USERNAME")?,
        required_env("POS_ENROLLMENT_SMTP_PASSWORD")?,
    )
    .map_err(|_| {
        io::Error::new(
            io::ErrorKind::InvalidInput,
            "Owner SMTP configuration is invalid",
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn synthetic_media(endpoint: &str) -> [Option<String>; 5] {
        [
            endpoint,
            "pos-media-fixture",
            "us-east-1",
            "synthetic-access",
            "synthetic-secret",
        ]
        .map(|v| Some(v.to_owned()))
    }
    #[tokio::test]
    async fn media_configuration_fails_closed_before_deployment_without_contacting_provider() {
        let absent = || std::array::from_fn(|_| None);
        assert!(matches!(
            configured_media_values("development", absent(), None),
            Ok(None)
        ));
        assert!(matches!(
            configured_media_values("staging", absent(), None),
            Ok(None)
        ));
        assert!(configured_media_values("production", absent(), None).is_err());
        assert!(configured_media_values("development", absent(), Some("1")).is_err());
        assert!(configured_media_values("development", absent(), Some("yes")).is_err());
        assert!(configured_media_values("unknown", absent(), None).is_err());
        for mode in ["development", "staging", "production"] {
            for i in 0..5 {
                let mut partial = synthetic_media("https://media.example.test");
                partial[i] = None;
                assert!(configured_media_values(mode, partial, None).is_err());
                let mut blank = synthetic_media("https://media.example.test");
                blank[i] = Some(" ".to_owned());
                assert!(configured_media_values(mode, blank, None).is_err());
            }
        }
        assert!(matches!(
            configured_media_values(
                "production",
                synthetic_media("https://media.example.test"),
                None
            ),
            Ok(Some(_))
        ));
        assert!(
            configured_media_values(
                "production",
                synthetic_media("https://media.example.test"),
                Some("1")
            )
            .is_err()
        );
        assert!(
            configured_media_values("production", synthetic_media("http://127.0.0.1:8333"), None)
                .is_err()
        );
        assert!(
            configured_media_values(
                "development",
                synthetic_media("http://127.0.0.1:8333"),
                None
            )
            .is_err()
        );
        assert!(matches!(
            configured_media_values(
                "development",
                synthetic_media("http://127.0.0.1:8333"),
                Some("1")
            ),
            Ok(Some(_))
        ));
        assert!(
            configured_media_values(
                "staging",
                synthetic_media("http://media.example.test"),
                Some("1")
            )
            .is_err()
        );
        let invalid = synthetic_media("https://media.example.test/?unexpected=synthetic-secret");
        match configured_media_values("production", invalid, None) {
            Err(error) => assert!(!error.to_string().contains("synthetic-secret")),
            Ok(_) => panic!("invalid endpoint accepted"),
        }
    }

    #[test]
    fn deployment_requires_every_route_pool_but_development_keeps_health_only_mode() {
        assert!(validate_deployment_mode("development", [false; 4]).is_ok());
        assert!(validate_deployment_mode("production", [true; 4]).is_ok());
        assert!(validate_deployment_mode("staging", [true; 4]).is_ok());
        for i in 0..4 {
            let mut configured = [true; 4];
            configured[i] = false;
            for mode in ["staging", "production"] {
                let error = validate_deployment_mode(mode, configured).unwrap_err();
                assert!(error.to_string().contains(ROLE_DATABASES[i]));
            }
        }
        assert!(validate_deployment_mode("unknown", [true; 4]).is_err());
    }
}
