//! Device credential format and PIN verification policy for CORE-02.

use argon2::{
    Algorithm, Argon2, Params, Version,
    password_hash::{PasswordVerifier, phc::PasswordHash},
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum DeviceAuthError {
    InvalidRequest,
    Rejected,
    RateLimited { retry_seconds: u16 },
    Unavailable,
}

pub type Result<T> = std::result::Result<T, DeviceAuthError>;

pub struct DeviceToken(Zeroizing<[u8; 32]>);

impl DeviceToken {
    pub fn generate() -> Result<Self> {
        let mut token = Zeroizing::new([0; 32]);
        getrandom::fill(token.as_mut()).map_err(|_| DeviceAuthError::Unavailable)?;
        Ok(Self(token))
    }

    pub fn parse(proof: &str) -> Result<Self> {
        if proof.len() != 43 {
            return Err(DeviceAuthError::Rejected);
        }
        let mut bytes = Zeroizing::new([0; 32]);
        let decoded = URL_SAFE_NO_PAD
            .decode_slice(proof, bytes.as_mut())
            .map_err(|_| DeviceAuthError::Rejected)?;
        if decoded != bytes.len() {
            return Err(DeviceAuthError::Rejected);
        }
        Ok(Self(bytes))
    }

    pub fn expose_for_delivery(&self) -> Zeroizing<String> {
        Zeroizing::new(URL_SAFE_NO_PAD.encode(self.0.as_ref()))
    }

    pub fn hash(&self) -> [u8; 32] {
        Sha256::digest(self.0.as_ref()).into()
    }
}

pub fn validate_pin(pin: &str) -> Result<()> {
    const COMMON: &[&str] = &["123456", "654321", "123123", "112233", "121212", "000123"];
    if pin.len() != 6
        || !pin.bytes().all(|byte| byte.is_ascii_digit())
        || pin.bytes().all(|byte| byte == pin.as_bytes()[0])
        || COMMON.contains(&pin)
    {
        return Err(DeviceAuthError::InvalidRequest);
    }
    Ok(())
}

pub fn verify_pin(pin: &str, verifier: &str, pepper: &[u8; 32]) -> Result<bool> {
    let hash = PasswordHash::new(verifier).map_err(|_| DeviceAuthError::Unavailable)?;
    let argon = Argon2::new_with_secret(
        pepper,
        Algorithm::Argon2id,
        Version::V0x13,
        Params::default(),
    )
    .map_err(|_| DeviceAuthError::Unavailable)?;
    Ok(argon.verify_password(pin.as_bytes(), &hash).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_common_pin_sequences_and_non_ascii_digits() {
        for invalid in ["123456", "000000", "１２３４５６", "1324", "12 456"] {
            assert_eq!(validate_pin(invalid), Err(DeviceAuthError::InvalidRequest));
        }
        assert_eq!(validate_pin("516209"), Ok(()));
    }

    #[test]
    fn opaque_token_roundtrip_keeps_only_a_stable_digest() {
        let token = DeviceToken::generate().expect("get OS randomness");
        let wire = token.expose_for_delivery();
        assert_eq!(DeviceToken::parse(&wire).unwrap().hash(), token.hash());
        assert_ne!(DeviceToken::generate().unwrap().hash(), token.hash());
    }
}
