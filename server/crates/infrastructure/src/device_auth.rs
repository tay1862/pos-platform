//! Atomic PostgreSQL activation, native sessions and refresh rotation.

use std::{net::IpAddr, sync::Arc, time::Duration};

use pos_application::{
    authentication::{AuthError, OpaqueToken, Result},
    device_auth::{hash_pin, validate_pin, verify_pin},
};
use sha2::{Digest, Sha256};
use sqlx::{
    PgPool, Postgres, Row, Transaction,
    postgres::{PgPoolOptions, PgRow},
};
use tokio::sync::Semaphore;
use uuid::Uuid;
use zeroize::Zeroizing;

const DEVICE_PIN_ATTEMPTS: i32 = 20;
const DEVICE_PIN_WINDOW_SECONDS: u16 = 300;

#[derive(Clone)]
pub struct PgDeviceAuth {
    pool: PgPool,
    pin_pepper: Arc<Zeroizing<[u8; 32]>>,
    hash_slots: Arc<Semaphore>,
}

pub struct Activation {
    pub code: String,
    pub pin: String,
    pub name: String,
    pub platform: String,
}

pub struct DeviceIdentity {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
    pub device_id: Uuid,
    pub register_id: Option<Uuid>,
    pub register_binding_version: i64,
    pub membership_id: Uuid,
    pub user_id: Uuid,
    pub role: String,
    pub permission_epoch: i64,
    pin_version: i64,
}

pub struct DeviceGrant {
    pub identity: DeviceIdentity,
    pub access: OpaqueToken,
    pub refresh: OpaqueToken,
    pub expires_in: i32,
}

enum PinCheck {
    Verified(bool),
    Enrolled(Zeroizing<String>),
}

struct Session {
    identity: DeviceIdentity,
    id: Uuid,
    family_id: Uuid,
    rotated: bool,
    access_live: bool,
}

impl PgDeviceAuth {
    /// Use the existing bounded role pool, not an extra credential or connection pool.
    pub fn readiness_probe(&self) -> crate::Postgres {
        crate::Postgres::from_pool(self.pool.clone())
    }

    pub async fn connect(database_url: &str, pin_pepper: [u8; 32]) -> Result<Self> {
        let pool = PgPoolOptions::new()
            .max_connections(5)
            .acquire_timeout(Duration::from_secs(3))
            .connect(database_url)
            .await
            .map_err(unavailable)?;
        let allowed: bool = sqlx::query_scalar(
            "SELECT pg_has_role(current_user, 'pos_device_auth', 'USAGE')
             AND NOT pg_has_role(current_user, 'pos_migrator', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_runtime', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_worker', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_scope_reader', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_enrollment', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_auth', 'MEMBER')
             AND NOT has_any_column_privilege(current_user, 'pos.owner_credentials', 'SELECT, INSERT, UPDATE')
             AND NOT has_any_column_privilege(current_user, 'pos.tickets', 'SELECT, INSERT, UPDATE')
             AND NOT EXISTS (
                 SELECT FROM pg_catalog.pg_roles WHERE rolname = current_user
                 AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole OR rolreplication)
             )
             AND has_column_privilege(current_user, 'pos.device_sessions', 'access_token_hash', 'SELECT')
             AND has_table_privilege(current_user, 'pos_private.device_pin_limits', 'SELECT')",
        )
        .fetch_one(&pool)
        .await
        .map_err(unavailable)?;
        if !allowed {
            return Err(AuthError::Unavailable);
        }
        Ok(Self {
            pool,
            pin_pepper: Arc::new(Zeroizing::new(pin_pepper)),
            hash_slots: Arc::new(Semaphore::new(4)),
        })
    }

