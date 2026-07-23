//! Signing provider and XAdES signer boundaries.

use crate::model::{CertificateChain, KeyRef, SignDigestRequest, SignatureBytes};
use async_trait::async_trait;

#[derive(Debug, thiserror::Error)]
pub enum SigningError {
    #[error("key not found: {0}")]
    KeyNotFound(String),
    #[error("unsupported digest algorithm")]
    UnsupportedAlgorithm,
    #[error("provider refused export")]
    ExportRefused,
    #[error("{0}")]
    Internal(String),
}

#[async_trait]
pub trait SigningProvider: Send + Sync {
    async fn certificate_chain(&self, key_ref: &KeyRef) -> Result<CertificateChain, SigningError>;
    async fn sign_digest(
        &self,
        request: SignDigestRequest<'_>,
    ) -> Result<SignatureBytes, SigningError>;
}
