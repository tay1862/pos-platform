use std::{
    env, io,
    net::{IpAddr, SocketAddr},
};

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use pos_application::{owner_enrollment::OwnerEnrollment, owner_factors::OwnerFactors};
use pos_infrastructure::{
    Postgres,
    authorization::PgAuthorization,
    device_auth::PgDeviceAuth,
    owner_auth::PgOwnerAuth,
    owner_enrollment::{PgEnrollment, SmtpVerificationMail},
};
use tokio::net::TcpListener;

#[tokio::main]
async fn main() -> io::Result<()> {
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
    let mut app = pos_api::router(postgres);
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
        app = app
            .merge(pos_api::approvals::routes(
                authorization.clone(),
                device.clone(),
                owner.clone(),
            ))
            .merge(pos_api::catalog::routes(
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