    pub async fn activate(
        &self,
        input: Activation,
        peer: IpAddr,
        request_id: Uuid,
    ) -> Result<DeviceGrant> {
        let pin = Zeroizing::new(input.pin);
        let code = Zeroizing::new(input.code);
        let name = input.name.trim();
        if !(1..=80).contains(&name.chars().count())
            || name.chars().any(char::is_control)
            || !matches!(input.platform.as_str(), "android" | "ios")
        {
            return Err(AuthError::InvalidRequest);
        }
        validate_pin(&pin)?;
        self.charge_peer(peer).await?;
        let code_hash = OpaqueToken::parse(&code)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let row = sqlx::query(
            "SELECT c.id AS code_id, c.tenant_id, c.store_id, m.id AS membership_id,
                    m.user_id, m.role, m.auth_version, c.pin_version, NULL::uuid AS register_id, 1::bigint AS register_binding_version
             FROM pos.activation_codes c
             JOIN pos.memberships m ON (m.tenant_id, m.id) = (c.tenant_id, c.membership_id)
             JOIN pos.users u ON u.id = m.user_id
             JOIN pos.tenants t ON t.id = m.tenant_id
             JOIN pos.stores st ON (st.tenant_id, st.id) = (c.tenant_id, c.store_id)
             JOIN pos.store_memberships sm ON (sm.tenant_id, sm.store_id, sm.membership_id) =
                    (c.tenant_id, c.store_id, c.membership_id)
             WHERE c.token_hash = $1 AND c.used_at IS NULL AND c.expires_at > clock_timestamp() AND sm.active
             AND u.status = 'ACTIVE' AND t.status = 'ACTIVE' AND st.status = 'ACTIVE'
             AND m.status = 'ACTIVE' AND m.role IN ('STAFF', 'KITCHEN')
             FOR UPDATE OF c",
        )
        .bind(code_hash.as_slice())
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)?;
        let identity = read_identity(&row, Uuid::new_v4())?;
        if identity.pin_version == 1 {
            sqlx::query(
                "INSERT INTO pos.employee_credentials (tenant_id, membership_id)
                 VALUES ($1, $2) ON CONFLICT DO NOTHING",
            )
            .bind(identity.tenant_id)
            .bind(identity.membership_id)
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
        }
        if let Err(error) = self.verify_member_pin(&mut tx, &identity, pin, true).await {
            if matches!(error, AuthError::Rejected | AuthError::RateLimited { .. }) {
                tx.commit().await.map_err(unavailable)?;
            }
            return Err(error);
        }

