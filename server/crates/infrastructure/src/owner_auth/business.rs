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

#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BusinessCreate {
    pub command_id: Uuid,
    pub business_name: String,
    pub branch_name: String,
    pub owner_name: String,
    pub register_name: String,
    pub default_locale: String,
    pub timezone: String,
    pub day_cutoff: String,
}

#[derive(Serialize)]
pub struct BusinessCreated {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
    pub membership_id: Uuid,
    pub register_id: Uuid,
    pub receipt_series_id: Uuid,
}

impl PgOwnerAuth {
    pub async fn create_owner_business(
        &self,
        access: &str,
        input: BusinessCreate,
        request: Uuid,
    ) -> Result<BusinessCreated> {
        use pos_application::employees::normalize_name;
        if input.command_id.is_nil()
            || !matches!(input.default_locale.as_str(), "lo" | "en" | "th")
            || input.timezone.is_empty()
            || input.timezone.len() > 128
            || input.timezone.chars().any(char::is_control)
            || input.day_cutoff.len() != 5
        {
            return Err(AuthError::InvalidRequest);
        }
        let business = normalize_name(&input.business_name)?;
        let branch = normalize_name(&input.branch_name)?;
        let owner = normalize_name(&input.owner_name)?;
        let register = normalize_name(&input.register_name)?;
        let mut tx = self.business_transaction(access).await?;
        let (tenant_id, store_id, membership_id, register_id, receipt_series_id) =
            sqlx::query_as::<_, (Uuid, Uuid, Uuid, Uuid, Uuid)>(
                "SELECT tenant_id,store_id,membership_id,register_id,receipt_series_id
                 FROM pos_private.provision_owner_business($1,$2,$3,$4,$5,$6,$7,$8,$9)",
            )
            .bind(input.command_id)
            .bind(business)
            .bind(branch)
            .bind(owner)
            .bind(register)
            .bind(input.default_locale)
            .bind(input.timezone)
            .bind(input.day_cutoff)
            .bind(request)
            .fetch_one(tx.as_mut())
            .await
            .map_err(provision_error)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(BusinessCreated {
            tenant_id,
            store_id,
            membership_id,
            register_id,
            receipt_series_id,
        })
    }
}

#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BranchCreate {
    pub command_id: Uuid,
    pub tenant_id: Uuid,
    pub branch_name: String,
    pub register_name: String,
    pub timezone: String,
    pub day_cutoff: String,
}

impl PgOwnerAuth {
    pub async fn create_owner_branch(
        &self,
        access: &str,
        input: BranchCreate,
        request: Uuid,
    ) -> Result<BusinessCreated> {
        use pos_application::employees::normalize_name;
        if input.command_id.is_nil()
            || input.tenant_id.is_nil()
            || input.timezone.is_empty()
            || input.timezone.len() > 128
            || input.timezone.chars().any(char::is_control)
            || input.day_cutoff.len() != 5
        {
            return Err(AuthError::InvalidRequest);
        }
        let branch = normalize_name(&input.branch_name)?;
        let register = normalize_name(&input.register_name)?;
        let mut tx = self.business_transaction(access).await?;
        let (tenant_id, store_id, membership_id, register_id, receipt_series_id) =
            sqlx::query_as::<_, (Uuid, Uuid, Uuid, Uuid, Uuid)>(
                "SELECT tenant_id,store_id,membership_id,register_id,receipt_series_id
                 FROM pos_private.provision_owner_branch($1,$2,$3,$4,$5,$6,$7)",
            )
            .bind(input.command_id)
            .bind(input.tenant_id)
            .bind(branch)
            .bind(register)
            .bind(input.timezone)
            .bind(input.day_cutoff)
            .bind(request)
            .fetch_one(tx.as_mut())
            .await
            .map_err(provision_error)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(BusinessCreated {
            tenant_id,
            store_id,
            membership_id,
            register_id,
            receipt_series_id,
        })
    }
}

fn provision_error(error: sqlx::Error) -> AuthError {
    match error.as_database_error().and_then(|e| e.code()).as_deref() {
        Some("42501") => AuthError::Forbidden,
        Some("P0401") => AuthError::ReauthenticationRequired,
        Some("22023") => AuthError::InvalidRequest,
        Some("23505") => AuthError::Conflict,
        Some("55000") => AuthError::RateLimited { retry_seconds: 900 },
        _ => unavailable(error),
    }
}

#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StoreProfileEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub name: String,
    pub timezone: String,
    pub day_cutoff: String,
}

#[derive(serde::Deserialize, Serialize)]
pub struct StoreProfile {
    pub id: Uuid,
    pub name: String,
    pub currency: String,
    pub timezone: String,
    pub day_cutoff: String,
    pub version: i64,
    pub business_time_version: i64,
}

