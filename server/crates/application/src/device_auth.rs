//! Device credential format and PIN verification policy for CORE-02.

use crate::authentication::{AuthError, Result};
use argon2::{
    Algorithm, Argon2, Params, Version,
    password_hash::{PasswordVerifier, phc::PasswordHash},
};

pub fn validate_pin(pin: &str) -> Result<()> {
    const COMMON: &[&str] = &["123456", "654321", "123123", "112233", "121212", "000123"];
    if pin.len() != 6
        || !pin.bytes().all(|byte| byte.is_ascii_digit())
        || pin.bytes().all(|byte| byte == pin.as_bytes()[0])
        || COMMON.contains(&pin)
    {
        return Err(AuthError::InvalidRequest);
    }
    Ok(())
}

pub fn verify_pin(pin: &str, verifier: &str, pepper: &[u8; 32]) -> Result<bool> {
    let hash = PasswordHash::new(verifier).map_err(|_| AuthError::Unavailable)?;
    let argon = Argon2::new_with_secret(
        pepper,
        Algorithm::Argon2id,
        Version::V0x13,
        Params::default(),
    )
    .map_err(|_| AuthError::Unavailable)?;
    Ok(argon.verify_password(pin.as_bytes(), &hash).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_common_pin_sequences_and_non_ascii_digits() {
        for invalid in ["123456", "000000", "１２３４５６", "1324", "12 456"] {
            assert_eq!(validate_pin(invalid), Err(AuthError::InvalidRequest));
        }
        assert_eq!(validate_pin("516209"), Ok(()));
    }
}