        let code_id: Uuid = row.try_get("code_id").map_err(unavailable)?;
        let consumed = sqlx::query(
            "UPDATE pos.activation_codes SET used_at = clock_timestamp()
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)
               AND used_at IS NULL AND expires_at > clock_timestamp()",
        )
        .bind(identity.tenant_id)
        .bind(identity.store_id)
        .bind(code_id)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if consumed.rows_affected() != 1 {
            return Err(AuthError::Rejected);
        }

        sqlx::query(
            "INSERT INTO pos.devices (tenant_id, store_id, id, membership_id, name, platform, status, last_seen_at)
             VALUES ($1, $2, $3, $4, $5, $6, 'ACTIVE', now())",
        )
        .bind(identity.tenant_id)
        .bind(identity.store_id)
        .bind(identity.device_id)
        .bind(identity.membership_id)
        .bind(name)
        .bind(&input.platform)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        let grant = issue(&mut tx, identity, Uuid::new_v4(), None).await?;
        audit(&mut tx, &grant.identity, "device.activated", request_id).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(grant)
    }

    pub async fn verify_device_pin(&self, access: &str, pin: String, peer: IpAddr) -> Result<()> {
        let pin = Zeroizing::new(pin);
        validate_pin(&pin)?;
        self.charge_peer(peer).await?;
        let hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_device(&mut tx, hash, false).await?;
        let session = active_session(&mut tx, hash, false).await?;
        require_live_access(&session)?;
        charge_device_pin(&mut tx, &session.identity).await?;
        let outcome = self
            .verify_member_pin(&mut tx, &session.identity, pin, false)
            .await;
        if !matches!(outcome, Err(AuthError::Unavailable)) {
            tx.commit().await.map_err(unavailable)?;
        }
        outcome
    }

    async fn verify_member_pin(
        &self,
        tx: &mut Transaction<'_, Postgres>,
        identity: &DeviceIdentity,
        pin: Zeroizing<String>,
        allow_enrollment: bool,
    ) -> Result<()> {
        let (verifier, locked): (Option<String>, bool) = sqlx::query_as(
            "SELECT pin_verifier, COALESCE(locked_until > now(), false)
             FROM pos.employee_credentials WHERE (tenant_id, membership_id) = ($1, $2)
                AND credential_version = $3
             FOR UPDATE",
        )
        .bind(identity.tenant_id)
        .bind(identity.membership_id)
        .bind(identity.pin_version)
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)?;
        let verifier = verifier.map(Zeroizing::new);
        if verifier.is_none() && !allow_enrollment {
            return Err(AuthError::Rejected);
        }
        if locked {
            return Err(AuthError::RateLimited { retry_seconds: 300 });
        }
        let slot = self
            .hash_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| AuthError::Unavailable)?;
        let pepper = self.pin_pepper.clone();
        let check = tokio::task::spawn_blocking(move || {
            let _slot = slot;
            if let Some(verifier) = verifier {
                verify_pin(&pin, &verifier, &pepper).map(PinCheck::Verified)
            } else {
                hash_pin(&pin, &pepper).map(|value| PinCheck::Enrolled(Zeroizing::new(value)))
            }
        })
        .await
        .map_err(|_| AuthError::Unavailable)??;
        let verified = match check {
            PinCheck::Verified(verified) => verified,
            PinCheck::Enrolled(verifier) => {
                sqlx::query(
                    "UPDATE pos.employee_credentials SET pin_verifier = $3, failed_attempts = 0, locked_until = NULL
                     WHERE (tenant_id, membership_id) = ($1, $2)",
                )
                .bind(identity.tenant_id)
                .bind(identity.membership_id)
                .bind(verifier.as_str())
                .execute(tx.as_mut())
                .await
                .map_err(unavailable)?;
                return Ok(());
            }
        };

        let locked: bool = sqlx::query_scalar(
            "UPDATE pos.employee_credentials SET
             failed_attempts = CASE
                 WHEN $3 THEN 0
                 WHEN locked_until <= now() THEN 1
                 ELSE failed_attempts + 1
             END,
             locked_until = CASE
                 WHEN NOT $3 AND (locked_until IS NULL OR locked_until > now()) AND failed_attempts >= 4
                     THEN now() + INTERVAL '5 minutes'
                 ELSE NULL
             END
             WHERE (tenant_id, membership_id) = ($1, $2)
             RETURNING COALESCE(locked_until > now(), false)",
        )
        .bind(identity.tenant_id)
        .bind(identity.membership_id)
        .bind(verified)
        .fetch_one(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if verified {
            Ok(())
        } else if locked {
            Err(AuthError::RateLimited { retry_seconds: 300 })
        } else {
            Err(AuthError::Rejected)
        }
    }

    pub async fn identify(&self, access: &str) -> Result<DeviceIdentity> {
        let access_hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let session = active_session(&mut tx, access_hash, false).await?;
        require_live_access(&session)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(session.identity)
    }

    pub async fn refresh(
        &self,
        refresh: &str,
        peer: IpAddr,
        request_id: Uuid,
    ) -> Result<DeviceGrant> {
        self.charge_peer(peer).await?;
        let hash = OpaqueToken::parse(refresh)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_device(&mut tx, hash, true).await?;
        let prior = active_session(&mut tx, hash, true).await?;
        if prior.rotated {
            revoke_family(&mut tx, &prior).await?;
            audit(
                &mut tx,
                &prior.identity,
                "device.refresh_reused",
                request_id,
            )
            .await?;
            tx.commit().await.map_err(unavailable)?;
            return Err(AuthError::Rejected);
        }
        sqlx::query(
            "UPDATE pos.device_sessions SET rotated_at = now()
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(prior.identity.tenant_id)
        .bind(prior.identity.store_id)
        .bind(prior.id)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        let grant = issue(&mut tx, prior.identity, prior.family_id, Some(prior.id)).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(grant)
    }

    pub async fn logout(&self, access: &str, request_id: Uuid) -> Result<()> {
        let hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_device(&mut tx, hash, false).await?;
        let session = active_session(&mut tx, hash, false).await?;
        require_live_access(&session)?;
        revoke_family(&mut tx, &session).await?;
        audit(&mut tx, &session.identity, "device.logout", request_id).await?;
        tx.commit().await.map_err(unavailable)
    }

    async fn charge_peer(&self, peer: IpAddr) -> Result<()> {
        let hash: [u8; 32] = Sha256::digest(peer.to_canonical().to_string().as_bytes()).into();
        let charged = sqlx::query(
            "INSERT INTO pos_private.device_auth_peer_limits AS limits
                (subject_hash, attempts, window_end) VALUES ($1, 1, now() + INTERVAL '15 minutes')
             ON CONFLICT (subject_hash) DO UPDATE SET
                attempts = CASE WHEN limits.window_end <= now() THEN 1 ELSE limits.attempts + 1 END,
                window_end = CASE WHEN limits.window_end <= now()
                    THEN now() + INTERVAL '15 minutes' ELSE limits.window_end END
             WHERE limits.window_end <= now() OR limits.attempts < 60",
        )
        .bind(hash.as_slice())
        .execute(&self.pool)
        .await
        .map_err(unavailable)?;
        if charged.rows_affected() == 0 {
            return Err(AuthError::RateLimited { retry_seconds: 900 });
        }
        Ok(())
    }
}

