//! KSeF public-key certificate DTOs and rotation-safe selection.

use crate::error::KsefError;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use chrono::{DateTime, Utc};
use rsa::{pkcs1::DecodeRsaPublicKey, RsaPublicKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::future::Future;
use x509_cert::{der::Decode, Certificate};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum KeyPurpose {
    KsefTokenEncryption,
    SymmetricKeyEncryption,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KsefPublicKey {
    pub certificate: String,
    pub certificate_id: String,
    pub public_key_id: String,
    pub usage: Vec<KeyPurpose>,
    pub valid_from: DateTime<Utc>,
    pub valid_to: DateTime<Utc>,
}

impl KsefPublicKey {
    /// Decode the API's Base64 DER X.509 certificate and extract its RSA key.
    ///
    /// KSeF uses this RSA key to wrap the symmetric export key with OAEP
    /// SHA-256. Certificate bytes are intentionally absent from diagnostics.
    pub fn rsa_public_key(&self) -> Result<RsaPublicKey, KeyError> {
        let der = B64
            .decode(self.certificate.trim())
            .map_err(|_| KeyError::InvalidCertificate)?;
        let certificate = Certificate::from_der(&der).map_err(|_| KeyError::InvalidCertificate)?;
        let subject_public_key_info = &certificate.tbs_certificate.subject_public_key_info;
        if subject_public_key_info.algorithm.oid.to_string() != "1.2.840.113549.1.1.1" {
            return Err(KeyError::NonRsaCertificate);
        }
        let pkcs1_der = subject_public_key_info
            .subject_public_key
            .as_bytes()
            .ok_or(KeyError::InvalidCertificate)?;
        RsaPublicKey::from_pkcs1_der(pkcs1_der).map_err(|_| KeyError::InvalidRsaPublicKey)
    }
}

#[derive(Debug, Clone, Default)]
pub struct KsefPublicKeyCatalog {
    keys: Vec<KsefPublicKey>,
}

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum KeyError {
    #[error("no currently valid key for requested usage")]
    NotFound,
    #[error("multiple current keys share the latest validFrom")]
    AmbiguousLatest,
    #[error("public-key certificate is not valid Base64 DER X.509")]
    InvalidCertificate,
    #[error("public-key certificate does not contain an RSA key")]
    NonRsaCertificate,
    #[error("public-key certificate contains an invalid RSA key")]
    InvalidRsaPublicKey,
}

impl KsefPublicKeyCatalog {
    pub fn new(keys: Vec<KsefPublicKey>) -> Self {
        Self { keys }
    }

    /// Select the currently valid certificate with the latest `validFrom`.
    ///
    /// Overlapping validity windows are expected during rotation. A tie at the
    /// latest `validFrom` fails closed rather than selecting arbitrarily.
    pub fn select(
        &self,
        purpose: KeyPurpose,
        now: DateTime<Utc>,
    ) -> Result<&KsefPublicKey, KeyError> {
        let latest_valid_from = self
            .keys
            .iter()
            .filter(|key| {
                key.usage.contains(&purpose) && key.valid_from <= now && now < key.valid_to
            })
            .map(|key| key.valid_from)
            .max()
            .ok_or(KeyError::NotFound)?;
        let mut latest = self.keys.iter().filter(|key| {
            key.usage.contains(&purpose)
                && key.valid_from == latest_valid_from
                && key.valid_from <= now
                && now < key.valid_to
        });
        let selected = latest.next().ok_or(KeyError::NotFound)?;
        if latest.next().is_some() {
            return Err(KeyError::AmbiguousLatest);
        }
        Ok(selected)
    }

    pub fn record_source_hash(bytes: &[u8]) -> String {
        hex::encode(Sha256::digest(bytes))
    }
}

/// Refresh a public-key catalog and retry once when KSeF rejects selector
/// `publicKeyId` with API code 21470.
///
/// The caller owns the refreshed key material and request reconstruction. The
/// bounded helper deliberately performs at most one retry.
pub async fn retry_once_after_public_key_rotation<
    T,
    Operation,
    OperationFuture,
    Refresh,
    RefreshFuture,
>(
    mut operation: Operation,
    refresh: Refresh,
) -> Result<T, KsefError>
where
    Operation: FnMut() -> OperationFuture,
    OperationFuture: Future<Output = Result<T, KsefError>>,
    Refresh: FnOnce() -> RefreshFuture,
    RefreshFuture: Future<Output = Result<(), KsefError>>,
{
    match operation().await {
        Err(error) if is_public_key_rotation_rejection(&error) => {
            refresh().await?;
            operation().await
        }
        result => result,
    }
}

pub fn is_public_key_rotation_rejection(error: &KsefError) -> bool {
    matches!(
        error,
        KsefError::Http {
            status: 400,
            problem,
            ..
        } if problem.code.as_deref() == Some("21470")
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn key(id: &str, from: i64, to: i64) -> KsefPublicKey {
        KsefPublicKey {
            certificate: "MIIB".into(),
            certificate_id: format!("cert-{id}"),
            public_key_id: id.into(),
            usage: vec![KeyPurpose::SymmetricKeyEncryption],
            valid_from: Utc.timestamp_opt(from, 0).unwrap(),
            valid_to: Utc.timestamp_opt(to, 0).unwrap(),
        }
    }

    #[test]
    fn refuses_equal_latest_rotation_keys() {
        let now = Utc.timestamp_opt(2_000_000_000, 0).unwrap();
        let catalog =
            KsefPublicKeyCatalog::new(vec![key("a", 1, 9_999_999_999), key("b", 1, 9_999_999_999)]);
        assert!(matches!(
            catalog.select(KeyPurpose::SymmetricKeyEncryption, now),
            Err(KeyError::AmbiguousLatest)
        ));
    }
}
