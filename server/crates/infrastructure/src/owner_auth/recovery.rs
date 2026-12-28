//! Owner recovery requires an offline recovery code and the previously verified mailbox.

use std::net::IpAddr;

use pos_application::authentication::{AuthError, OpaqueToken, Result};
use serde_json::Value;
use sqlx::{Postgres, Transaction};
use uuid::Uuid;
use webauthn_rs::prelude::{
    CreationChallengeResponse, PasskeyRegistration, RegisterPublicKeyCredential,
};

use super::{PgOwnerAuth, audit, ceremony, charge, lock_family, lock_owner, unavailable};

pub struct RecoveryStart {
    pub handle: OpaqueToken,
    pub mail: Option<(String, OpaqueToken)>,
}

struct RecoveryProof {
    user_id: Uuid,
    version: i64,
    recovery_hash: Vec<u8>,
    delivery_email: String,
}

impl PgOwnerAuth {
    pub async fn issue_recovery_code(&self, access: &str, request: Uuid) -> Result<OpaqueToken> {
        let hash = OpaqueToken::parse(access)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let (user, version, _) = session(&mut tx, &hash).await?;
        lock_owner(&mut tx, user, version).await?;
        lock_family(&mut tx, &hash, false)
            .await?
            .ok_or(AuthError::Rejected)?;
        let (_, _, recent) = session(&mut tx, &hash).await?;
        if !recent {
            return Err(AuthError::ReauthenticationRequired);
        }
        let code = OpaqueToken::generate()?;
        sqlx::query(
            "INSERT INTO pos_private.owner_recovery_codes (user_id, credential_version, code_hash)
             VALUES ($1, $2, $3) ON CONFLICT (user_id) DO UPDATE SET
               code_hash = EXCLUDED.code_hash, credential_version = EXCLUDED.credential_version",
        )
        .bind(user)
        .bind(version)
        .bind(code.hash().as_slice())
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        audit(&mut tx, request, user, "RECOVERY_CODE_CREATED").await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(code)
    }

