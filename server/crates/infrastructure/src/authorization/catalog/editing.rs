//! Versioned, idempotent writes to the selected catalog scope.

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision},
    catalog::{
        CatalogError, CatalogResult, MAX_LAK,
        editing::{
            BulkProductUpdate, CatalogChange, CategoryInput, ModifierGroupInput, ProductInput,
            RouteInput, RouteTarget, TaxInput,
        },
    },
};
use serde::Serialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::authorization::{StoreAuthorization, Target, unavailable};

#[derive(Serialize)]
pub struct SavedCatalogResource {
    pub id: Uuid,
    pub version: i64,
}

impl StoreAuthorization<'_> {
    pub async fn save_catalog_resource(
        &mut self,
        command: Uuid,
        id: Uuid,
        expected: i64,
        mut change: CatalogChange,
        request_id: Uuid,
    ) -> CatalogResult<SavedCatalogResource> {
        let version = expected
            .checked_add(1)
            .filter(|version| (1..=MAX_LAK).contains(version))
            .ok_or(AuthError::InvalidRequest)?;
        if command.is_nil() || id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        change.normalize()?;
        let capability = change.capability();
        self.authorize_catalog_change(capability).await?;
        let result = SavedCatalogResource { id, version };
        let action = change.action();
        let canonical =
            serde_json::to_vec(&(id, expected, &change)).map_err(|_| AuthError::Unavailable)?;
        let hash = Sha256::digest(canonical);
        let reserved = self
            .reserve_catalog_command(command, action, &hash, &result)
            .await?;
        if !reserved {
            self.authorize_catalog_change(capability).await?;
            return Ok(result);
        }

        // Serialize catalog edits in a tenant before locking or writing individual resources.
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text, 2026122804))")
            .bind(self.actor.tenant_id)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.authorize_catalog_change(capability).await?;
        // The CATALOG configuration gate covers prospective CatalogWrite.
        // Operational availability and station routing keep their own
        // existing capabilities; do not interrupt a restaurant's sold-out
        // handling or change PRODUCTION entitlement policy in this slice.
        let guarded = capability == Capability::CatalogWrite;
        if guarded {
            self.require_catalog_write_entitlement().await?;
        }
        let saved = match change {
            CatalogChange::Category(data) => self.save_category(id, expected, data).await?,
            CatalogChange::Product(data) => self.save_product(id, expected, data).await?,
            CatalogChange::Tax(data) => self.save_tax(id, expected, data).await?,
            CatalogChange::ModifierGroup(data) => self.save_modifiers(id, expected, data).await?,
            CatalogChange::BranchPrice(data) => {
                self.save_branch_product(id, expected, data.value(), None)
                    .await?
            }
            CatalogChange::Availability(data) => {
                self.save_branch_product(id, expected, None, Some(data.available))
                    .await?
            }
            CatalogChange::Route { target, route } => {
                self.save_route(id, expected, target, route).await?
            }
        };
        if saved != version {
            return Err(AuthError::Unavailable.into());
        }
        self.audit_catalog_change(&result, expected, action, request_id)
            .await?;
        sqlx::query("SELECT pos_private.append_catalog_update($1,$2)")
            .bind(result.id)
            .bind(action)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.authorize_catalog_change(capability).await?;
        if guarded {
            self.require_catalog_write_entitlement().await?;
        }
        Ok(result)
    }

    async fn authorize_catalog_change(&mut self, capability: Capability) -> CatalogResult<()> {
        if self.check(capability, Target::Store, None).await? != Decision::Allowed {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn reserve_catalog_command<T: Serialize>(
        &mut self,
        command: Uuid,
        action: &str,
        hash: &[u8],
        result: &T,
    ) -> CatalogResult<bool> {
        let receipt = serde_json::to_value(result).map_err(|_| AuthError::Unavailable)?;
        let inserted = sqlx::query(
            "INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
             VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (tenant_id,command_id) DO NOTHING",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(self.actor.membership_id)
        .bind(command).bind(action).bind(hash).bind(&receipt)
        .execute(self.tx.as_mut()).await.map_err(unavailable)?;
        if inserted.rows_affected() == 1 {
            return Ok(true);
        }
        let prior: Option<(Vec<u8>, Value)> = sqlx::query_as(
            "SELECT request_hash,result FROM pos.processed_commands
             WHERE (tenant_id,store_id,actor_id,command_id,action) = ($1,$2,$3,$4,$5)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(self.actor.membership_id)
        .bind(command)
        .bind(action)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if !prior.is_some_and(|(digest, stored)| digest == hash && stored == receipt) {
            return Err(AuthError::Conflict.into());
        }
        Ok(false)
    }

    async fn save_category(
        &mut self,
        id: Uuid,
        expected: i64,
        data: CategoryInput,
    ) -> CatalogResult<i64> {
        let version: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.categories (tenant_id,id,name,sort_order,archived_at)
                 SELECT $1,$2,$4,$5,CASE WHEN $6 THEN clock_timestamp() END WHERE $3::bigint = 0
                 ON CONFLICT (tenant_id,id) DO NOTHING RETURNING version
             ), updated AS (
                 UPDATE pos.categories SET name = $4, sort_order = $5, version = version + 1,
                     archived_at = CASE WHEN $6 THEN COALESCE(archived_at,clock_timestamp()) END
                 WHERE (tenant_id,id,version) = ($1,$2,$3) AND $3 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
        )
        .bind(self.actor.tenant_id)
        .bind(id)
        .bind(expected)
        .bind(data.name)
        .bind(data.sort_order)
        .bind(data.archived)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(write_error)?;
        version.ok_or(CatalogError::VersionConflict)
    }

    async fn save_product(
        &mut self,
        id: Uuid,
        expected: i64,
        data: ProductInput,
    ) -> CatalogResult<i64> {
        // Image creation/attachment is a separate server-managed media
        // operation. Generic product forms can retain the exact existing key
        // or explicitly clear it, but cannot introduce any arbitrary path.
        if let Some(media) = &data.image_key {
            if expected == 0 {
                return Err(CatalogError::CatalogRuleViolation);
            }
            let previous: Option<Option<String>> = sqlx::query_scalar(
                "SELECT image_key FROM pos.products WHERE (tenant_id,id,version)=($1,$2,$3)",
            )
            .bind(self.actor.tenant_id)
            .bind(id)
            .bind(expected)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            if previous.ok_or(CatalogError::VersionConflict)?.as_ref() != Some(media) {
                return Err(CatalogError::CatalogRuleViolation);
            }
        }
        if let Some(profile) = data.tax_profile_id {
            let row: Option<(i64, i32, bool, String)> = sqlx::query_as(
                "SELECT version,rate_bps,inclusive,rounding_policy FROM pos.tax_profiles
                 WHERE (tenant_id,id)=($1,$2) FOR SHARE",
            )
            .bind(self.actor.tenant_id)
            .bind(profile)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            let (version, rate, inclusive, rounding) = row.ok_or(CatalogError::NotFound)?;
            pos_application::finance::TaxPolicySnapshot::from_catalog_fields(
                profile, version, rate, inclusive, &rounding,
            )
            .map_err(|_| CatalogError::CatalogRuleViolation)?;
        }
        let version: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,barcode,
                                           base_price,tax_profile_id,image_key,archived_at)
                 SELECT $1,$2,$4,$5,lower(btrim($6)),$7,$8,$9,$10,
                     CASE WHEN $11 THEN clock_timestamp() END WHERE $3::bigint = 0
                 ON CONFLICT (tenant_id,id) DO NOTHING RETURNING version
             ), updated AS (
                 UPDATE pos.products SET category_id = $4, name = $5, normalized_sku = lower(btrim($6)),
                     barcode = $7, base_price = $8, tax_profile_id = $9, image_key = $10,
                     archived_at = CASE WHEN $11 THEN COALESCE(archived_at,clock_timestamp()) END,
                     version = version + 1
                 WHERE (tenant_id,id,version) = ($1,$2,$3) AND $3 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
        )
        .bind(self.actor.tenant_id).bind(id).bind(expected).bind(data.category_id).bind(data.name)
        .bind(data.sku).bind(data.barcode).bind(data.base_price_lak).bind(data.tax_profile_id)
        .bind(data.image_key).bind(data.archived).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        let version = version.ok_or(CatalogError::VersionConflict)?;
        sqlx::query(
            "DELETE FROM pos.product_modifier_groups WHERE (tenant_id,product_id) = ($1,$2)
             AND NOT (group_id = ANY($3::uuid[]))",
        )
        .bind(self.actor.tenant_id)
        .bind(id)
        .bind(&data.modifier_group_ids)
        .execute(self.tx.as_mut())
        .await
        .map_err(write_error)?;
        sqlx::query(
            "INSERT INTO pos.product_modifier_groups AS link (tenant_id,product_id,group_id,sort_order)
             SELECT $1,$2,group_id,ordinality::integer - 1 FROM unnest($3::uuid[]) WITH ORDINALITY AS groups(group_id,ordinality)
             ON CONFLICT (tenant_id,product_id,group_id) DO UPDATE SET sort_order = EXCLUDED.sort_order
             WHERE link.sort_order IS DISTINCT FROM EXCLUDED.sort_order",
        )
        .bind(self.actor.tenant_id).bind(id).bind(&data.modifier_group_ids)
        .execute(self.tx.as_mut()).await.map_err(write_error)?;
        Ok(version)
    }

    async fn save_tax(&mut self, id: Uuid, expected: i64, tax: TaxInput) -> CatalogResult<i64> {
        let version: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.tax_profiles (tenant_id,id,name,rate_bps,inclusive,rounding_policy)
                 SELECT $1,$2,$4,$5,$6,$7 WHERE $3::bigint = 0
                 ON CONFLICT (tenant_id,id) DO NOTHING RETURNING version
             ), updated AS (
                 UPDATE pos.tax_profiles SET name = $4,rate_bps = $5,inclusive = $6,rounding_policy = $7,version = version + 1
                 WHERE (tenant_id,id,version) = ($1,$2,$3) AND $3 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
        )
        .bind(self.actor.tenant_id).bind(id).bind(expected).bind(tax.name).bind(tax.rate_bps)
        .bind(tax.inclusive).bind(tax.rounding_policy).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        version.ok_or(CatalogError::VersionConflict)
    }

    async fn save_modifiers(
        &mut self,
        id: Uuid,
        expected: i64,
        group: ModifierGroupInput,
    ) -> CatalogResult<i64> {
        let version: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.modifier_groups (tenant_id,id,name,min_select,max_select)
                 SELECT $1,$2,$4,$5,$6 WHERE $3::bigint = 0
                 ON CONFLICT (tenant_id,id) DO NOTHING RETURNING version
             ), updated AS (
                 UPDATE pos.modifier_groups SET name = $4,min_select = $5,max_select = $6,version = version + 1
                 WHERE (tenant_id,id,version) = ($1,$2,$3) AND $3 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
        )
        .bind(self.actor.tenant_id).bind(id).bind(expected).bind(group.name).bind(group.min_select)
        .bind(group.max_select).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        let version = version.ok_or(CatalogError::VersionConflict)?;
        let option_ids: Vec<Uuid> = group.options.iter().map(|option| option.id).collect();
        sqlx::query(
            "UPDATE pos.modifier_options SET active = false
             WHERE (tenant_id,group_id) = ($1,$2) AND active AND NOT (id = ANY($3::uuid[]))",
        )
        .bind(self.actor.tenant_id)
        .bind(id)
        .bind(option_ids)
        .execute(self.tx.as_mut())
        .await
        .map_err(write_error)?;
        for (position, option) in group.options.into_iter().enumerate() {
            let position = i32::try_from(position).map_err(|_| AuthError::InvalidRequest)?;
            let changed = sqlx::query(
                "INSERT INTO pos.modifier_options AS existing (tenant_id,id,group_id,name,price_delta,active,sort_order)
                 VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (tenant_id,id) DO UPDATE
                 SET name = EXCLUDED.name,price_delta = EXCLUDED.price_delta,active = EXCLUDED.active,sort_order = EXCLUDED.sort_order
                 WHERE existing.group_id = EXCLUDED.group_id",
            ).bind(self.actor.tenant_id).bind(option.id).bind(id).bind(option.name)
                .bind(option.price_delta_lak).bind(option.active).bind(position)
                .execute(self.tx.as_mut()).await.map_err(write_error)?;
            if changed.rows_affected() != 1 {
                return Err(CatalogError::CatalogRuleViolation);
            }
        }
        Ok(version)
    }

    async fn save_branch_product(
        &mut self,
        id: Uuid,
        expected: i64,
        price: Option<i64>,
        availability: Option<bool>,
    ) -> CatalogResult<i64> {
        let active: bool = sqlx::query_scalar(
            "SELECT EXISTS (
                 SELECT 1 FROM pos.products p JOIN pos.categories c ON (c.tenant_id,c.id) = (p.tenant_id,p.category_id)
                 WHERE (p.tenant_id,p.id) = ($1,$2) AND p.archived_at IS NULL AND c.archived_at IS NULL
             )",
        ).bind(self.actor.tenant_id).bind(id).fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if !active {
            return Err(CatalogError::ProductUnavailable);
        }
        let version: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.store_products (tenant_id,store_id,product_id,price_override,availability)
                 SELECT $1,$2,$3,$5,COALESCE($6::boolean,true) WHERE $4::bigint = 0
                 ON CONFLICT (tenant_id,store_id,product_id) DO NOTHING RETURNING version
             ), updated AS (
                 UPDATE pos.store_products SET
                     price_override = CASE WHEN $6 IS NULL THEN $5::bigint ELSE price_override END,
                     availability = COALESCE($6,availability), version = version + 1
                 WHERE (tenant_id,store_id,product_id,version) = ($1,$2,$3,$4) AND $4 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id).bind(expected)
        .bind(price).bind(availability).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        version.ok_or(CatalogError::VersionConflict)
    }

    async fn save_route(
        &mut self,
        id: Uuid,
        expected: i64,
        target: RouteTarget,
        route: RouteInput,
    ) -> CatalogResult<i64> {
        let station = match route {
            RouteInput::Station { station_id } => {
                let active: Option<Uuid> = sqlx::query_scalar(
                    "SELECT id FROM pos.stations
                     WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND active
                     FOR SHARE",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(station_id)
                .fetch_optional(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
                Some(active.ok_or(CatalogError::NotFound)?)
            }
            _ => None,
        };
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        let version: Option<i64> = match target {
            RouteTarget::Category => sqlx::query_scalar(
                "WITH created AS (
                     INSERT INTO pos.category_station_routes (tenant_id,store_id,category_id,station_id,production_required)
                     SELECT $1,$2,$3,$5,$5::uuid IS NOT NULL WHERE $4::bigint = 0
                     ON CONFLICT (tenant_id,store_id,category_id) DO NOTHING RETURNING version
                 ), updated AS (
                     UPDATE pos.category_station_routes SET station_id = $5,production_required = ($5::uuid IS NOT NULL),version = version + 1
                     WHERE (tenant_id,store_id,category_id,version) = ($1,$2,$3,$4) AND $4 > 0 RETURNING version
                 ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
            ).bind(tenant).bind(store).bind(id).bind(expected).bind(station)
                .fetch_one(self.tx.as_mut()).await.map_err(write_error)?,
            RouteTarget::Product => sqlx::query_scalar(
                "WITH created AS (
                     INSERT INTO pos.product_station_routes
                         (tenant_id,store_id,product_id,station_id,production_required,inherit_category)
                     SELECT $1,$2,$3,$5,$5::uuid IS NOT NULL,$6 WHERE $4::bigint = 0
                     ON CONFLICT (tenant_id,store_id,product_id) DO NOTHING RETURNING version
                 ), updated AS (
                     UPDATE pos.product_station_routes SET station_id = $5,production_required = ($5::uuid IS NOT NULL),
                         inherit_category = $6,version = version + 1
                     WHERE (tenant_id,store_id,product_id,version) = ($1,$2,$3,$4) AND $4 > 0 RETURNING version
                 ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))",
            ).bind(tenant).bind(store).bind(id).bind(expected).bind(station)
                .bind(matches!(route, RouteInput::InheritCategory))
                .fetch_one(self.tx.as_mut()).await.map_err(write_error)?,
        };
        version.ok_or(CatalogError::VersionConflict)
    }

    async fn audit_catalog_change(
        &mut self,
        saved: &SavedCatalogResource,
        expected: i64,
        action: &str,
        request: Uuid,
    ) -> CatalogResult<()> {
        sqlx::query(
            "INSERT INTO pos.audit_events (tenant_id,store_id,id,actor_id,device_id,action,target_type,target_id,request_id,before_redacted,after_redacted)
             VALUES ($1,$2,$3,$4,$5,$6,'CATALOG',$7,$8,$9,$10)",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(Uuid::new_v4()).bind(self.actor.membership_id)
        .bind(self.actor.device_id).bind(action).bind(saved.id).bind(request)
        .bind((expected > 0).then(|| json!({"version": expected})))
        .bind(json!({"version": saved.version})).execute(self.tx.as_mut()).await.map_err(unavailable)?;
        Ok(())
    }
}

