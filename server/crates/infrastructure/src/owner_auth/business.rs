//! Read-only business selection before a branch is selected.
use pos_application::authentication::{AuthError, OpaqueToken, Result};
use serde::Serialize;
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use super::{PgOwnerAuth, lock_family, unavailable};

#[derive(Serialize)]
pub struct OwnerBusiness {
    pub id: Uuid,
    pub name: String,
    pub default_locale: String,
}

#[derive(Serialize)]
pub struct OwnerBusinessStore {
    pub id: Uuid,
    pub name: String,
    pub currency: String,
    pub timezone: String,
    pub day_cutoff: String,
}

#[derive(Serialize)]
pub struct BusinessPage<T> {
    pub items: Vec<T>,
    pub next_after: Option<Uuid>,
}

fn page<T>(mut items: Vec<T>, limit: u16, id: impl Fn(&T) -> Uuid) -> BusinessPage<T> {
    let next_after = if items.len() > usize::from(limit) {
        items.pop();
        items.last().map(id)
    } else {
        None
    };
    BusinessPage { items, next_after }
}

fn page_limit(after: Option<Uuid>, limit: u16) -> Result<i32> {
    if after.is_some_and(|id| id.is_nil()) || !(1..=100).contains(&limit) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(i32::from(limit) + 1)
}

impl PgOwnerAuth {
    async fn business_transaction(&self, access: &str) -> Result<Transaction<'_, Postgres>> {
        let hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_family(&mut tx, &hash, false)
            .await?
            .ok_or(AuthError::Rejected)?;
        sqlx::query("SELECT set_config('app.owner_session_digest',encode($1,'hex'),true)")
            .bind(hash.as_slice())
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
        let account: Option<Uuid> =
            sqlx::query_scalar("SELECT pos_private.owner_business_account()")
                .fetch_one(tx.as_mut())
                .await
                .map_err(unavailable)?;
        account.ok_or(AuthError::Rejected)?;
        Ok(tx)
    }

    pub async fn owner_businesses(
        &self,
        access: &str,
        after: Option<Uuid>,
        limit: u16,
    ) -> Result<BusinessPage<OwnerBusiness>> {
        let size = page_limit(after, limit)?;
        let mut tx = self.business_transaction(access).await?;
        let rows: Vec<(Uuid, String, String)> = sqlx::query_as(
            "SELECT id,name,default_locale FROM pos_private.list_owner_businesses($1,$2)",
        )
        .bind(after)
        .bind(size)
        .fetch_all(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(page(
            rows.into_iter()
                .map(|(id, name, default_locale)| OwnerBusiness {
                    id,
                    name,
                    default_locale,
                })
                .collect(),
            limit,
            |item| item.id,
        ))
    }

    pub async fn owner_business_stores(
        &self,
        access: &str,
        tenant: Uuid,
        after: Option<Uuid>,
        limit: u16,
    ) -> Result<BusinessPage<OwnerBusinessStore>> {
        if tenant.is_nil() {
            return Err(AuthError::InvalidRequest);
        }
        let size = page_limit(after, limit)?;
        let mut tx = self.business_transaction(access).await?;
        let rows: Vec<(Uuid, String, String, String, String)> = sqlx::query_as(
            "SELECT id,name,currency,timezone,day_cutoff FROM pos_private.list_owner_business_stores($1,$2,$3)",
        )
        .bind(tenant)
        .bind(after)
        .bind(size)
        .fetch_all(tx.as_mut())
        .await
        .map_err(|error| {
            if error.as_database_error().and_then(|e| e.code()).as_deref() == Some("42501") {
                AuthError::Forbidden
            } else {
                unavailable(error)
            }
        })?;
        tx.commit().await.map_err(unavailable)?;
        Ok(page(
            rows.into_iter()
                .map(
                    |(id, name, currency, timezone, day_cutoff)| OwnerBusinessStore {
                        id,
                        name,
                        currency,
                        timezone,
                        day_cutoff,
                    },
                )
                .collect(),
            limit,
            |item| item.id,
        ))
    }
}
