//! Owner password and user-verified WebAuthn ceremonies for a single HTTPS origin.

use std::{future::Future, sync::Arc, time::Duration};

use argon2::{
    Argon2,
    password_hash::{PasswordHasher, PasswordVerifier, phc::PasswordHash},
};
use tokio::sync::Semaphore;
use webauthn_rs::prelude::*;
use zeroize::Zeroizing;

use crate::{
    authentication::{AuthError, OpaqueToken, Result},
    owner_enrollment::normalize_email,
};

pub trait RecoveryMail: Send + Sync {
    fn send_recovery_code(
        &self,
        address: &str,
        code: &str,
    ) -> impl Future<Output = Result<()>> + Send;
}

pub trait PasskeySetupMail: Send + Sync {
    fn send_setup_code(&self, address: &str, code: &str)
    -> impl Future<Output = Result<()>> + Send;
}

#[derive(Clone)]
pub struct OwnerFactors {
    pub webauthn: Webauthn,
    pub origin: String,
    dummy_verifier: Arc<str>,
    hash_slots: Arc<Semaphore>,
}

impl OwnerFactors {
    pub fn new(https_origin: &str) -> Result<Self> {
        let url = Url::parse(https_origin).map_err(|_| AuthError::InvalidRequest)?;
        let origin = url.origin().ascii_serialization();
        if url.scheme() != "https" || origin != https_origin.trim_end_matches('/') {
            return Err(AuthError::InvalidRequest);
        }
        let rp = url.domain().ok_or(AuthError::InvalidRequest)?;
        let webauthn = WebauthnBuilder::new(rp, &url)
            .map_err(|_| AuthError::InvalidRequest)?
            .rp_name("Kanghan Valley POS")
            .timeout(Duration::from_secs(300))
            .build()
            .map_err(|_| AuthError::InvalidRequest)?;
        let dummy_password = OpaqueToken::generate()?.expose_for_delivery();
        let dummy_verifier = Argon2::default()
            .hash_password(dummy_password.as_bytes())
            .map_err(|_| AuthError::Unavailable)?
            .to_string();
        Ok(Self {
            webauthn,
            origin,
            dummy_verifier: dummy_verifier.into(),
            hash_slots: Arc::new(Semaphore::new(4)),
        })
    }

    pub fn email(input: &str) -> Result<String> {
        normalize_email(input).map_err(|_| AuthError::InvalidRequest)
    }

    pub async fn hash_replacement_password(&self, password: String) -> Result<Zeroizing<String>> {
        let password = Zeroizing::new(password);
        if password.len() > 256 || password.chars().count() < 12 {
            return Err(AuthError::InvalidRequest);
        }
        let slot = self
            .hash_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| AuthError::Unavailable)?;
        tokio::task::spawn_blocking(move || {
            let _slot = slot;
            Argon2::default()
                .hash_password(password.as_bytes())
                .map(|hash| Zeroizing::new(hash.to_string()))
                .map_err(|_| AuthError::Unavailable)
        })
        .await
        .map_err(|_| AuthError::Unavailable)?
    }

    pub async fn verify_password(&self, password: String, verifier: Option<&str>) -> Result<bool> {
        let password = Zeroizing::new(password);
        if password.is_empty() || password.len() > 256 {
            return Err(AuthError::InvalidRequest);
        }
        let has_account = verifier.is_some();
        let verifier = Zeroizing::new(verifier.unwrap_or(&self.dummy_verifier).to_owned());
        let slot = self
            .hash_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| AuthError::Unavailable)?;
        tokio::task::spawn_blocking(move || {
            let _slot = slot;
            let hash = PasswordHash::new(&verifier).map_err(|_| AuthError::Unavailable)?;
            let matches = Argon2::default()
                .verify_password(password.as_bytes(), &hash)
                .is_ok();
            Ok(has_account && matches)
        })
        .await
        .map_err(|_| AuthError::Unavailable)?
    }
}