async fn charge_device_pin(
    tx: &mut Transaction<'_, Postgres>,
    device: &DeviceIdentity,
) -> Result<()> {
    let charged = sqlx::query(
        "INSERT INTO pos_private.device_pin_limits AS limits
            (tenant_id, store_id, device_id, attempts, window_end)
         VALUES ($1, $2, $3, 1, statement_timestamp() + make_interval(secs => $5::int))
         ON CONFLICT (tenant_id, store_id, device_id) DO UPDATE SET
            attempts = CASE WHEN limits.window_end <= statement_timestamp() THEN 1 ELSE limits.attempts + 1 END,
            window_end = CASE WHEN limits.window_end <= statement_timestamp()
                THEN EXCLUDED.window_end ELSE limits.window_end END
         WHERE limits.window_end <= statement_timestamp() OR limits.attempts < $4",
    )
    .bind(device.tenant_id)
    .bind(device.store_id)
    .bind(device.device_id)
    .bind(DEVICE_PIN_ATTEMPTS)
    .bind(i32::from(DEVICE_PIN_WINDOW_SECONDS))
    .execute(tx.as_mut())
    .await
    .map_err(unavailable)?;
    if charged.rows_affected() == 0 {
        return Err(AuthError::RateLimited {
            retry_seconds: DEVICE_PIN_WINDOW_SECONDS,
        });
    }
    Ok(())
}

fn read_identity(row: &PgRow, device_id: Uuid) -> Result<DeviceIdentity> {
    Ok(DeviceIdentity {
        tenant_id: row.try_get("tenant_id").map_err(unavailable)?,
        store_id: row.try_get("store_id").map_err(unavailable)?,
        device_id,
        register_id: row.try_get("register_id").map_err(unavailable)?,
        register_binding_version: row
            .try_get("register_binding_version")
            .map_err(unavailable)?,
        membership_id: row.try_get("membership_id").map_err(unavailable)?,
        user_id: row.try_get("user_id").map_err(unavailable)?,
        role: row.try_get("role").map_err(unavailable)?,
        permission_epoch: row.try_get("auth_version").map_err(unavailable)?,
        pin_version: row.try_get("pin_version").map_err(unavailable)?,
    })
}

async fn lock_device(
    tx: &mut Transaction<'_, Postgres>,
    hash: [u8; 32],
    refresh: bool,
) -> Result<()> {
    sqlx::query_scalar::<_, Uuid>(
        "SELECT d.id FROM pos.device_sessions ds JOIN pos.devices d
             ON (d.tenant_id, d.store_id, d.id) = (ds.tenant_id, ds.store_id, ds.device_id)
         WHERE ($2 AND ds.refresh_token_hash = $1) OR (NOT $2 AND ds.access_token_hash = $1)
         FOR UPDATE OF d",
    )
    .bind(hash.as_slice())
    .bind(refresh)
    .fetch_optional(tx.as_mut())
    .await
    .map_err(unavailable)?
    .ok_or(AuthError::Rejected)?;
    Ok(())
}

