//! Opaque authentication credentials and shared failure categories.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum AuthError {
    InvalidRequest,
    Rejected,
    Forbidden,
    Conflict,
    ReauthenticationRequired,
    RateLimited { retry_seconds: u16 },
    Unavailable,
}

pub type Result<T> = std::result::Result<T, AuthError>;

pub struct OpaqueToken(Zeroizing<[u8; 32]>);

impl OpaqueToken {
    pub fn generate() -> Result<Self> {
        let mut token = Zeroizing::new([0; 32]);
        getrandom::fill(token.as_mut()).map_err(|_| AuthError::Unavailable)?;
        Ok(Self(token))
    }

    pub fn parse(proof: &str) -> Result<Self> {
        if proof.len() != 43 {
            return Err(AuthError::Rejected);
        }
        let mut bytes = Zeroizing::new([0; 32]);
        let decoded = URL_SAFE_NO_PAD
            .decode_slice(proof, bytes.as_mut())
            .map_err(|_| AuthError::Rejected)?;
        if decoded != bytes.len() {
            return Err(AuthError::Rejected);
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn opaque_token_roundtrip_keeps_only_a_stable_digest() {
        let token = OpaqueToken::generate().expect("get OS randomness");
        let wire = token.expose_for_delivery();
        assert_eq!(OpaqueToken::parse(&wire).unwrap().hash(), token.hash());
        assert_ne!(OpaqueToken::generate().unwrap().hash(), token.hash());
    }
}
