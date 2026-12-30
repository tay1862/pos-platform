//! Adapters for persistent storage and external transports.

use std::time::Duration;

use sqlx::{Error, PgPool, postgres::PgPoolOptions};
use tokio::time::timeout;

#[derive(Clone)]
pub struct Postgres {
    pool: PgPool,
}

impl Postgres {
    pub(crate) fn from_pool(pool: PgPool) -> Self {
        Self { pool }
    }

    pub fn connect_lazy(database_url: &str) -> Result<Self, Error> {
        let pool = PgPoolOptions::new()
            .max_connections(5)
            .connect_lazy(database_url)?;
        Ok(Self { pool })
    }

    pub async fn is_ready(&self) -> bool {
        let probe = sqlx::query_scalar::<_, i32>("SELECT 1");
        matches!(
            timeout(Duration::from_secs(2), probe.fetch_one(&self.pool)).await,
            Ok(Ok(1))
        )
    }
}

pub mod authorization;
pub mod device_auth;
pub mod owner_auth;
pub mod owner_enrollment;
pub mod product_media;
pub mod product_media_storage;