#[derive(Debug)]
pub enum StoreProfileError {
    Auth(AuthError),
    VersionConflict,
    OutstandingWork,
}
impl From<AuthError> for StoreProfileError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}

impl PgOwnerAuth {
    pub async fn store_profile(&self, access: &str, target: Uuid) -> Result<StoreProfile> {
        if target.is_nil() {
            return Err(AuthError::InvalidRequest);
        }
        let mut tx = self.business_transaction(access).await?;
        let row: Option<serde_json::Value> =
            sqlx::query_scalar("SELECT pos_private.read_owner_store_profile($1)")
                .bind(target)
                .fetch_one(tx.as_mut())
                .await
                .map_err(unavailable)?;
        let profile =
            serde_json::from_value(row.ok_or(AuthError::Forbidden)?).map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(profile)
    }

    pub async fn edit_store_profile(
        &self,
        access: &str,
        target: Uuid,
        input: StoreProfileEdit,
        request: Uuid,
    ) -> std::result::Result<StoreProfile, StoreProfileError> {
        if target.is_nil()
            || input.command_id.is_nil()
            || !(1..9_007_199_254_740_991).contains(&input.expected_version)
            || input.timezone.is_empty()
            || input.timezone.len() > 128
            || input.timezone.chars().any(char::is_control)
            || !matches!(input.day_cutoff.len(), 5 | 8)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = pos_application::employees::normalize_name(&input.name)?;
        let mut tx = self.business_transaction(access).await?;
        let row: serde_json::Value =
            sqlx::query_scalar("SELECT pos_private.edit_owner_store_profile($1,$2,$3,$4,$5,$6,$7)")
                .bind(target)
                .bind(input.command_id)
                .bind(input.expected_version)
                .bind(name)
                .bind(input.timezone)
                .bind(input.day_cutoff)
                .bind(request)
                .fetch_one(tx.as_mut())
                .await
                .map_err(
                    |e| match e.as_database_error().and_then(|e| e.code()).as_deref() {
                        Some("40001") => StoreProfileError::VersionConflict,
                        Some("P0422") => StoreProfileError::OutstandingWork,
                        _ => provision_error(e).into(),
                    },
                )?;
        let profile = serde_json::from_value(row).map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(profile)
    }
}

#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StoreSettingsEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub theme: String,
    pub operating_days: Vec<u8>,
}

#[derive(serde::Deserialize, Serialize)]
pub struct StoreSettings {
    pub store_id: Uuid,
    pub version: i64,
    pub theme: String,
    pub operating_days: Vec<u8>,
}

#[derive(Debug)]
pub enum StoreSettingsError {
    Auth(AuthError),
    VersionConflict,
}
impl From<AuthError> for StoreSettingsError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}

impl PgOwnerAuth {
    pub async fn store_settings(&self, access: &str) -> Result<StoreSettings> {
        let mut tx = self.business_transaction(access).await?;
        let row: Option<serde_json::Value> =
            sqlx::query_scalar("SELECT pos_private.read_owner_store_settings()")
                .fetch_one(tx.as_mut())
                .await
                .map_err(unavailable)?;
        let settings =
            serde_json::from_value(row.ok_or(AuthError::Forbidden)?).map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(settings)
    }

    pub async fn edit_store_settings(
        &self,
        access: &str,
        mut input: StoreSettingsEdit,
        request: Uuid,
    ) -> std::result::Result<StoreSettings, StoreSettingsError> {
        input.operating_days.sort_unstable();
        if input.command_id.is_nil()
            || !(0..9_007_199_254_740_991).contains(&input.expected_version)
            || !matches!(input.theme.as_str(), "SYSTEM" | "LIGHT" | "DARK")
            || !(1..=7).contains(&input.operating_days.len())
            || input.operating_days.iter().any(|d| !(1..=7).contains(d))
            || input.operating_days.windows(2).any(|d| d[0] == d[1])
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let days = serde_json::to_value(input.operating_days).map_err(unavailable)?;
        let mut tx = self.business_transaction(access).await?;
        let row: serde_json::Value =
            sqlx::query_scalar("SELECT pos_private.edit_owner_store_settings($1,$2,$3,$4,$5)")
                .bind(input.command_id)
                .bind(input.expected_version)
                .bind(input.theme)
                .bind(days)
                .bind(request)
                .fetch_one(tx.as_mut())
                .await
                .map_err(|e| {
                    if e.as_database_error().and_then(|e| e.code()).as_deref() == Some("40001") {
                        StoreSettingsError::VersionConflict
                    } else {
                        provision_error(e).into()
                    }
                })?;
        let settings = serde_json::from_value(row).map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(settings)
    }
}
