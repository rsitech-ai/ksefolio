//! Shared XAdES model types. Secret material intentionally omits Debug.

use zeroize::{Zeroize, ZeroizeOnDrop};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeyRef(pub String);

#[derive(Clone)]
pub struct CertificateChain {
    /// Leaf-first DER certificates.
    pub der_certificates: Vec<Vec<u8>>,
}

#[derive(Zeroize, ZeroizeOnDrop)]
pub struct SignatureBytes(pub Vec<u8>);

pub struct SignDigestRequest<'a> {
    pub key_ref: &'a KeyRef,
    /// Raw digest bytes (SHA-256).
    pub digest: &'a [u8],
    pub algorithm: DigestAlgorithm,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DigestAlgorithm {
    Sha256,
}
