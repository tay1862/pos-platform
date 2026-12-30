//! PostgreSQL and SMTP adapters for owner enrollment.

use std::{net::IpAddr, time::Duration};

use lettre::{
    AsyncSmtpTransport, AsyncTransport, Message, Tokio1Executor, message::Mailbox,
    transport::smtp::authentication::Credentials,
};
use pos_application::owner_enrollment::{EnrollmentError, EnrollmentStore, VerificationMail};
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction, postgres::PgPoolOptions};
use uuid::Uuid;

const REGISTER_PER_PEER: i32 = 30;
const REGISTER_PER_EMAIL: i32 = 5;
const VERIFY_PER_PEER: i32 = 30;

type Result<T> = std::result::Result<T, EnrollmentError>;

#[derive(Clone)]
pub struct PgEnrollment {
    pool: PgPool,
}

impl PgEnrollment {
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

        let is_enrollment_login = sqlx::query_scalar::<_, bool>(
            "SELECT pg_has_role(current_user, 'pos_owner_enrollment', 'USAGE')
             AND NOT pg_has_role(current_user, 'pos_migrator', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_runtime', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_worker', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_scope_reader', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_owner_auth', 'MEMBER')
             AND NOT pg_has_role(current_user, 'pos_device_auth', 'MEMBER')
             AND NOT has_any_column_privilege(current_user, 'pos.owner_credentials', 'SELECT, UPDATE')
             AND NOT has_any_column_privilege(current_user, 'pos.employee_credentials', 'SELECT, INSERT, UPDATE')
             AND NOT has_any_column_privilege(current_user, 'pos.device_sessions', 'SELECT, INSERT, UPDATE')
             AND NOT has_any_column_privilege(current_user, 'pos.tickets', 'SELECT, INSERT, UPDATE')
             AND NOT EXISTS (
                SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = current_user
                AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole OR rolreplication)
             )
             AND has_table_privilege(current_user, 'pos_private.owner_email_proofs', 'INSERT')",
        )
        .fetch_one(&pool)
        .await
        .map_err(unavailable)?;

        if !is_enrollment_login {
            return Err(EnrollmentError::Unavailable);
        }
        Ok(Self { pool })
    }
}

impl EnrollmentStore for PgEnrollment {
    async fn reserve_email_proof(
        &self,
        email: &str,
        delivery_email: &str,
        peer: IpAddr,
        proof_hash: [u8; 32],
    ) -> Result<()> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        if !charge(
            &mut tx,
            "register_peer",
            &peer.to_string(),
            REGISTER_PER_PEER,
        )
        .await?
        {
            return Err(EnrollmentError::RateLimited);
        }
        if !charge(&mut tx, "register_email", email, REGISTER_PER_EMAIL).await? {
            // The peer attempt still counts if the address is already throttled.
            tx.commit().await.map_err(unavailable)?;
            return Err(EnrollmentError::RateLimited);
        }

        sqlx::query(
            "INSERT INTO pos_private.owner_email_proofs (proof_hash, normalized_email, delivery_email, expires_at)
             VALUES ($1, $2, $3, now() + INTERVAL '15 minutes')",
        )
        .bind(proof_hash.as_slice())
        .bind(email)
        .bind(delivery_email)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)
    }

    async fn check_email_proof(&self, peer: IpAddr, proof_hash: [u8; 32]) -> Result<()> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        if !charge(&mut tx, "verify_peer", &peer.to_string(), VERIFY_PER_PEER).await? {
            return Err(EnrollmentError::RateLimited);
        }
        let valid: bool = sqlx::query_scalar(
            "SELECT EXISTS (
                SELECT 1 FROM pos_private.owner_email_proofs
                WHERE proof_hash = $1 AND consumed_at IS NULL AND expires_at > now()
             )",
        )
        .bind(proof_hash.as_slice())
        .fetch_one(tx.as_mut())
        .await
        .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)?;
        if valid {
            Ok(())
        } else {
            Err(EnrollmentError::InvalidProof)
        }
    }

    async fn create_owner_credential(&self, proof_hash: [u8; 32], verifier: &str) -> Result<()> {
        let mut tx = self.pool.begin().await.map_err(unavailable)?;
        let (email, delivery_email): (String, String) = sqlx::query_as(
            "UPDATE pos_private.owner_email_proofs SET consumed_at = now()
             WHERE proof_hash = $1 AND consumed_at IS NULL AND expires_at > now()
             RETURNING normalized_email, delivery_email",
        )
        .bind(proof_hash.as_slice())
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(EnrollmentError::InvalidProof)?;

        let user_id = Uuid::new_v4();
        let inserted = sqlx::query(
            "INSERT INTO pos.users (id, normalized_email, status) VALUES ($1, $2, 'ACTIVE')
             ON CONFLICT DO NOTHING",
        )
        .bind(user_id)
        .bind(email)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if inserted.rows_affected() == 0 {
            tx.commit().await.map_err(unavailable)?;
            return Err(EnrollmentError::InvalidProof);
        }

        sqlx::query(
            "INSERT INTO pos.owner_credentials (user_id, password_verifier) VALUES ($1, $2)",
        )
        .bind(user_id)
        .bind(verifier)
        .execute(tx.as_mut())
        .await
        .map_err(unavailable)?;
        sqlx::query("INSERT INTO pos_private.verified_owner_emails (user_id, delivery_email) VALUES ($1, $2)")
            .bind(user_id)
            .bind(delivery_email)
            .execute(tx.as_mut())
            .await
            .map_err(unavailable)?;
        tx.commit().await.map_err(unavailable)
    }
}