    pub async fn start_recovery(
        &self,
        address: &str,
        backup: &str,
        peer: IpAddr,
    ) -> Result<RecoveryStart> {
        let email = pos_application::owner_factors::OwnerFactors::email(address)?;
        self.recovery_limit(peer, Some(&email)).await?;
        let handle = OpaqueToken::generate()?;
        let mut result = RecoveryStart { handle, mail: None };
        let Ok(backup) = OpaqueToken::parse(backup) else {
            return Ok(result);
        };
        let mail_code = OpaqueToken::generate()?;
        let destination: Option<String> = sqlx::query_scalar(
            "WITH authorized AS (
                 SELECT u.id, c.credential_version, e.delivery_email, r.code_hash
                 FROM pos.users u JOIN pos.owner_credentials c ON c.user_id = u.id
                 JOIN pos_private.verified_owner_emails e ON e.user_id = u.id
                 JOIN pos_private.owner_recovery_codes r ON r.user_id = c.user_id AND r.credential_version = c.credential_version
                 WHERE u.normalized_email = $1 AND u.status = 'ACTIVE' AND r.code_hash = $2
             ), issued AS (
                 INSERT INTO pos_private.owner_recovery_attempts
                     (handle_hash, user_id, credential_version, recovery_hash, mail_hash, expires_at)
                 SELECT $3, id, credential_version, code_hash, $4, now() + INTERVAL '15 minutes' FROM authorized
                 RETURNING user_id
             ) SELECT authorized.delivery_email FROM authorized JOIN issued ON issued.user_id = authorized.id",
        )
        .bind(email).bind(backup.hash().as_slice()).bind(result.handle.hash().as_slice()).bind(mail_code.hash().as_slice())
        .fetch_optional(&self.pool).await.map_err(unavailable)?;
        result.mail = destination.map(|destination| (destination, mail_code));
        Ok(result)
    }

    pub async fn prepare_recovery(
        &self,
        handle: &str,
        mail: &str,
        peer: IpAddr,
    ) -> Result<(OpaqueToken, CreationChallengeResponse)> {
        self.recovery_limit(peer, None).await?;
        let handle = OpaqueToken::parse(handle)?.hash();
        let mail = OpaqueToken::parse(mail)?.hash();
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let (owner, version): (Uuid, i64) = sqlx::query_as(
            "SELECT user_id, credential_version FROM pos_private.owner_recovery_attempts
             WHERE handle_hash = $1 AND mail_hash = $2 AND expires_at > now()",
        )
        .bind(handle.as_slice())
        .bind(mail.as_slice())
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(AuthError::Rejected)?;
        lock_owner(&mut tx, owner, version).await?;
        let (user_id, version, recovery_hash, delivery_email) = sqlx::query_as(
            "WITH accepted AS (
                 DELETE FROM pos_private.owner_recovery_attempts a WHERE a.handle_hash = $1 AND a.mail_hash = $2
                   AND a.expires_at > now() RETURNING a.user_id, a.credential_version, a.recovery_hash
             ) SELECT a.user_id, a.credential_version, a.recovery_hash, e.delivery_email
             FROM accepted a JOIN pos_private.verified_owner_emails e ON e.user_id = a.user_id
             JOIN pos_private.owner_recovery_codes r ON r.user_id = a.user_id AND r.credential_version = a.credential_version
                 AND r.code_hash = a.recovery_hash",
        )
        .bind(handle.as_slice()).bind(mail.as_slice())
        .fetch_optional(tx.as_mut()).await.map_err(unavailable)?.ok_or(AuthError::Rejected)?;
        let proof = RecoveryProof {
            user_id,
            version,
            recovery_hash,
            delivery_email,
        };
        let current = super::current_passkey(&mut tx, proof.user_id)
            .await?
            .ok_or(AuthError::Rejected)?;
        let (options, state) = self
            .factors
            .webauthn
            .start_passkey_registration(
                proof.user_id,
                &proof.delivery_email,
                &proof.delivery_email,
                Some(vec![current.0.cred_id().clone()]),
            )
            .map_err(unavailable)?;
        let next_handle = OpaqueToken::generate()?;
        sqlx::query(
            "INSERT INTO pos_private.owner_recovery_attempts
                 (handle_hash, user_id, credential_version, recovery_hash, ceremony, expires_at)
             VALUES ($1, $2, $3, $4, $5, now() + INTERVAL '5 minutes')",
        )
        .bind(next_handle.hash().as_slice())
        .bind(proof.user_id)
        .bind(proof.version)
        .bind(proof.recovery_hash)
        .bind(serde_json::to_value(state).map_err(unavailable)?)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        Ok((next_handle, options))
    }

    pub async fn finish_recovery(
        &self,
        handle: &str,
        password: String,
        credential: &RegisterPublicKeyCredential,
        peer: IpAddr,
        request: Uuid,
    ) -> Result<OpaqueToken> {
        self.recovery_limit(peer, None).await?;
        let handle = OpaqueToken::parse(handle)?.hash();
        let state: Option<Value> = sqlx::query_scalar(
            "SELECT ceremony FROM pos_private.owner_recovery_attempts
             WHERE handle_hash = $1 AND ceremony IS NOT NULL AND expires_at > now()",
        )
        .bind(handle.as_slice())
        .fetch_optional(&self.pool)
        .await
        .map_err(unavailable)?;
        let state: PasskeyRegistration = ceremony(Some(state.ok_or(AuthError::Rejected)?))?;
        let key = self
            .factors
            .webauthn
            .finish_passkey_registration(credential, &state)
            .map_err(|_| AuthError::Rejected)?;
        let verifier = self.factors.hash_replacement_password(password).await?;
        let next_code = OpaqueToken::generate()?;
        let completed: bool = sqlx::query_scalar(
            "SELECT pos_private.complete_owner_recovery($1, $2, $3, $4, $5, $6)",
        )
        .bind(handle.as_slice())
        .bind(verifier.as_str())
        .bind::<&[u8]>(key.cred_id().as_ref())
        .bind(serde_json::to_value(&key).map_err(unavailable)?)
        .bind(next_code.hash().as_slice())
        .bind(request)
        .fetch_one(&self.pool)
        .await
        .map_err(unavailable)?;
        if !completed {
            return Err(AuthError::Rejected);
        }
        Ok(next_code)
    }

    async fn recovery_limit(&self, peer: IpAddr, address: Option<&str>) -> Result<()> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let mut allowed = charge(
            &mut tx,
            "recovery_peer",
            &peer.to_canonical().to_string(),
            30,
        )
        .await?;
        if let Some(address) = address.filter(|_| allowed) {
            allowed = charge(&mut tx, "recovery_email", address, 5).await?;
        }
        tx.commit().await.map_err(unavailable)?;
        if !allowed {
            return Err(AuthError::RateLimited { retry_seconds: 900 });
        }
        Ok(())
    }
}

async fn session(tx: &mut Transaction<'_, Postgres>, hash: &[u8; 32]) -> Result<(Uuid, i64, bool)> {
    sqlx::query_as(
        "SELECT s.user_id, s.credential_version, f.created_at > statement_timestamp() - INTERVAL '5 minutes'
         FROM pos_private.owner_web_sessions s JOIN pos_private.owner_web_families f ON f.id = s.family_id
         JOIN pos.owner_credentials c ON c.user_id = s.user_id AND c.credential_version = s.credential_version
         JOIN pos.users u ON u.id = c.user_id AND u.status = 'ACTIVE'
         WHERE s.token_hash = $1 AND s.rotated_at IS NULL AND s.revoked_at IS NULL AND f.revoked_at IS NULL
           AND s.expires_at > statement_timestamp() AND f.expires_at > statement_timestamp()",
    )
    .bind(hash.as_slice()).fetch_optional(tx.as_mut()).await.map_err(unavailable)?.ok_or(AuthError::Rejected)
}
