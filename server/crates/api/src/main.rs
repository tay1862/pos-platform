use std::{env, io, net::SocketAddr};

use pos_application::owner_enrollment::OwnerEnrollment;
use pos_infrastructure::{
    Postgres,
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

    let mut app = pos_api::router(postgres);
    if let Some(database_url) = env::var_os("POS_OWNER_ENROLLMENT_DATABASE_URL") {
        let database_url = database_url.into_string().map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Owner enrollment database URL is invalid",
            )
        })?;
        let mail = SmtpVerificationMail::new(
            &required_env("POS_ENROLLMENT_SMTP_RELAY")?,
            &required_env("POS_ENROLLMENT_SMTP_FROM")?,
            required_env("POS_ENROLLMENT_SMTP_USERNAME")?,
            required_env("POS_ENROLLMENT_SMTP_PASSWORD")?,
        )
        .map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "Owner enrollment SMTP configuration is invalid",
            )
        })?;
        let store = PgEnrollment::connect(&database_url).await.map_err(|_| {
            io::Error::other("Owner enrollment database is unavailable or misconfigured")
        })?;
        app = app.merge(pos_api::owner_enrollment::routes(OwnerEnrollment::new(
            store, mail,
        )));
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