async fn active_session(
    tx: &mut Transaction<'_, Postgres>,
    hash: [u8; 32],
    refresh: bool,
) -> Result<Session> {
    let row = sqlx::query(
        "SELECT ds.id, ds.family_id, ds.tenant_id, ds.store_id, ds.device_id, ds.membership_id,
                m.user_id, m.auth_version, m.role, ds.pin_version,d.register_id,d.register_binding_version,ds.rotated_at IS NOT NULL AS rotated,
                COALESCE(ds.access_expires_at > now(), false) AS access_live
         FROM pos.device_sessions ds
         JOIN pos.devices d ON (d.tenant_id, d.store_id, d.id) = (ds.tenant_id, ds.store_id, ds.device_id)
         JOIN pos.memberships m ON (m.tenant_id, m.id) = (ds.tenant_id, ds.membership_id)
         JOIN pos.employee_credentials pin ON (pin.tenant_id, pin.membership_id) = (ds.tenant_id, ds.membership_id)
             AND pin.credential_version = ds.pin_version AND pin.pin_verifier IS NOT NULL
         JOIN pos.users u ON u.id = m.user_id
         JOIN pos.tenants t ON t.id = m.tenant_id
         JOIN pos.stores st ON (st.tenant_id, st.id) = (ds.tenant_id, ds.store_id)
         JOIN pos.store_memberships sm ON (sm.tenant_id, sm.store_id, sm.membership_id) =
            (ds.tenant_id, ds.store_id, ds.membership_id)
         WHERE (($2 AND ds.refresh_token_hash = $1) OR (NOT $2 AND ds.access_token_hash = $1))
             AND ds.revoked_at IS NULL AND ds.expires_at > now() AND sm.active
             AND ds.issued_auth_version >= m.session_epoch_floor
             AND ($2 OR ds.issued_auth_version = m.auth_version) AND d.status = 'ACTIVE'
             AND u.status = 'ACTIVE' AND t.status = 'ACTIVE' AND st.status = 'ACTIVE'
             AND m.status = 'ACTIVE' AND m.role IN ('STAFF', 'KITCHEN')",
    )
        .bind(hash.as_slice())
        .bind(refresh)
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)?;
    Ok(Session {
        identity: read_identity(&row, row.try_get("device_id").map_err(unavailable)?)?,
        id: row.try_get("id").map_err(unavailable)?,
        family_id: row.try_get("family_id").map_err(unavailable)?,
        rotated: row.try_get("rotated").map_err(unavailable)?,
        access_live: row.try_get("access_live").map_err(unavailable)?,
    })
}

fn require_live_access(session: &Session) -> Result<()> {
    if session.rotated || !session.access_live {
        return Err(AuthError::Rejected);
    }
    Ok(())
}

async fn issue(
    tx: &mut Transaction<'_, Postgres>,
    identity: DeviceIdentity,
    family_id: Uuid,
    prior_id: Option<Uuid>,
) -> Result<DeviceGrant> {
    let access = OpaqueToken::generate()?;
    let refresh = OpaqueToken::generate()?;
    let expires_in: i32 = sqlx::query_scalar(
        "WITH deadline AS (
            SELECT CASE WHEN $10::uuid IS NULL THEN now() + INTERVAL '30 days' ELSE
                (SELECT expires_at FROM pos.device_sessions WHERE (tenant_id, store_id, id) = ($1, $2, $10))
            END AS absolute
         )
         INSERT INTO pos.device_sessions (
            tenant_id, store_id, id, device_id, membership_id, refresh_token_hash, family_id,
            expires_at, access_token_hash, access_expires_at, issued_auth_version, pin_version
         )
         SELECT $1, $2, $3, $4, $5, $6, $7, absolute, $8, LEAST(now() + INTERVAL '15 minutes', absolute), $9, $11
         FROM deadline
         RETURNING EXTRACT(epoch FROM (access_expires_at - now()))::int",
    )
    .bind(identity.tenant_id)
    .bind(identity.store_id)
    .bind(Uuid::new_v4())
    .bind(identity.device_id)
    .bind(identity.membership_id)
    .bind(refresh.hash().as_slice())
    .bind(family_id)
    .bind(access.hash().as_slice())
    .bind(identity.permission_epoch)
    .bind(prior_id)
    .bind(identity.pin_version)
    .fetch_one(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(DeviceGrant {
        identity,
        access,
        refresh,
        expires_in,
    })
}

async fn revoke_family(tx: &mut Transaction<'_, Postgres>, session: &Session) -> Result<()> {
    sqlx::query(
        "UPDATE pos.device_sessions SET revoked_at = now()
         WHERE (tenant_id, store_id, device_id, family_id) = ($1, $2, $3, $4)
         AND revoked_at IS NULL",
    )
    .bind(session.identity.tenant_id)
    .bind(session.identity.store_id)
    .bind(session.identity.device_id)
    .bind(session.family_id)
    .execute(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(())
}

async fn audit(
    tx: &mut Transaction<'_, Postgres>,
    identity: &DeviceIdentity,
    action: &str,
    request_id: Uuid,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO pos.audit_events
            (tenant_id, id, store_id, actor_id, device_id, action, target_type, target_id, request_id)
         VALUES ($1, $2, $3, $4, $5, $6, 'DEVICE', $5, $7)",
    )
    .bind(identity.tenant_id)
    .bind(Uuid::new_v4())
    .bind(identity.store_id)
    .bind(identity.membership_id)
    .bind(identity.device_id)
    .bind(action)
    .bind(request_id)
    .execute(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(())
}

fn unavailable(_: sqlx::Error) -> AuthError {
    AuthError::Unavailable
}
