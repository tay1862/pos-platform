//! Active store assignments derived from an authenticated Owner.

use pos_application::authentication::{AuthError, Result};
use serde::Serialize;
use uuid::Uuid;

use super::{PgOwnerAuth, unavailable};

#[derive(Serialize)]
pub struct OwnerStoreChoice {
    tenant_id: Uuid,
    store_id: Uuid,
    tenant_name: String,
    store_name: String,
}

#[derive(Serialize)]
pub struct OwnerStoreCursor {
    tenant_id: Uuid,
    store_id: Uuid,
}

#[derive(Serialize)]
pub struct OwnerStorePage {
    items: Vec<OwnerStoreChoice>,
    next: Option<OwnerStoreCursor>,
}

impl PgOwnerAuth {
    pub async fn store_choices(
        &self,
        access: &str,
        after: Option<(Uuid, Uuid)>,
        limit: u16,
    ) -> Result<OwnerStorePage> {
        let identity = self.identify(access).await?;
        if !(1..=100).contains(&limit) {
            return Err(AuthError::InvalidRequest);
        }
        let (tenant, store) = after
            .map(|(tenant, store)| (Some(tenant), Some(store)))
            .unwrap_or_default();
        let rows: Vec<(Uuid, Uuid, String, String)> = sqlx::query_as(
            "SELECT tenant_id,store_id,tenant_name,store_name
             FROM pos_private.owner_store_choices($1,$2,$3,$4) ORDER BY tenant_id,store_id",
        )
        .bind(identity.user_id)
        .bind(tenant)
        .bind(store)
        .bind(i64::from(limit) + 1)
        .fetch_all(&self.pool)
        .await
        .map_err(unavailable)?;
        let page_size = usize::from(limit);
        let next = rows.get(page_size).map(|_| {
            let (tenant_id, store_id, _, _) = &rows[page_size - 1];
            OwnerStoreCursor {
                tenant_id: *tenant_id,
                store_id: *store_id,
            }
        });
        let items = rows
            .into_iter()
            .take(page_size)
            .map(
                |(tenant_id, store_id, tenant_name, store_name)| OwnerStoreChoice {
                    tenant_id,
                    store_id,
                    tenant_name,
                    store_name,
                },
            )
            .collect();
        Ok(OwnerStorePage { items, next })
    }
}
