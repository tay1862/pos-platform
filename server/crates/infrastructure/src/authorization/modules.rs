//! Selected-tenant module metadata; no billing or entitlement mutation.
use pos_application::{
    authentication::{AuthError, Result},
    authorization::{Capability, Decision, Role},
    entitlements::{CatalogBaselineState, V1Module},
};
use serde::Serialize;
use serde_json::Value;

use super::{StoreAuthorization, Target, unavailable};

#[derive(Serialize)]
pub struct ModuleEntitlement {
    pub module_key: String,
    pub enabled: bool,
    pub limits: Value,
}

#[derive(Serialize)]
pub struct ModulePage {
    pub items: Vec<ModuleEntitlement>,
    pub next_after: Option<String>,
}

#[derive(Serialize)]
pub struct CatalogPolicyView {
    pub state: CatalogBaselineState,
    pub new_configuration_allowed: bool,
    pub availability_requires_catalog_entitlement: bool,
    pub media_requires_recent_mfa: bool,
    pub exact_replay_requires_current_authority: bool,
}

fn valid_key(key: &str) -> bool {
    !key.is_empty() && key.len() <= 128 && !key.chars().any(char::is_control)
}

impl StoreAuthorization<'_> {
    pub async fn list_modules(&mut self, after: Option<String>, limit: u16) -> Result<ModulePage> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::ModuleManage, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden);
        }
        if !(1..=100).contains(&limit) || after.as_deref().is_some_and(|key| !valid_key(key)) {
            return Err(AuthError::InvalidRequest);
        }
        // No caller tenant. Bound retained metadata before transferring it;
        // never silently omit malformed/oversized rows or infer entitlements.
        let rows: Vec<(Option<String>, bool, Option<Value>)> = sqlx::query_as(
            "SELECT CASE WHEN octet_length(module_key)<=128 THEN module_key END,
                    enabled,
                    CASE WHEN octet_length(limits::text)<=16384 THEN limits END
               FROM pos.tenant_modules
              WHERE tenant_id=$1 AND ($2::text IS NULL OR module_key COLLATE \"C\">$2 COLLATE \"C\")
              ORDER BY module_key COLLATE \"C\" LIMIT $3",
        )
        .bind(self.actor.tenant_id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let has_more = rows.len() > usize::from(limit);
        let mut items = Vec::with_capacity(rows.len());
        for (key, enabled, limits) in rows.into_iter().take(usize::from(limit)) {
            let module_key = key
                .filter(|key| valid_key(key))
                .ok_or(AuthError::Unavailable)?;
            let limits = limits
                .filter(Value::is_object)
                .ok_or(AuthError::Unavailable)?;
            items.push(ModuleEntitlement {
                module_key,
                enabled,
                limits,
            });
        }
        let next_after = if has_more {
            items.last().map(|item| item.module_key.clone())
        } else {
            None
        };
        Ok(ModulePage { items, next_after })
    }
    /// Single bounded metadata-to-policy projection shared by the actual
    /// prospective configuration gate and the Owner's read-only UI hint.
    pub(super) async fn catalog_baseline_state(&mut self) -> Result<CatalogBaselineState> {
        let row: Option<(bool, bool)> = sqlx::query_as(
            "SELECT enabled, limits='{}'::jsonb FROM pos.tenant_modules
              WHERE tenant_id=$1 AND module_key=$2",
        )
        .bind(self.actor.tenant_id)
        .bind(V1Module::Catalog.key())
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(CatalogBaselineState::from_metadata(row))
    }

    pub async fn catalog_policy(&mut self) -> Result<CatalogPolicyView> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::ModuleManage, Target::Store, None)
                .await?
                != Decision::Allowed
            || self
                .check(Capability::CatalogWrite, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden);
        }
        let state = self.catalog_baseline_state().await?;
        // Hint is not an authorization token; every prospective write and
        // historical replay still checks current authority independently.
        Ok(CatalogPolicyView {
            state,
            new_configuration_allowed: state.permits_new_configuration(),
            availability_requires_catalog_entitlement: false,
            media_requires_recent_mfa: true,
            exact_replay_requires_current_authority: true,
        })
    }
}
