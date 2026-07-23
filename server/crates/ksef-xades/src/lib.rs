//! Pure-Rust AuthTokenRequest 2.1 XAdES-BES signing and independent verification.

#![forbid(unsafe_code)]

pub mod algorithms;
pub mod auth_request;
pub mod c14n;
pub mod local_encrypted_provider;
pub mod model;
pub mod provider;
pub mod sign;
pub mod software_provider;
pub mod verify;

pub use algorithms::{
    DIGEST_SHA256, EXCLUSIVE_C14N, FORBIDDEN_RSA_SHA1, FORBIDDEN_SHA1_DIGEST, SIGNATURE_RSA_SHA256,
    TRANSFORM_ENVELOPED, TYPE_SIGNED_PROPERTIES,
};
pub use auth_request::{AuthRequestBuilder, ContextIdentifier};
pub use local_encrypted_provider::{
    LocalEncryptedKeyProvider, ENV_ALLOW_SOFTWARE_KEYS, ENV_KEY_PASSPHRASE,
    ENV_KEY_PASSPHRASE_FILE, ENV_KEY_PATH, ENV_KEY_REF, ENV_SIGNING_KEY_PASSPHRASE_FILE,
};
pub use model::{CertificateChain, KeyRef, SignDigestRequest, SignatureBytes};
pub use provider::{SigningError, SigningProvider};
pub use sign::{SignOptions, XadesBesSigner, XadesError, XadesSigner};
pub use software_provider::EphemeralRsaSigningProvider;
pub use verify::{verify_xades_bes, VerificationReport, VerifyError};