async fn charge(
    tx: &mut Transaction<'_, Postgres>,
    kind: &str,
    subject: &str,
    maximum: i32,
) -> Result<bool> {
    let subject_hash = Sha256::digest(subject.as_bytes());
    let result = sqlx::query(
        "INSERT INTO pos_private.owner_enrollment_limits AS limits
            (kind, subject_hash, attempts, window_end)
         VALUES ($1, $2, 1, now() + INTERVAL '15 minutes')
         ON CONFLICT (kind, subject_hash) DO UPDATE SET
             attempts = CASE WHEN limits.window_end <= now() THEN 1 ELSE limits.attempts + 1 END,
             window_end = CASE WHEN limits.window_end <= now()
                 THEN now() + INTERVAL '15 minutes' ELSE limits.window_end END
         WHERE limits.window_end <= now() OR limits.attempts < $3",
    )
    .bind(kind)
    .bind(subject_hash.as_slice())
    .bind(maximum)
    .execute(tx.as_mut())
    .await
    .map_err(unavailable)?;
    Ok(result.rows_affected() == 1)
}

fn unavailable(_: sqlx::Error) -> EnrollmentError {
    EnrollmentError::Unavailable
}

#[derive(Clone)]
pub struct SmtpVerificationMail {
    transport: AsyncSmtpTransport<Tokio1Executor>,
    sender: Mailbox,
}

impl SmtpVerificationMail {
    pub fn new(relay: &str, sender: &str, username: String, password: String) -> Result<Self> {
        let sender = sender.parse().map_err(|_| EnrollmentError::Unavailable)?;
        let transport = AsyncSmtpTransport::<Tokio1Executor>::starttls_relay(relay)
            .map_err(|_| EnrollmentError::Unavailable)?
            .credentials(Credentials::new(username, password))
            .timeout(Some(Duration::from_secs(10)))
            .build();
        Ok(Self { transport, sender })
    }
}

impl VerificationMail for SmtpVerificationMail {
    async fn send_email_proof(&self, delivery_email: &str, proof: &str) -> Result<()> {
        self.send_code(
            delivery_email,
            "Kanghan Valley POS email verification",
            "ລະຫັດຢືນຢັນອີເມວ / Email verification code",
            proof,
        )
        .await
    }
}

impl pos_application::owner_factors::PasskeySetupMail for SmtpVerificationMail {
    async fn send_setup_code(
        &self,
        delivery_email: &str,
        proof: &str,
    ) -> pos_application::authentication::Result<()> {
        self.send_code(
            delivery_email,
            "Kanghan Valley POS passkey setup",
            "ລະຫັດຕັ້ງ passkey / Passkey setup code",
            proof,
        )
        .await
        .map_err(|_| pos_application::authentication::AuthError::Unavailable)
    }
}

impl pos_application::owner_factors::RecoveryMail for SmtpVerificationMail {
    async fn send_recovery_code(
        &self,
        delivery_email: &str,
        proof: &str,
    ) -> pos_application::authentication::Result<()> {
        self.send_code(
            delivery_email,
            "Kanghan Valley POS account recovery",
            "ລະຫັດກູ້ບັນຊີ / Account recovery email code",
            proof,
        )
        .await
        .map_err(|_| pos_application::authentication::AuthError::Unavailable)
    }
}

impl SmtpVerificationMail {
    async fn send_code(
        &self,
        address: &str,
        subject: &str,
        label: &str,
        proof: &str,
    ) -> Result<()> {
        let to = address.parse().map_err(|_| EnrollmentError::InvalidInput)?;
        let email = Message::builder()
            .from(self.sender.clone())
            .to(to)
            .subject(subject)
            .body(format!(
                "{label}:\n{proof}\n\nThis code expires after 15 minutes and can be used once. \
                 If you did not request it, you can ignore this message."
            ))
            .map_err(|_| EnrollmentError::Unavailable)?;
        self.transport
            .send(email)
            .await
            .map_err(|_| EnrollmentError::Unavailable)?;
        Ok(())
    }
}
