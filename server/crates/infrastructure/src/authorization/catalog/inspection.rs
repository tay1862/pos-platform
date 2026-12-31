//! Catalog configuration reads for the signed-in Owner.

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision},
    catalog::{
        CatalogError, CatalogResult,
        editing::{MAX_PRODUCT_SEARCH_CHARS, ProductListQuery},
    },
};
use serde::Serialize;
use serde_json::Value;
use uuid::Uuid;

use crate::authorization::{StoreAuthorization, Target, unavailable};

#[derive(Clone, Copy)]
pub enum CatalogResource {
    Category,
    Product,
    ModifierGroup,
    Tax,
}

#[derive(Serialize)]
pub struct CatalogPage {
    pub items: Vec<Value>,
    pub next: Option<Uuid>,
}

fn catalog_page(mut rows: Vec<(Uuid, Value)>, limit: u16) -> CatalogPage {
    let next = if rows.len() > usize::from(limit) {
        rows.pop();
        rows.last().map(|(id, _)| *id)
    } else {
        None
    };
    CatalogPage {
        items: rows.into_iter().map(|(_, value)| value).collect(),
        next,
    }
}

impl StoreAuthorization<'_> {
    pub async fn catalog_resources(
        &mut self,
        resource: CatalogResource,
        after: Option<Uuid>,
        limit: u16,
    ) -> CatalogResult<CatalogPage> {
        self.require_catalog_management(Capability::CatalogWrite)
            .await?;
        if !(1..=100).contains(&limit) {
            return Err(AuthError::InvalidRequest.into());
        }
        let rows = self
            .read_configuration(resource, after, None, i64::from(limit) + 1)
            .await?;
        Ok(catalog_page(rows, limit))
    }

    pub async fn catalog_product_page(
        &mut self,
        query: &ProductListQuery,
    ) -> CatalogResult<CatalogPage> {
        self.require_catalog_management(Capability::CatalogWrite)
            .await?;
        let limit = query.limit.unwrap_or(25);
        if !(1..=100).contains(&limit)
            || query.category_id.is_some_and(|id| id.is_nil())
            || query.query.as_deref().is_some_and(|value| {
                value.chars().count() > MAX_PRODUCT_SEARCH_CHARS
                    || value.chars().any(char::is_control)
            })
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let rows = self
            .read_products(query, None, i64::from(limit) + 1)
            .await?;
        Ok(catalog_page(rows, limit))
    }

    pub async fn catalog_resource(
        &mut self,
        resource: CatalogResource,
        id: Uuid,
    ) -> CatalogResult<Value> {
        self.require_catalog_management(Capability::CatalogWrite)
            .await?;
        self.read_configuration(resource, None, Some(id), 1)
            .await?
            .pop()
            .map(|(_, value)| value)
            .ok_or(CatalogError::NotFound)
    }

    pub async fn catalog_routes(&mut self) -> CatalogResult<Value> {
        self.require_catalog_management(Capability::RoutingManage)
            .await?;
        sqlx::query_scalar(
            "SELECT jsonb_build_object(
                 'stations', COALESCE((
                     SELECT jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active,'version',version) ORDER BY id)
                     FROM pos.stations WHERE (tenant_id,store_id) = ($1,$2)
                 ), '[]'::jsonb),
                 'category_routes', COALESCE((
                     SELECT jsonb_agg(jsonb_build_object('target_id',category_id,'station_id',station_id,
                         'production_required',production_required,'version',version) ORDER BY category_id)
                     FROM pos.category_station_routes WHERE (tenant_id,store_id) = ($1,$2)
                 ), '[]'::jsonb),
                 'product_routes', COALESCE((
                     SELECT jsonb_agg(jsonb_build_object('target_id',product_id,'station_id',station_id,
                         'production_required',production_required,'inherit_category',inherit_category,'version',version) ORDER BY product_id)
                     FROM pos.product_station_routes WHERE (tenant_id,store_id) = ($1,$2)
                 ), '[]'::jsonb)
             )",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id)
            .fetch_one(self.tx.as_mut()).await.map_err(|error| unavailable(error).into())
    }

    async fn require_catalog_management(&mut self, capability: Capability) -> CatalogResult<()> {
        if self.check(capability, Target::Store, None).await? != Decision::Allowed {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn read_configuration(
        &mut self,
        resource: CatalogResource,
        after: Option<Uuid>,
        only: Option<Uuid>,
        limit: i64,
    ) -> CatalogResult<Vec<(Uuid, Value)>> {
        let query = match resource {
            CatalogResource::Category => "SELECT c.id, jsonb_build_object('id',c.id,'name',c.name,'sort_order',c.sort_order,
                    'archived',c.archived_at IS NOT NULL,'version',c.version)
                 FROM pos.categories c WHERE c.tenant_id = $1 AND ($2::uuid IS NULL OR c.id > $2)
                    AND ($3::uuid IS NULL OR c.id = $3) ORDER BY c.id LIMIT $4",
            CatalogResource::Product => {
                return self.read_products(&ProductListQuery { after, ..ProductListQuery::default() }, only, limit).await;
            }
            CatalogResource::ModifierGroup => "SELECT g.id, jsonb_build_object('id',g.id,'name',g.name,
                    'min_select',g.min_select,'max_select',g.max_select,'version',g.version,'options',COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,'price_delta_lak',o.price_delta,
                            'active',o.active) ORDER BY o.sort_order,o.id)
                        FROM pos.modifier_options o WHERE (o.tenant_id,o.group_id) = (g.tenant_id,g.id)
                    ),'[]'::jsonb))
                 FROM pos.modifier_groups g WHERE g.tenant_id = $1 AND ($2::uuid IS NULL OR g.id > $2)
                    AND ($3::uuid IS NULL OR g.id = $3) ORDER BY g.id LIMIT $4",
            CatalogResource::Tax => "SELECT t.id, jsonb_build_object('id',t.id,'name',t.name,'rate_bps',t.rate_bps,
                    'inclusive',t.inclusive,'rounding_policy',t.rounding_policy,'version',t.version)
                 FROM pos.tax_profiles t WHERE t.tenant_id = $1 AND ($2::uuid IS NULL OR t.id > $2)
                    AND ($3::uuid IS NULL OR t.id = $3) ORDER BY t.id LIMIT $4",
        };
        sqlx::query_as(query)
            .bind(self.actor.tenant_id)
            .bind(after)
            .bind(only)
            .bind(limit)
            .fetch_all(self.tx.as_mut())
            .await
            .map_err(|error| unavailable(error).into())
    }

    async fn read_products(
        &mut self,
        query: &ProductListQuery,
        only: Option<Uuid>,
        limit: i64,
    ) -> CatalogResult<Vec<(Uuid, Value)>> {
        let search = query
            .query
            .as_deref()
            .map(str::trim)
            .filter(|term| !term.is_empty());
        sqlx::query_as(
            "SELECT p.id, jsonb_build_object('id',p.id,'name',p.name,'sku',p.normalized_sku,
                    'category_id',p.category_id,'barcode',p.barcode,'image_key',p.image_key,
                    'base_price_lak',p.base_price,'tax_profile_id',p.tax_profile_id,
                    'archived',p.archived_at IS NOT NULL,'version',p.version,
                    'branch',jsonb_build_object('version',COALESCE(sp.version,0),
                        'price_override_lak',sp.price_override,'available',COALESCE(sp.availability,true)),
                    'modifier_group_ids',COALESCE((
                        SELECT jsonb_agg(group_id ORDER BY sort_order,group_id) FROM pos.product_modifier_groups
                        WHERE (tenant_id,product_id) = (p.tenant_id,p.id)
                    ),'[]'::jsonb))
                 FROM pos.products p
                 LEFT JOIN pos.store_products sp ON (sp.tenant_id,sp.product_id) = (p.tenant_id,p.id)
                    AND sp.store_id = current_setting('app.store_id')::uuid
                 WHERE p.tenant_id = $1 AND ($2::uuid IS NULL OR p.id > $2)
                    AND ($3::uuid IS NULL OR p.id = $3)
                    AND ($5::text IS NULL OR strpos(lower(p.name),lower($5)) > 0
                        OR strpos(lower(p.normalized_sku),lower($5)) > 0
                        OR strpos(p.barcode,$5) > 0)
                    AND ($6::uuid IS NULL OR p.category_id = $6)
                    AND ($7::boolean IS NULL OR (p.archived_at IS NOT NULL) = $7)
                    AND ($8::boolean IS NULL OR COALESCE(sp.availability,true) = $8)
                 ORDER BY p.id LIMIT $4",
        )
        .bind(self.actor.tenant_id)
        .bind(query.after)
        .bind(only)
        .bind(limit)
        .bind(search)
        .bind(query.category_id)
        .bind(query.archived)
        .bind(query.available)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(|error| unavailable(error).into())
    }
}