fn write_error(error: sqlx::Error) -> CatalogError {
    match error
        .as_database_error()
        .and_then(|error| error.code())
        .as_deref()
    {
        Some("23503") => CatalogError::NotFound,
        Some("23505" | "23514") => CatalogError::CatalogRuleViolation,
        _ => AuthError::Unavailable.into(),
    }
}

#[derive(Serialize)]
pub struct BulkProductIssue {
    pub id: Uuid,
    pub code: &'static str,
}
pub enum BulkProductOutcome {
    Applied(Vec<SavedCatalogResource>),
    Rejected(Vec<BulkProductIssue>),
}
impl StoreAuthorization<'_> {
    pub async fn bulk_update_products(
        &mut self,
        mut input: BulkProductUpdate,
        request: Uuid,
    ) -> CatalogResult<BulkProductOutcome> {
        input.normalize()?;
        self.authorize_catalog_change(Capability::CatalogWrite)
            .await?;
        let result: Vec<_> = input
            .rows
            .iter()
            .map(|r| SavedCatalogResource {
                id: r.id,
                version: r.expected_version + 1,
            })
            .collect();
        let hash = Sha256::digest(serde_json::to_vec(&input).map_err(|_| AuthError::Unavailable)?);
        let reserved = self
            .reserve_catalog_command(
                input.command_id,
                "catalog.products_bulk_updated",
                &hash,
                &json!({"items": &result}),
            )
            .await?;
        if !reserved {
            self.authorize_catalog_change(Capability::CatalogWrite)
                .await?;
            return Ok(BulkProductOutcome::Applied(result));
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text,2026122804))")
            .bind(self.actor.tenant_id)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.authorize_catalog_change(Capability::CatalogWrite)
            .await?;
        // A pure branch availability batch is operational, but a mixed
        // price/availability batch or any shared configuration edit is gated.
        let guarded = !input.patch.is_branch() || input.patch.branch_price.is_some();
        if guarded {
            self.require_catalog_write_entitlement().await?;
        }
        if input.patch.is_branch() {
            let outcome = self.apply_bulk_branch(input, result, request).await?;
            if guarded {
                self.require_catalog_write_entitlement().await?;
            }
            return Ok(outcome);
        }
        if let Some(category) = input.patch.category_id {
            let exists: Option<Uuid> = sqlx::query_scalar(
                "SELECT id FROM pos.categories WHERE (tenant_id,id)=($1,$2) FOR SHARE",
            )
            .bind(self.actor.tenant_id)
            .bind(category)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            if exists.is_none() {
                return Err(CatalogError::NotFound);
            }
        }
        let mut issues = Vec::new();
        // All rows are checked and locked in a deterministic order before the
        // first update. A missing or inaccessible product is reported alike.
        for row in &input.rows {
            let current:Option<(i64,Option<Uuid>)>=sqlx::query_as("SELECT version,tax_profile_id FROM pos.products WHERE (tenant_id,id)=($1,$2) FOR UPDATE")
                .bind(self.actor.tenant_id).bind(row.id).fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
            let code = match current {
                None => Some("RESOURCE_NOT_FOUND"),
                Some((version, _)) if version != row.expected_version => Some("VERSION_CONFLICT"),
                Some((_, Some(profile))) => {
                    let current:Option<(i64,i32,bool,String)>=sqlx::query_as("SELECT version,rate_bps,inclusive,rounding_policy FROM pos.tax_profiles WHERE (tenant_id,id)=($1,$2) FOR SHARE")
                        .bind(self.actor.tenant_id).bind(profile).fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
                    if current.is_none_or(|(version, rate, inclusive, rounding)| {
                        pos_application::finance::TaxPolicySnapshot::from_catalog_fields(
                            profile, version, rate, inclusive, &rounding,
                        )
                        .is_err()
                    }) {
                        Some("BUSINESS_RULE_VIOLATION")
                    } else {
                        None
                    }
                }
                Some(_) => None,
            };
            if let Some(code) = code {
                issues.push(BulkProductIssue { id: row.id, code });
            }
        }
        if !issues.is_empty() {
            self.authorize_catalog_change(Capability::CatalogWrite)
                .await?;
            return Ok(BulkProductOutcome::Rejected(issues));
        }
        for (row, saved) in input.rows.iter().zip(&result) {
            let actual:Option<i64>=sqlx::query_scalar("UPDATE pos.products SET
                category_id=COALESCE($4,category_id),base_price=COALESCE($5,base_price),
                archived_at=CASE WHEN $6::boolean IS NULL THEN archived_at WHEN $6 THEN COALESCE(archived_at,clock_timestamp()) ELSE NULL END,
                version=version+1 WHERE (tenant_id,id,version)=($1,$2,$3) RETURNING version")
                .bind(self.actor.tenant_id).bind(row.id).bind(row.expected_version)
                .bind(input.patch.category_id).bind(input.patch.base_price_lak).bind(input.patch.archived)
                .fetch_optional(self.tx.as_mut()).await.map_err(write_error)?;
            if actual != Some(saved.version) {
                return Err(CatalogError::VersionConflict);
            }
            self.audit_catalog_change(
                saved,
                row.expected_version,
                "catalog.product_saved",
                request,
            )
            .await?;
            sqlx::query("SELECT pos_private.append_catalog_update($1,'catalog.product_saved')")
                .bind(row.id)
                .execute(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
        }
        self.authorize_catalog_change(Capability::CatalogWrite)
            .await?;
        self.require_catalog_write_entitlement().await?;
        Ok(BulkProductOutcome::Applied(result))
    }
    async fn apply_bulk_branch(
        &mut self,
        input: BulkProductUpdate,
        result: Vec<SavedCatalogResource>,
        request: Uuid,
    ) -> CatalogResult<BulkProductOutcome> {
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        let mut issues = Vec::new();
        for row in &input.rows {
            let active:Option<bool>=sqlx::query_scalar("SELECT p.archived_at IS NULL AND c.archived_at IS NULL
                FROM pos.products p JOIN pos.categories c ON (p.tenant_id,p.category_id)=(c.tenant_id,c.id)
                WHERE (p.tenant_id,p.id)=($1,$2) FOR SHARE OF p,c")
                .bind(tenant).bind(row.id).fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
            let code = match active {
                None => Some("RESOURCE_NOT_FOUND"),
                Some(false) => Some("BUSINESS_RULE_VIOLATION"),
                Some(true) => {
                    let version: Option<i64> = sqlx::query_scalar(
                        "SELECT version FROM pos.store_products
                        WHERE (tenant_id,store_id,product_id)=($1,$2,$3) FOR UPDATE",
                    )
                    .bind(tenant)
                    .bind(store)
                    .bind(row.id)
                    .fetch_optional(self.tx.as_mut())
                    .await
                    .map_err(unavailable)?;
                    (version.unwrap_or(0) != row.expected_version).then_some("VERSION_CONFLICT")
                }
            };
            if let Some(code) = code {
                issues.push(BulkProductIssue { id: row.id, code });
            }
        }
        if !issues.is_empty() {
            self.authorize_catalog_change(Capability::CatalogWrite)
                .await?;
            return Ok(BulkProductOutcome::Rejected(issues));
        }
        let has_price = input.patch.branch_price.is_some();
        let price = input
            .patch
            .branch_price
            .as_ref()
            .and_then(|value| value.value());
        let available = input.patch.available;
        let action = if has_price {
            "catalog.branch_price_saved"
        } else {
            "catalog.availability_saved"
        };
        for (row, saved) in input.rows.iter().zip(&result) {
            let actual:Option<i64>=sqlx::query_scalar("WITH created AS (
                INSERT INTO pos.store_products (tenant_id,store_id,product_id,price_override,availability)
                SELECT $1,$2,$3,$5,COALESCE($6::boolean,true) WHERE $4::bigint=0
                ON CONFLICT (tenant_id,store_id,product_id) DO NOTHING RETURNING version
            ), updated AS (
                UPDATE pos.store_products SET price_override=CASE WHEN $7 THEN $5 ELSE price_override END,
                    availability=COALESCE($6,availability),version=version+1
                WHERE (tenant_id,store_id,product_id,version)=($1,$2,$3,$4) AND $4>0 RETURNING version
            ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM updated))")
                .bind(tenant).bind(store).bind(row.id).bind(row.expected_version).bind(price)
                .bind(available).bind(has_price).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
            if actual != Some(saved.version) {
                return Err(CatalogError::VersionConflict);
            }
            self.audit_catalog_change(saved, row.expected_version, action, request)
                .await?;
            sqlx::query("SELECT pos_private.append_catalog_update($1,$2)")
                .bind(row.id)
                .bind(action)
                .execute(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
        }
        self.authorize_catalog_change(Capability::CatalogWrite)
            .await?;
        Ok(BulkProductOutcome::Applied(result))
    }
}

#[derive(Serialize)]
pub struct SavedProductMedia {
    pub id: Uuid,
    pub version: i64,
    pub image_key: String,
}
const MEDIA_ACTION: &str = "catalog.product_image_saved";

impl StoreAuthorization<'_> {
    async fn authorize_media_write(&mut self) -> CatalogResult<()> {
        if self.actor.role != pos_application::authorization::Role::Owner {
            return Err(AuthError::Forbidden.into());
        }
        self.authorize_catalog_change(Capability::CatalogWrite)
            .await?;
        self.require_recent_owner_for_ticket().await?;
        Ok(())
    }

    async fn require_catalog_write_entitlement(&mut self) -> CatalogResult<()> {
        use pos_application::entitlements::V1Module;
        // No commercial limit policy exists yet. Only explicitly initialized,
        // enabled baseline CATALOG with empty (unconfigured) limits qualifies
        // for a new configuration change/upload. Current authorized reads and
        // exact committed command recovery are separate.
        let allowed: Option<bool> = sqlx::query_scalar(
            "SELECT enabled AND limits='{}'::jsonb FROM pos.tenant_modules
             WHERE tenant_id=$1 AND module_key=$2",
        )
        .bind(self.actor.tenant_id)
        .bind(V1Module::Catalog.key())
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if allowed != Some(true) {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    /// Preflight before expensive storage. The command's stable asset ID makes
    /// exact retry possible; no database lock is held during network I/O.
    pub async fn media_upload_key(
        &mut self,
        product: Uuid,
        command: Uuid,
        expected: i64,
    ) -> CatalogResult<pos_application::catalog::media::ProductMediaKey> {
        self.authorize_media_write().await?;
        if !(1..MAX_LAK).contains(&expected) {
            return Err(AuthError::InvalidRequest.into());
        }
        let key = pos_application::catalog::media::ProductMediaKey::new(
            self.actor.tenant_id,
            product,
            command,
        )
        .ok_or(AuthError::InvalidRequest)?;
        let current: Option<(i64, bool)> = sqlx::query_as(
            "SELECT version,archived_at IS NOT NULL FROM pos.products WHERE (tenant_id,id)=($1,$2)",
        )
        .bind(self.actor.tenant_id)
        .bind(product)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (version, archived) = current.ok_or(CatalogError::NotFound)?;
        // A known selected-store command for another actor/action/target or
        // expected version is already a conflict, before any object I/O.
        // Exact source digest is still enforced by immutable storage and the
        // final durable command reservation; races remain detectable there.
        let prior: Option<(Uuid, String, Value)> = sqlx::query_as(
            "SELECT actor_id,action,result FROM pos.processed_commands
             WHERE (tenant_id,store_id,command_id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(command)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let replay = if let Some((actor, action, result)) = prior {
            if actor != self.actor.membership_id
                || action != MEDIA_ACTION
                || result != json!({"id":product,"version":expected+1,"image_key":key.thumbnail()})
            {
                return Err(AuthError::Conflict.into());
            }
            true
        } else {
            false
        };
        if !replay {
            self.require_catalog_write_entitlement().await?;
        }
        if !replay && archived {
            return Err(CatalogError::ProductUnavailable);
        }
        if !replay && version != expected {
            return Err(CatalogError::VersionConflict);
        }
        Ok(key)
    }

    /// Return an exact historical command receipt before any storage write.
    /// This also keeps replay stable when thumbnail preparation evolves or a
    /// current module becomes unavailable. No new reference is attached here.
    pub async fn recover_product_media(
        &mut self,
        product: Uuid,
        command: Uuid,
        expected: i64,
        key: pos_application::catalog::media::ProductMediaKey,
        source_digest: [u8; 32],
    ) -> CatalogResult<Option<SavedProductMedia>> {
        let scoped = self.media_upload_key(product, command, expected).await?;
        if scoped != key {
            return Err(AuthError::Forbidden.into());
        }
        let saved = SavedProductMedia {
            id: product,
            version: expected + 1,
            image_key: key.thumbnail(),
        };
        let canonical = serde_json::to_vec(&(product, expected, &saved.image_key, source_digest))
            .map_err(|_| AuthError::Unavailable)?;
        let digest = Sha256::digest(canonical);
        let prior: Option<(Vec<u8>, Value)> = sqlx::query_as(
            "SELECT request_hash,result FROM pos.processed_commands
              WHERE (tenant_id,store_id,actor_id,command_id,action)=($1,$2,$3,$4,$5)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(self.actor.membership_id)
        .bind(command)
        .bind(MEDIA_ACTION)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if let Some((hash, stored)) = prior {
            if hash != digest.as_slice() || stored != json!(saved) {
                return Err(AuthError::Conflict.into());
            }
            self.authorize_media_write().await?;
            return Ok(Some(saved));
        }
        // No current matching receipt: this is a prospective new operation.
        self.require_catalog_write_entitlement().await?;
        Ok(None)
    }

    /// Called only after both immutable objects exist. Recheck exact current
    /// scope, product and command before making the public catalog reference.
    pub async fn attach_product_media(
        &mut self,
        product: Uuid,
        command: Uuid,
        expected: i64,
        key: pos_application::catalog::media::ProductMediaKey,
        source_digest: [u8; 32],
        request: Uuid,
    ) -> CatalogResult<SavedProductMedia> {
        let scoped = self.media_upload_key(product, command, expected).await?;
        if scoped != key {
            return Err(AuthError::Forbidden.into());
        }
        let saved = SavedProductMedia {
            id: product,
            version: expected + 1,
            image_key: key.thumbnail(),
        };
        let canonical = serde_json::to_vec(&(product, expected, &saved.image_key, source_digest))
            .map_err(|_| AuthError::Unavailable)?;
        let digest = Sha256::digest(canonical);
        if !self
            .reserve_catalog_command(command, MEDIA_ACTION, &digest, &saved)
            .await?
        {
            self.authorize_media_write().await?;
            return Ok(saved);
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text, 2026122804))")
            .bind(self.actor.tenant_id)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.authorize_media_write().await?;
        // Recheck prospective new attach after the existing tenant catalog
        // serialization lock. Future administrative entitlement mutation must
        // share this lifecycle ordering before toggles are introduced.
        self.require_catalog_write_entitlement().await?;
        let version:Option<i64>=sqlx::query_scalar(
            "UPDATE pos.products SET image_key=$4,version=version+1 WHERE (tenant_id,id,version)=($1,$2,$3)
             AND archived_at IS NULL RETURNING version",
        ).bind(self.actor.tenant_id).bind(product).bind(expected).bind(&saved.image_key)
            .fetch_optional(self.tx.as_mut()).await.map_err(write_error)?;
        if version != Some(saved.version) {
            return Err(CatalogError::VersionConflict);
        }
        self.audit_catalog_change(
            &SavedCatalogResource {
                id: product,
                version: saved.version,
            },
            expected,
            MEDIA_ACTION,
            request,
        )
        .await?;
        // Reuse the existing tenant-wide product-change event contract.
        sqlx::query("SELECT pos_private.append_catalog_update($1,'catalog.product_saved')")
            .bind(product)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.authorize_media_write().await?;
        Ok(saved)
    }
}
