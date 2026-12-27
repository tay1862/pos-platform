//! CORE-02 owner email proof and credential creation. Sessions are a separate operation.

use std::{future::Future, net::IpAddr, sync::Arc};

use argon2::{Argon2, password_hash::PasswordHasher};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use email_address::{EmailAddress, Options};
use sha2::{Digest, Sha256};
use tokio::sync::Semaphore;
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum EnrollmentError {
    InvalidInput,
    InvalidProof,
    RateLimited,
    Unavailable,
}

type Result<T> = std::result::Result<T, EnrollmentError>;

/// Stores short-lived proofs, credential verifiers and persistent attempt limits.
pub trait EnrollmentStore: Send + Sync {
    fn reserve_email_proof(
        &self,
        normalized_email: &str,
        delivery_email: &str,
        peer: IpAddr,
        proof_hash: [u8; 32],
    ) -> impl Future<Output = Result<()>> + Send;

    fn check_email_proof(
        &self,
        peer: IpAddr,
        proof_hash: [u8; 32],
    ) -> impl Future<Output = Result<()>> + Send;

    /// Recheck and consume the proof in the same transaction as credential creation.
    fn create_owner_credential(
        &self,
        proof_hash: [u8; 32],
        verifier: &str,
    ) -> impl Future<Output = Result<()>> + Send;
}

pub trait VerificationMail: Send + Sync {
    fn send_email_proof(
        &self,
        delivery_email: &str,
        proof: &str,
    ) -> impl Future<Output = Result<()>> + Send;
}

#[derive(Clone)]
pub struct OwnerEnrollment<Store, Mail> {
    store: Store,
    mail: Mail,
    hash_slots: Arc<Semaphore>,
}

impl<Store: EnrollmentStore, Mail: VerificationMail> OwnerEnrollment<Store, Mail> {
    pub fn new(store: Store, mail: Mail) -> Self {
        Self {
            store,
            mail,
            hash_slots: Arc::new(Semaphore::new(4)),
        }
    }

    pub async fn register(&self, email: String, peer: IpAddr) -> Result<()> {
        let delivery_email = email.trim();
        let email = normalize_email(delivery_email)?;
        let mut bytes = Zeroizing::new([0u8; 32]);
        getrandom::fill(bytes.as_mut()).map_err(|_| EnrollmentError::Unavailable)?;
        let proof = Zeroizing::new(URL_SAFE_NO_PAD.encode(bytes.as_ref()));

        self.store
            .reserve_email_proof(
                &email,
                delivery_email,
                peer.to_canonical(),
                digest(bytes.as_ref()),
            )
            .await?;
        self.mail.send_email_proof(delivery_email, &proof).await
    }

    pub async fn verify_email(&self, proof: String, password: String, peer: IpAddr) -> Result<()> {
        let proof = Zeroizing::new(proof);
        let password = Zeroizing::new(password);
        if password.len() > 256 || password.chars().count() < 12 {
            return Err(EnrollmentError::InvalidInput);
        }

        let proof_hash = parse_proof(&proof)?;
        self.store
            .check_email_proof(peer.to_canonical(), proof_hash)
            .await?;

        let slot = self
            .hash_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| EnrollmentError::Unavailable)?;
        let verifier = tokio::task::spawn_blocking(move || {
            let _slot = slot;
            Argon2::default()
                .hash_password(password.as_bytes())
                .map(|hash| Zeroizing::new(hash.to_string()))
                .map_err(|_| EnrollmentError::Unavailable)
        })
        .await
        .map_err(|_| EnrollmentError::Unavailable)??;
        self.store
            .create_owner_credential(proof_hash, &verifier)
            .await
    }
}

pub(crate) fn normalize_email(email: &str) -> Result<String> {
    let normalized = email.trim().to_ascii_lowercase();
    if !normalized.is_ascii()
        || normalized.len() > 254
        || EmailAddress::parse_with_options(&normalized, Options::default().without_display_text())
            .is_err()
    {
        return Err(EnrollmentError::InvalidInput);
    }
    Ok(normalized)
}

fn parse_proof(proof: &str) -> Result<[u8; 32]> {
    if proof.len() != 43 {
        return Err(EnrollmentError::InvalidProof);
    }
    let mut bytes = Zeroizing::new([0; 32]);
    let decoded = URL_SAFE_NO_PAD
        .decode_slice(proof, bytes.as_mut())
        .map_err(|_| EnrollmentError::InvalidProof)?;
    if decoded != bytes.len() {
        return Err(EnrollmentError::InvalidProof);
    }
    Ok(digest(bytes.as_ref()))
}

fn digest(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonicalizes_a_single_address_and_rejects_header_injection() {
        assert_eq!(
            normalize_email("  Owner@Example.com  "),
            Ok("owner@example.com".to_owned())
        );
        assert_eq!(
            normalize_email("owner@example.com\r\nBcc: other@example.com"),
            Err(EnrollmentError::InvalidInput)
        );
    }

    #[test]
    fn proof_accepts_only_canonical_256_bit_url_safe_tokens() {
        let bytes = [11u8; 32];
        let proof = URL_SAFE_NO_PAD.encode(bytes);
        assert_eq!(parse_proof(&proof), Ok(digest(&bytes)));
        assert_eq!(parse_proof("too-short"), Err(EnrollmentError::InvalidProof));
        assert_eq!(
            parse_proof(&(proof + "=")),
            Err(EnrollmentError::InvalidProof)
        );
    }
}
