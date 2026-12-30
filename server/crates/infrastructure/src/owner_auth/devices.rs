//! Owner device administration. Each transaction carries a verified browser session into RLS.

use pos_application::authentication::{AuthError, OpaqueToken, Result};
use sha2::{Digest, Sha256};
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use super::{PgOwnerAuth, lock_family, unavailable};

mod employees;
mod invitations;
pub use invitations::AcceptedOwnerInvitation;

pub const ACTIVATION_SECONDS: i32 = 900;
pub const MAX_DEVICES_PAGE: u16 = 100;

struct Scope {
    tenant_id: Uuid,
    store_id: Uuid,
    membership_id: Uuid,
}

struct DeviceAudit {
    action: &'static str,
    target_type: &'static str,
    target_id: Uuid,
    request_id: Uuid,
}

type DeviceListRow = (Uuid, Uuid, String, String, String, Option<Uuid>, i64);

pub struct DeviceListItem {
    pub id: Uuid,
    pub membership_id: Uuid,
    pub register_id: Option<Uuid>,
    pub register_binding_version: i64,
    pub name: String,
    pub platform: String,
    pub status: String,
}

impl PgOwnerAuth {
    pub async fn list_devices(
        &self,
        access: &str,
        after: Option<Uuid>,
        limit: u16,
    ) -> Result<Vec<DeviceListItem>> {
        if limit == 0 || limit > MAX_DEVICES_PAGE {
            return Err(AuthError::InvalidRequest);
        }
        let (mut tx, scope) = self.device_transaction(access, false).await?;
        let devices: Vec<DeviceListRow> = sqlx::query_as(
            "SELECT id, membership_id, name, platform, status, register_id, register_binding_version FROM pos.devices
             WHERE tenant_id = $1 AND store_id = $2 AND ($3::uuid IS NULL OR id > $3)
             ORDER BY id LIMIT $4",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(devices
            .into_iter()
            .map(
                |(
                    id,
                    membership_id,
                    name,
                    platform,
                    status,
                    register_id,
                    register_binding_version,
                )| DeviceListItem {
                    id,
                    membership_id,
                    register_id,
                    register_binding_version,
                    name,
                    platform,
                    status,
                },
            )
            .collect())
    }

    pub async fn issue_activation_code(
        &self,
        access: &str,
        membership: Uuid,
        request: Uuid,
    ) -> Result<(Uuid, OpaqueToken)> {
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let id = Uuid::new_v4();
        let code = OpaqueToken::generate()?;
        // Do not issue a fresh code across a simultaneous branch deactivation.
        sqlx::query("SELECT pg_advisory_xact_lock_shared(hashtextextended($1::uuid::text||':'||$2::uuid::text,202612310035))")
            .bind(scope.tenant_id).bind(membership).execute(tx.as_mut()).await.map_err(unavailable)?;
        let sent = sqlx::query(
            "INSERT INTO pos.activation_codes (tenant_id, store_id, id, membership_id, token_hash, expires_at, pin_version)
             SELECT a.tenant_id, a.store_id, $4, a.membership_id, $5, now() + make_interval(secs => $6::int),
                    COALESCE(c.credential_version, 1)
             FROM pos.store_memberships a
             JOIN pos.memberships m ON m.tenant_id = a.tenant_id AND m.id = a.membership_id
             JOIN pos.users u ON u.id = m.user_id AND u.status = 'ACTIVE'
             LEFT JOIN pos.employee_credentials c ON c.tenant_id = a.tenant_id AND c.membership_id = a.membership_id
             WHERE a.tenant_id = $1 AND a.store_id = $2 AND a.membership_id = $3
               AND a.active AND m.status = 'ACTIVE' AND m.role IN ('STAFF', 'KITCHEN')",
        )
        .bind(scope.tenant_id).bind(scope.store_id).bind(membership).bind(id)
        .bind(code.hash().as_slice()).bind(ACTIVATION_SECONDS)
        .execute(tx.as_mut()).await.map_err(unavailable)?;
        if sent.rows_affected() != 1 {
            return Err(AuthError::Forbidden);
        }
        audit_device(
            &mut tx,
            &scope,
            DeviceAudit {
                action: "DEVICE_ACTIVATION_ISSUED",
                target_type: "ACTIVATION_CODE",
                target_id: id,
                request_id: request,
            },
        )
        .await?;
        tx.commit().await.map_err(unavailable)?;
        Ok((id, code))
    }

