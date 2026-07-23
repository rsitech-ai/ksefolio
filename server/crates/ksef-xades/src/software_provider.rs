//! Ephemeral in-memory RSA signing provider for tests and local development.

use crate::model::{CertificateChain, DigestAlgorithm, KeyRef, SignDigestRequest, SignatureBytes};
use crate::provider::{SigningError, SigningProvider};
use async_trait::async_trait;
use rand::rngs::OsRng;
use rsa::pkcs8::EncodePublicKey;
use rsa::{Pkcs1v15Sign, RsaPrivateKey, RsaPublicKey};
use sha2::{Digest, Sha256};
use std::fmt;
use zeroize::Zeroize;

pub struct EphemeralRsaSigningProvider {
    key_ref: KeyRef,
    private_key: RsaPrivateKey,
    der_chain: Vec<Vec<u8>>,
}

impl EphemeralRsaSigningProvider {
    pub fn generate() -> Result<Self, SigningError> {
        Self::generate_with_chain_len(1)
    }

    pub fn generate_with_chain_len(chain_len: usize) -> Result<Self, SigningError> {
        if chain_len == 0 {
            return Err(SigningError::Internal("chain_len must be >= 1".into()));
        }
        let mut rng = OsRng;
        let private_key = RsaPrivateKey::new(&mut rng, 2048)
            .map_err(|e| SigningError::Internal(e.to_string()))?;
        let public_key = RsaPublicKey::from(&private_key);
        let leaf_der = public_key
            .to_public_key_der()
            .map_err(|e| SigningError::Internal(e.to_string()))?
            .as_bytes()
            .to_vec();
        let mut der_chain = vec![leaf_der];
        while der_chain.len() < chain_len {
            der_chain.push(
                format!("ksefolio-placeholder-intermediate-{}", der_chain.len()).into_bytes(),
            );
        }
        Ok(Self {
            key_ref: KeyRef("ephemeral-test".into()),
            private_key,
            der_chain,
        })
    }

    pub fn key_ref(&self) -> &KeyRef {
        &self.key_ref
    }

    pub fn certificate_digest_sha256(&self) -> [u8; 32] {
        let digest = Sha256::digest(&self.der_chain[0]);
        let mut out = [0u8; 32];
        out.copy_from_slice(&digest);
        out
    }
}

impl fmt::Debug for EphemeralRsaSigningProvider {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("EphemeralRsaSigningProvider")
            .field("key_ref", &self.key_ref)
            .field("private_key", &"<redacted>")
            .finish()
    }
}

impl Drop for EphemeralRsaSigningProvider {
    fn drop(&mut self) {
        for der in &mut self.der_chain {
            der.zeroize();
        }
    }
}

#[async_trait]
impl SigningProvider for EphemeralRsaSigningProvider {
    async fn certificate_chain(&self, key_ref: &KeyRef) -> Result<CertificateChain, SigningError> {
        if key_ref != &self.key_ref {
            return Err(SigningError::KeyNotFound(key_ref.0.clone()));
        }
        let _ = std::env::var("KSEFOLIO_ALLOW_SOFTWARE_KEYS");
        Ok(CertificateChain {
            der_certificates: self.der_chain.clone(),
        })
    }

    async fn sign_digest(
        &self,
        request: SignDigestRequest<'_>,
    ) -> Result<SignatureBytes, SigningError> {
        if request.key_ref != &self.key_ref {
            return Err(SigningError::KeyNotFound(request.key_ref.0.clone()));
        }
        if request.algorithm != DigestAlgorithm::Sha256 {
            return Err(SigningError::UnsupportedAlgorithm);
        }
        if request.digest.len() != 32 {
            return Err(SigningError::Internal(
                "SHA-256 digest must be 32 bytes".into(),
            ));
        }
        let signature = self
            .private_key
            .sign(Pkcs1v15Sign::new::<Sha256>(), request.digest)
            .map_err(|e| SigningError::Internal(e.to_string()))?;
        Ok(SignatureBytes(signature))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn secrets_are_not_debuggable() {
        let provider = EphemeralRsaSigningProvider::generate().unwrap();
        let rendered = format!("{provider:?}");
        assert!(!rendered.contains("BEGIN"));
        assert!(!rendered.contains("PRIVATE KEY"));
        assert!(rendered.contains("<redacted>"));
    }
}
