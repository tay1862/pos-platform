//! Scoped reads of the authoritative catalog and validated sale lines.

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision},
    catalog::{CatalogLine, CatalogResult, SaleItem, SalesCatalog},
};
use serde_json::Value;
use uuid::Uuid;

use super::{StoreAuthorization, Target, unavailable};

pub mod editing;
pub mod inspection;

impl StoreAuthorization<'_> {
    pub async fn sales_catalog(&mut self) -> CatalogResult<SalesCatalog> {
        self.read_sales_catalog(None).await
    }

    pub async fn resolve_sale_item(
        &mut self,
        expected_catalog_version: i64,
        item: &SaleItem,
    ) -> CatalogResult<CatalogLine> {
        self.read_sales_catalog(Some(item.product_id))
            .await?
            .resolve(expected_catalog_version, item)
    }

    pub(super) async fn read_sales_catalog(
        &mut self,
        product: Option<Uuid>,
    ) -> CatalogResult<SalesCatalog> {
        if self
            .check(Capability::CatalogRead, Target::Store, None)
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        // Read the branch revision and every projected row in one database snapshot.
        let payload: Option<Value> = sqlx::query_scalar(include_str!("catalog/sales_catalog.sql"))
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(self.actor.membership_id)
            .bind(self.actor.permission_epoch)
            .bind(self.actor.device_id)
            .bind(product)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        serde_json::from_value(payload.ok_or(AuthError::Rejected)?)
            .map_err(|_| AuthError::Unavailable.into())
    }
}
