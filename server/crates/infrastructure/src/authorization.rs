//! Transaction-local store authorization over current PostgreSQL assignments.

use std::time::Duration;

use pos_application::{
    authentication::{AuthError, Result},
    authorization::{Capability, Decision, Grant, Resource, Role, authorize},
};
use sqlx::{PgPool, Postgres, Transaction, postgres::PgPoolOptions};
use uuid::Uuid;

use crate::{
    device_auth::DeviceIdentity,
    owner_auth::{OwnerApprovalGuard, OwnerIdentity, RecentOwner},
};

pub mod approvals;
pub mod audit;
pub mod catalog;
pub mod modules;
pub mod registers;
pub mod tickets;

pub struct StoreActor {
    tenant_id: Uuid,
    store_id: Uuid,
    membership_id: Uuid,
    user_id: Uuid,
    device_id: Option<Uuid>,
    permission_epoch: i64,
    role: Role,
    approval_authority: Option<RecentOwner>,
}

impl StoreActor {
    pub fn from_owner(identity: &OwnerIdentity) -> Result<Self> {
        let scope = identity.scope.as_ref().ok_or(AuthError::Forbidden)?;
        Ok(Self {
            tenant_id: scope.tenant_id,
            store_id: scope.store_id,
            membership_id: scope.membership_id,
            user_id: identity.user_id,
            device_id: None,
            permission_epoch: scope.permission_epoch,
            role: Role::Owner,
            approval_authority: None,
        })
    }

    pub fn from_recent_owner(authority: RecentOwner) -> Result<Self> {
        let mut actor = Self::from_owner(authority.identity())?;
        actor.approval_authority = Some(authority);
        Ok(actor)
    }

    pub fn from_device(identity: &DeviceIdentity) -> Result<Self> {
        let role = match Role::from_key(&identity.role) {
            Some(role @ (Role::Staff | Role::Kitchen)) => role,
            _ => return Err(AuthError::Rejected),
        };
        Ok(Self {
            tenant_id: identity.tenant_id,
            store_id: identity.store_id,
            membership_id: identity.membership_id,
            user_id: identity.user_id,
            device_id: Some(identity.device_id),
            permission_epoch: identity.permission_epoch,
            role,
            approval_authority: None,
        })
    }
}

/// Resolved server resource for a capability check.
pub enum Target {
    Store,
    Station(Uuid),
    ProductionSlip { station_id: Uuid, printer_id: Uuid },
}

#[derive(Clone)]
pub struct PgAuthorization {
    pool: PgPool,
}

pub struct StoreAuthorization<'a> {
    tx: Transaction<'a, Postgres>,
    actor: StoreActor,
    owner_guard: Option<OwnerApprovalGuard>,
}

impl PgAuthorization {
    /// Use the existing bounded role pool, not an extra credential or connection pool.
    pub fn readiness_probe(&self) -> crate::Postgres {
        crate::Postgres::from_pool(self.pool.clone())
    }

    pub async fn connect(url: &str) -> Result<Self> {
        let pool = PgPoolOptions::new()
            .max_connections(5)
            .acquire_timeout(Duration::from_secs(3))
            .connect(url)
            .await
            .map_err(unavailable)?;
        let scoped: bool = sqlx::query_scalar(
            "SELECT pg_has_role(current_user, 'pos_runtime', 'USAGE')
             AND NOT pg_has_role(current_user, 'pos_migrator', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_worker', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_scope_reader', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_enrollment', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_auth', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_device_auth', 'MEMBER')
             AND NOT has_any_column_privilege(current_user, 'pos.owner_credentials', 'SELECT, INSERT, UPDATE')
             AND NOT has_column_privilege(current_user, 'pos.employee_credentials', 'pin_verifier', 'SELECT')
             AND NOT EXISTS (
                 SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = current_user
                 AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole OR rolreplication)
             )",
        )
        .fetch_one(&pool)
        .await
        .map_err(unavailable)?;
        if !scoped {
            return Err(AuthError::Unavailable);
        }
        Ok(Self { pool })
    }

    pub async fn begin(&self, actor: StoreActor) -> Result<StoreAuthorization<'_>> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        // A current actor's in-flight command/read cannot cross a branch
        // assignment removal. Other concurrent work shares this lock.
        sqlx::query("SELECT pg_advisory_xact_lock_shared(hashtextextended($1::uuid::text||':'||$2::uuid::text,202612310035))")
            .bind(actor.tenant_id).bind(actor.membership_id)
            .execute(tx.as_mut()).await.map_err(unavailable)?;
        Self::scope_transaction(tx, actor).await
    }

    /// Keeps authorization and the queries that assemble a read on one PostgreSQL snapshot.
    pub async fn begin_read_snapshot(&self, actor: StoreActor) -> Result<StoreAuthorization<'_>> {
        let tx = self
            .pool
            .begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY")
            .await
            .map_err(unavailable)?;
        Self::scope_transaction(tx, actor).await
    }

    async fn scope_transaction<'a>(
        mut tx: Transaction<'a, Postgres>,
        actor: StoreActor,
    ) -> Result<StoreAuthorization<'a>> {
        sqlx::query(
            "SELECT set_config('app.tenant_id', $1::uuid::text, true),
                    set_config('app.store_id', $2::uuid::text, true),
                    set_config('app.membership_id', $3::uuid::text, true),
                    set_config('app.user_id', $4::uuid::text, true)",
        )
        .bind(actor.tenant_id)
        .bind(actor.store_id)
        .bind(actor.membership_id)
        .bind(actor.user_id)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        let mut scoped = StoreAuthorization {
            tx,
            actor,
            owner_guard: None,
        };
        scoped.check_current_actor().await?;
        Ok(scoped)
    }
}

