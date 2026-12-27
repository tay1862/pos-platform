//! Durable Owner password, passkey and unscoped web session state.

use std::{net::IpAddr, time::Duration};

use pos_application::{
    authentication::{AuthError, OpaqueToken, Result},
    owner_factors::OwnerFactors,
};
use serde_json::Value;
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction, postgres::PgPoolOptions};
use uuid::Uuid;
use webauthn_rs::prelude::*;
use zeroize::Zeroizing;

pub const ACCESS_SECONDS: i32 = 900;

#[derive(Clone)]
pub struct PgOwnerAuth {
    pool: PgPool,
    factors: OwnerFactors,
}

pub enum LoginStep {
    Setup {
        login: OpaqueToken,
        address: String,
        code: OpaqueToken,
    },
    SignIn {
        login: OpaqueToken,
        options: RequestChallengeResponse,
    },
}

struct Attempt {
    user_id: Uuid,
    credential_version: i64,
    ceremony: Option<Value>,
    passkey_revision: Option<i64>,
}

impl PgOwnerAuth {
    pub async fn connect(url: &str, factors: OwnerFactors) -> Result<Self> {
        let pool = PgPoolOptions::new()
            .max_connections(5)
            .acquire_timeout(Duration::from_secs(3))
            .connect(url)
            .await
            .map_err(unavailable)?;
        let scoped = sqlx::query_scalar::<_, bool>(
            "SELECT pg_has_role(current_user, 'pos_owner_auth', 'USAGE')
             AND NOT pg_has_role(current_user, 'pos_migrator', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_runtime', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_worker', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_enrollment', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_device_auth', 'MEMBER')
             AND NOT has_table_privilege(current_user, 'pos.tickets', 'SELECT')
             AND NOT has_column_privilege(current_user, 'pos.owner_credentials', 'password_verifier', 'UPDATE')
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
        Ok(Self { pool, factors })
    }

    pub fn origin(&self) -> &str {
        &self.factors.origin
    }

    pub async fn login(&self, email: &str, password: String, peer: IpAddr) -> Result<LoginStep> {
        let email = OwnerFactors::email(email)?;
        self.limit(peer, Some(&email)).await?;
        let account: Option<(Uuid, String, i64, String)> = sqlx::query_as(
            "SELECT u.id, c.password_verifier, c.credential_version, e.delivery_email
             FROM pos.users u JOIN pos.owner_credentials c ON c.user_id = u.id
             JOIN pos_private.verified_owner_emails e ON e.user_id = u.id
             WHERE u.normalized_email = $1 AND u.status = 'ACTIVE' AND c.password_verifier IS NOT NULL",
        )
        .bind(&email)
        .fetch_optional(&self.pool)
        .await
        .map_err(unavailable)?;
        let account = account
            .map(|(id, hash, version, address)| (id, Zeroizing::new(hash), version, address));
        let verifier = account.as_ref().map(|(_, hash, _, _)| hash.as_str());
        if !self.factors.verify_password(password, verifier).await? {
            return Err(AuthError::Rejected);
        }
        let (user_id, _, credential_version, address) = account.ok_or(AuthError::Rejected)?;
        let login = OpaqueToken::generate()?;
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_owner(&mut tx, user_id, credential_version).await?;
        let passkey = current_passkey(&mut tx, user_id).await?;
        let step = if let Some((passkey, revision)) = passkey {
            let (options, state) = self
                .factors
                .webauthn
                .start_passkey_authentication(&[passkey])
                .map_err(unavailable)?;
            sqlx::query(
                "INSERT INTO pos_private.owner_auth_attempts
                    (token_hash, user_id, credential_version, purpose, ceremony, passkey_revision, expires_at)
                 VALUES ($1, $2, $3, 'SIGN_IN', $4, $5, now() + INTERVAL '5 minutes')",
            )
            .bind(login.hash().as_slice())
            .bind(user_id)
            .bind(credential_version)
            .bind(serde_json::to_value(state).map_err(unavailable)?)
            .bind(revision)
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
            LoginStep::SignIn { login, options }
        } else {
            let code = OpaqueToken::generate()?;
            sqlx::query(
                "INSERT INTO pos_private.owner_auth_attempts
                    (token_hash, user_id, credential_version, purpose, email_code_hash, expires_at)
                 VALUES ($1, $2, $3, 'SETUP', $4, now() + INTERVAL '15 minutes')",
            )
            .bind(login.hash().as_slice())
            .bind(user_id)
            .bind(credential_version)
            .bind(code.hash().as_slice())
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
            LoginStep::Setup {
                login,
                address,
                code,
            }
        };
        tx.commit().await.map_err(unavailable)?;
        Ok(step)
    }

    pub async fn start_enrollment(
        &self,
        login: &str,
        code: &str,
        peer: IpAddr,
    ) -> Result<(OpaqueToken, CreationChallengeResponse)> {
        self.limit(peer, None).await?;
        let code = OpaqueToken::parse(code)?.hash();
        let setup = self.take_attempt(login, "SETUP", Some(code)).await?;
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_owner(&mut tx, setup.user_id, setup.credential_version).await?;
        if current_passkey(&mut tx, setup.user_id).await?.is_some() {
            return Err(AuthError::Rejected);
        }
        let address: String = sqlx::query_scalar(
            "SELECT delivery_email FROM pos_private.verified_owner_emails WHERE user_id = $1",
        )
        .bind(setup.user_id)
        .fetch_one(tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (options, state) = self
            .factors
            .webauthn
            .start_passkey_registration(setup.user_id, &address, &address, None)
            .map_err(unavailable)?;
        let registration = OpaqueToken::generate()?;
        sqlx::query(
            "INSERT INTO pos_private.owner_auth_attempts
                (token_hash, user_id, credential_version, purpose, ceremony, expires_at)
             VALUES ($1, $2, $3, 'REGISTER', $4, now() + INTERVAL '5 minutes')",
        )
        .bind(registration.hash().as_slice())
        .bind(setup.user_id)
        .bind(setup.credential_version)
        .bind(serde_json::to_value(state).map_err(unavailable)?)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok((registration, options))
    }

    pub async fn finish_enrollment(
        &self,
        registration: &str,
        response: &RegisterPublicKeyCredential,
        peer: IpAddr,
        request: Uuid,
    ) -> Result<()> {
        self.limit(peer, None).await?;
        let attempt = self.take_attempt(registration, "REGISTER", None).await?;
        let state: PasskeyRegistration = ceremony(attempt.ceremony)?;
        let passkey = self
            .factors
            .webauthn
            .finish_passkey_registration(response, &state)
            .map_err(|_| AuthError::Rejected)?;
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_owner(&mut tx, attempt.user_id, attempt.credential_version).await?;
        let inserted = sqlx::query(
            "INSERT INTO pos_private.owner_passkeys (user_id, credential_id, credential)
             VALUES ($1, $2, $3) ON CONFLICT DO NOTHING",
        )
        .bind(attempt.user_id)
        .bind::<&[u8]>(passkey.cred_id().as_ref())
        .bind(serde_json::to_value(passkey).map_err(unavailable)?)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if inserted.rows_affected() != 1 {
            return Err(AuthError::Rejected);
        }
        audit(&mut tx, request, attempt.user_id, "PASSKEY_ENROLLED").await?;
        tx.commit().await.map_err(unavailable)
    }

    pub async fn verify(
        &self,
        login: &str,
        response: &PublicKeyCredential,
        peer: IpAddr,
        request: Uuid,
    ) -> Result<OpaqueToken> {
        self.limit(peer, None).await?;
        let attempt = self.take_attempt(login, "SIGN_IN", None).await?;
        let state: PasskeyAuthentication = ceremony(attempt.ceremony)?;
        let verified = self
            .factors
            .webauthn
            .finish_passkey_authentication(response, &state)
            .map_err(|_| AuthError::Rejected)?;
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        lock_owner(&mut tx, attempt.user_id, attempt.credential_version).await?;
        let (mut passkey, revision) = current_passkey(&mut tx, attempt.user_id)
            .await?
            .ok_or(AuthError::Rejected)?;
        if Some(revision) != attempt.passkey_revision
            || passkey.update_credential(&verified).is_none()
        {
            return Err(AuthError::Rejected);
        }
        sqlx::query(
            "UPDATE pos_private.owner_passkeys SET credential = $2, revision = revision + 1
             WHERE user_id = $1",
        )
        .bind(attempt.user_id)
        .bind(serde_json::to_value(passkey).map_err(unavailable)?)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        let token = OpaqueToken::generate()?;
        sqlx::query(
            "INSERT INTO pos_private.owner_web_sessions (token_hash, user_id, credential_version, expires_at)
             VALUES ($1, $2, $3, now() + make_interval(secs => $4::int))",
        )
        .bind(token.hash().as_slice())
        .bind(attempt.user_id)
        .bind(attempt.credential_version)
        .bind(ACCESS_SECONDS)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        audit(&mut tx, request, attempt.user_id, "SIGNED_IN").await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(token)
    }

    pub async fn identify(&self, token: &str) -> Result<Uuid> {
        let hash = OpaqueToken::parse(token)?.hash();
        sqlx::query_scalar(
            "SELECT s.user_id FROM pos_private.owner_web_sessions s
             JOIN pos.owner_credentials c ON c.user_id = s.user_id AND c.credential_version = s.credential_version
             JOIN pos.users u ON u.id = c.user_id AND u.status = 'ACTIVE'
             WHERE s.token_hash = $1 AND s.revoked_at IS NULL AND s.expires_at > now()",
        )
        .bind(hash.as_slice())
        .fetch_optional(&self.pool)
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)
    }

    pub async fn logout(&self, token: &str, request: Uuid) -> Result<()> {
        let hash = OpaqueToken::parse(token)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let user_id = sqlx::query_scalar::<_, Uuid>(
            "UPDATE pos_private.owner_web_sessions SET revoked_at = now()
             WHERE token_hash = $1 AND revoked_at IS NULL AND expires_at > now()
             RETURNING user_id",
        )
        .bind(hash.as_slice())
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if let Some(user_id) = user_id {
            audit(&mut tx, request, user_id, "SIGNED_OUT").await?;
        }
        tx.commit().await.map_err(unavailable)
    }

    async fn take_attempt(
        &self,
        token: &str,
        purpose: &str,
        code: Option<[u8; 32]>,
    ) -> Result<Attempt> {
        let hash = OpaqueToken::parse(token)?.hash();
        let (user_id, credential_version, ceremony, passkey_revision) = sqlx::query_as(
            "DELETE FROM pos_private.owner_auth_attempts
             WHERE token_hash = $1 AND purpose = $2 AND expires_at > now()
                AND email_code_hash IS NOT DISTINCT FROM $3::bytea
             RETURNING user_id, credential_version, ceremony, passkey_revision",
        )
        .bind(hash.as_slice())
        .bind(purpose)
        .bind(code.as_ref().map(|value| value.as_slice()))
        .fetch_optional(&self.pool)
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)?;
        Ok(Attempt {
            user_id,
            credential_version,
            ceremony,
            passkey_revision,
        })
    }