    pub async fn reset_employee_pin(
        &self,
        access: &str,
        employee: Uuid,
        command: Uuid,
        request: Uuid,
    ) -> Result<()> {
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let authorized: bool =
            sqlx::query_scalar("SELECT pos_private.owner_can_reset_employee_pin($1, $2, $3, $4)")
                .bind(scope.tenant_id)
                .bind(scope.store_id)
                .bind(scope.membership_id)
                .bind(employee)
                .fetch_one(tx.as_mut())
                .await
                .map_err(unavailable)?;
        if !authorized {
            return Err(AuthError::Forbidden);
        }
        let request_hash = Sha256::digest(employee.as_bytes());
        let claimed = sqlx::query(
            "INSERT INTO pos.processed_commands (tenant_id, store_id, actor_id, command_id, action, request_hash, result)
             VALUES ($1, $2, $3, $4, 'EMPLOYEE_PIN_RESET', $5, '{\"status\":\"pin_reset\"}')
             ON CONFLICT (tenant_id, command_id) DO NOTHING",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(scope.membership_id)
        .bind(command)
        .bind(request_hash.as_slice())
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if claimed.rows_affected() == 0 {
            let stored: Option<Vec<u8>> = sqlx::query_scalar(
                "SELECT request_hash FROM pos.processed_commands
                 WHERE (tenant_id, store_id, actor_id, command_id) = ($1, $2, $3, $4)
                   AND action = 'EMPLOYEE_PIN_RESET'",
            )
            .bind(scope.tenant_id)
            .bind(scope.store_id)
            .bind(scope.membership_id)
            .bind(command)
            .fetch_optional(tx.as_mut())
            .await
            .map_err(unavailable)?;
            if stored.as_deref() == Some(request_hash.as_slice()) {
                return tx.commit().await.map_err(unavailable);
            }
            return Err(AuthError::Conflict);
        }
        let changed = sqlx::query(
            "UPDATE pos.employee_credentials SET pin_verifier = NULL,
                credential_version = credential_version + 1, failed_attempts = 0, locked_until = NULL
             WHERE (tenant_id, membership_id) = ($1, $2)",
        )
        .bind(scope.tenant_id)
        .bind(employee)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if changed.rows_affected() != 1 {
            return Err(AuthError::Forbidden);
        }
        audit_device(
            &mut tx,
            &scope,
            DeviceAudit {
                action: "EMPLOYEE_PIN_RESET",
                target_type: "MEMBERSHIP",
                target_id: employee,
                request_id: request,
            },
        )
        .await?;
        tx.commit().await.map_err(unavailable)
    }

    pub async fn revoke_device(&self, access: &str, device: Uuid, request: Uuid) -> Result<()> {
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let changed = sqlx::query(
            "UPDATE pos.devices SET status = 'REVOKED', revoked_at = now()
             WHERE tenant_id = $1 AND store_id = $2 AND id = $3 AND status = 'ACTIVE'",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(device)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if changed.rows_affected() == 0 {
            let known: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT 1 FROM pos.devices WHERE tenant_id = $1 AND store_id = $2 AND id = $3 AND status = 'REVOKED')",
            )
            .bind(scope.tenant_id).bind(scope.store_id).bind(device)
            .fetch_one(tx.as_mut()).await.map_err(unavailable)?;
            return if known {
                Ok(())
            } else {
                Err(AuthError::Forbidden)
            };
        }
        sqlx::query(
            "UPDATE pos.device_sessions SET revoked_at = now()
             WHERE tenant_id = $1 AND store_id = $2 AND device_id = $3 AND revoked_at IS NULL",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(device)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        audit_device(
            &mut tx,
            &scope,
            DeviceAudit {
                action: "DEVICE_REVOKED",
                target_type: "DEVICE",
                target_id: device,
                request_id: request,
            },
        )
        .await?;
        tx.commit().await.map_err(unavailable)
    }

    async fn device_transaction(
        &self,
        access: &str,
        critical: bool,
    ) -> Result<(Transaction<'_, Postgres>, Scope)> {
        let hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_family(&mut tx, &hash, false)
            .await?
            .ok_or(AuthError::Rejected)?;
        sqlx::query("SELECT set_config('app.owner_session_digest', encode($1, 'hex'), true)")
            .bind(hash.as_slice())
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
        let (tenant_id, store_id, membership_id, recent): (Uuid, Uuid, Uuid, bool) = sqlx::query_as(
            "SELECT tenant_id, store_id, membership_id, recent_mfa FROM pos_private.owner_device_request_scope()",
        )
        .fetch_optional(tx.as_mut()).await.map_err(unavailable)?.ok_or(AuthError::Rejected)?;
        if critical && !recent {
            return Err(AuthError::ReauthenticationRequired);
        }
        Ok((
            tx,
            Scope {
                tenant_id,
                store_id,
                membership_id,
            },
        ))
    }
}

async fn audit_device(
    tx: &mut Transaction<'_, Postgres>,
    scope: &Scope,
    audit: DeviceAudit,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO pos.audit_events (tenant_id, id, store_id, actor_id, action, target_type, target_id, request_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
    )
    .bind(scope.tenant_id).bind(Uuid::new_v4()).bind(scope.store_id).bind(scope.membership_id)
    .bind(audit.action).bind(audit.target_type).bind(audit.target_id).bind(audit.request_id)
    .execute(tx.as_mut()).await.map_err(unavailable)?;
    Ok(())
}