impl StoreAuthorization<'_> {
    async fn check_current_actor(&mut self) -> Result<()> {
        let actor = &self.actor;
        let current_role: Option<String> = sqlx::query_scalar(
            "SELECT m.role FROM pos.memberships m
             WHERE (m.tenant_id, m.id, m.user_id) = ($1, $3, $4)
               AND m.status = 'ACTIVE' AND m.auth_version = $5
               AND ($6::uuid IS NULL OR EXISTS (
                   SELECT 1 FROM pos.devices d WHERE
                     (d.tenant_id, d.store_id, d.membership_id, d.id) = ($1, $2, $3, $6)
                     AND d.status = 'ACTIVE'
               ))",
        )
        .bind(actor.tenant_id)
        .bind(actor.store_id)
        .bind(actor.membership_id)
        .bind(actor.user_id)
        .bind(actor.permission_epoch)
        .bind(actor.device_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if current_role.as_deref().and_then(Role::from_key) != Some(actor.role) {
            return Err(AuthError::Rejected);
        }
        Ok(())
    }

    pub async fn check(
        &mut self,
        capability: Capability,
        target: Target,
        amount_lak: Option<i64>,
    ) -> Result<Decision> {
        self.check_current_actor().await?;
        let grant = if self.actor.role == Role::Staff {
            self.staff_grant(self.actor.membership_id, capability)
                .await?
        } else {
            None
        };
        let resource = if self.actor.role == Role::Kitchen {
            self.kitchen_resource(target).await?
        } else {
            Resource::Store
        };
        Ok(authorize(
            self.actor.role,
            capability,
            grant,
            resource,
            amount_lak,
        ))
    }

    async fn staff_grant(&mut self, member: Uuid, capability: Capability) -> Result<Option<Grant>> {
        let row: Option<(bool, Option<i64>)> = sqlx::query_as(
            "SELECT allowed, amount_limit FROM pos.employee_permissions
             WHERE (tenant_id, membership_id, permission_key) = ($1, $3, $4)
               AND (store_id = $2 OR store_id IS NULL)
             ORDER BY (store_id IS NOT NULL) DESC LIMIT 1",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(member)
        .bind(capability.key())
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(row.map(|(allowed, amount_limit_lak)| Grant {
            capability,
            allowed,
            amount_limit_lak,
        }))
    }

    async fn kitchen_resource(&mut self, target: Target) -> Result<Resource> {
        let (station, printer) = match target {
            Target::Store => return Ok(Resource::Store),
            Target::Station(station) => (station, None),
            Target::ProductionSlip {
                station_id,
                printer_id,
            } => (station_id, Some(printer_id)),
        };
        let actor = &self.actor;
        let (assigned, dispatch_device): (bool, bool) = sqlx::query_as(
            "SELECT EXISTS (
                 SELECT 1 FROM pos.station_members sm JOIN pos.stations s
                   ON (s.tenant_id, s.store_id, s.id) = (sm.tenant_id, sm.store_id, sm.station_id)
                 WHERE (sm.tenant_id, sm.store_id, sm.membership_id, sm.station_id) = ($1, $2, $3, $4)
                   AND s.active
             ), EXISTS (
                 SELECT 1 FROM pos.printer_bindings b JOIN pos.printers p
                   ON (p.tenant_id, p.store_id, p.id) = (b.tenant_id, b.store_id, b.printer_id)
                 WHERE (b.tenant_id, b.store_id, b.device_id, b.printer_id) = ($1, $2, $5, $6)
                   AND b.active AND p.active
             )",
        )
        .bind(actor.tenant_id)
        .bind(actor.store_id)
        .bind(actor.membership_id)
        .bind(station)
        .bind(actor.device_id)
        .bind(printer)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(match printer {
            Some(_) => Resource::ProductionSlip {
                assigned,
                dispatch_device,
            },
            None => Resource::Station { assigned },
        })
    }

    pub async fn commit(self) -> Result<()> {
        let result = self.tx.commit().await.map_err(unavailable);
        drop(self.owner_guard);
        result
    }
}

fn unavailable(_: sqlx::Error) -> AuthError {
    AuthError::Unavailable
}