    async fn limit(&self, peer: IpAddr, email: Option<&str>) -> Result<()> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let key = if email.is_some() {
            "login_peer"
        } else {
            "ceremony_peer"
        };
        let mut allowed = charge(&mut tx, key, &peer.to_canonical().to_string(), 45).await?;
        if let Some(email) = email.filter(|_| allowed) {
            allowed = charge(&mut tx, "login_email", email, 10).await?;
        }
        tx.commit().await.map_err(unavailable)?;
        if !allowed {
            return Err(AuthError::RateLimited { retry_seconds: 900 });
        }
        Ok(())
    }
}

async fn lock_owner(tx: &mut Transaction<'_, Postgres>, user_id: Uuid, version: i64) -> Result<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text, 20261227))")
        .bind(user_id)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
    let exists: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM pos.users u JOIN pos.owner_credentials c ON c.user_id = u.id
         WHERE u.id = $1 AND u.status = 'ACTIVE' AND c.credential_version = $2)",
    )
    .bind(user_id)
    .bind(version)
    .fetch_one(tx.as_mut())
    .await
    .map_err(unavailable)?;
    if !exists {
        return Err(AuthError::Rejected);
    }
    Ok(())
}

async fn current_passkey(
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
) -> Result<Option<(Passkey, i64)>> {
    let row: Option<(sqlx::types::Json<Passkey>, i64)> = sqlx::query_as(
        "SELECT credential, revision FROM pos_private.owner_passkeys WHERE user_id = $1",
    )
    .bind(user_id)
    .fetch_optional(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(row.map(|(key, revision)| (key.0, revision)))
}

async fn charge(
    tx: &mut Transaction<'_, Postgres>,
    kind: &str,
    subject: &str,
    max: i32,
) -> Result<bool> {
    let result = sqlx::query(
        "INSERT INTO pos_private.owner_auth_limits AS limits (kind, subject_hash, attempts, window_end)
         VALUES ($1, $2, 1, now() + INTERVAL '15 minutes')
         ON CONFLICT (kind, subject_hash) DO UPDATE SET
             attempts = CASE WHEN limits.window_end <= now() THEN 1 ELSE limits.attempts + 1 END,
             window_end = CASE WHEN limits.window_end <= now()
                 THEN now() + INTERVAL '15 minutes' ELSE limits.window_end END
         WHERE limits.window_end <= now() OR limits.attempts < $3",
    )
    .bind(kind)
    .bind(Sha256::digest(subject.as_bytes()).as_slice())
    .bind(max)
    .execute(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(result.rows_affected() == 1)
}

async fn audit(
    tx: &mut Transaction<'_, Postgres>,
    request: Uuid,
    user: Uuid,
    action: &str,
) -> Result<()> {
    sqlx::query("INSERT INTO pos_private.owner_auth_events (request_id, user_id, action) VALUES ($1, $2, $3)")
        .bind(request)
        .bind(user)
        .bind(action)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
    Ok(())
}

fn ceremony<T: serde::de::DeserializeOwned>(state: Option<Value>) -> Result<T> {
    serde_json::from_value(state.ok_or(AuthError::Unavailable)?).map_err(unavailable)
}

fn unavailable<E>(_: E) -> AuthError {
    AuthError::Unavailable
}
