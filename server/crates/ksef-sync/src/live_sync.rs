//! Live KSeF invoice export boundary.
//!
//! KSeF encrypts each package part independently with AES-256-CBC and PKCS#7,
//! using the same key and IV supplied when the export starts. Parts are
//! integrity-checked, decrypted, and concatenated in ordinal order before the
//! plaintext ZIP is handed to archive validation.

use crate::archive::{MAX_ARCHIVE_BYTES, MAX_ENTRY_COUNT};
use crate::hwm::PackageHwmStatus;
use crate::package::{process_package, PackageFormat, ProcessOutcome, ProcessedPackage};
use aes::cipher::{block_padding::Pkcs7, BlockDecryptMut, KeyIvInit};
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use chrono::{DateTime, Utc};
use ksefolio_ksef_client::{
    is_public_key_rotation_rejection, poll_export_until_ready, verify_part_hash,
    wrap_aes_key_oaep_sha256, AuthChallenge, AuthStateMachine, BearerTransport, CompressionType,
    ExportDownloader, ExportEncryptionMaterial, ExportPart, HashVerifyingDownloader, HttpTransport,
    InvoicePackage, InvoiceQuerySubjectType, KeyPurpose, KsefClient, KsefEnvironment, KsefError,
    KsefPublicKeyCatalog, StartExportBody, TransportKsefClient,
};
use rand::{CryptoRng, RngCore};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use thiserror::Error;
use zeroize::Zeroizing;

type Aes256CbcDec = cbc::Decryptor<aes::Aes256>;
const AES_BLOCK_BYTES: u64 = 16;
pub const MAX_EXPORT_INVOICE_COUNT: u64 = 10_000;

#[derive(Debug, Error)]
pub enum LiveSyncError {
    #[error(transparent)]
    Ksef(Box<KsefError>),
    #[error("export package quarantined")]
    Quarantined { digest_sha256: String },
    #[error("empty export parts")]
    EmptyParts,
}

impl From<KsefError> for LiveSyncError {
    fn from(error: KsefError) -> Self {
        Self::Ksef(Box::new(error))
    }
}

#[derive(Debug, Clone)]
pub struct LiveExportCycleResult {
    pub export_reference: String,
    pub next_hwm: DateTime<Utc>,
    pub package: ProcessedPackage,
    pub package_format: PackageFormat,
}

/// Run one live export using operating-system cryptographic randomness.
pub async fn execute_export_cycle<T, S, Fut>(
    transport: T,
    env: KsefEnvironment,
    hwm_from: DateTime<Utc>,
    sign: S,
) -> Result<LiveExportCycleResult, LiveSyncError>
where
    T: HttpTransport + 'static,
    S: FnOnce(AuthChallenge) -> Fut,
    Fut: std::future::Future<Output = Result<Vec<u8>, KsefError>>,
{
    let mut rng = rand::rngs::OsRng;
    execute_export_cycle_with_rng(transport, env, hwm_from, sign, &mut rng, Utc::now()).await
}

/// Deterministic injection seam for offline protocol fixtures.
///
/// Production callers should use [`execute_export_cycle`], which supplies
/// `OsRng` and the current UTC time.
pub async fn execute_export_cycle_with_rng<T, S, Fut, R>(
    transport: T,
    env: KsefEnvironment,
    hwm_from: DateTime<Utc>,
    sign: S,
    rng: &mut R,
    now: DateTime<Utc>,
) -> Result<LiveExportCycleResult, LiveSyncError>
where
    T: HttpTransport + 'static,
    S: FnOnce(AuthChallenge) -> Fut,
    Fut: std::future::Future<Output = Result<Vec<u8>, KsefError>>,
    R: RngCore + CryptoRng,
{
    let bearer = Arc::new(BearerTransport::new(transport));
    let mut auth = AuthStateMachine::new(Arc::clone(&bearer), env.base_url());
    let auth_result = auth.authenticate_with_signer(sign).await?;
    bearer.set_access_token(auth_result.access_token);

    // ZeroizeOnDrop covers every success and early-error path after generation.
    let material = ExportEncryptionMaterial::generate(rng);
    let client = TransportKsefClient::for_environment(Arc::clone(&bearer), env);
    let mut body = build_export_request(
        &client,
        hwm_from,
        &material,
        rng,
        now,
        InvoiceQuerySubjectType::Subject2,
    )
    .await?;
    let started = match client.start_invoice_export(&body).await {
        Err(error) if is_public_key_rotation_rejection(&error) => {
            body = build_export_request(
                &client,
                hwm_from,
                &material,
                rng,
                now,
                InvoiceQuerySubjectType::Subject2,
            )
            .await?;
            client.start_invoice_export(&body).await?
        }
        result => result?,
    };

    let status =
        poll_export_until_ready(&*bearer, env.base_url(), &started.reference_number, 16).await?;
    let package = status.package.ok_or_else(|| {
        KsefError::Internal("export completed without InvoicePackage".to_string())
    })?;
    let ordered_parts = validate_export_package_metadata(&package)?;
    let package_size = usize::try_from(package.size).map_err(|_| {
        KsefError::Internal("export package size is not addressable locally".to_string())
    })?;
    let downloader = HashVerifyingDownloader::new(Arc::clone(&bearer));
    let mut archive = Zeroizing::new(Vec::new());
    archive.try_reserve_exact(package_size).map_err(|_| {
        KsefError::Internal("failed to reserve bounded export package buffer".to_string())
    })?;
    for part in &ordered_parts {
        let downloaded = downloader.download_part(part).await?;
        let plaintext = decrypt_and_verify_export_part(part, &downloaded.bytes, &material)?;
        let assembled_size = archive
            .len()
            .checked_add(plaintext.len())
            .ok_or_else(|| KsefError::Internal("export package size overflow".to_string()))?;
        if assembled_size > package_size {
            return Err(KsefError::Internal(
                "reassembled export package exceeds declared size".to_string(),
            )
            .into());
        }
        archive.extend_from_slice(&plaintext);
    }
    if archive.len() as u64 != package.size {
        return Err(KsefError::Internal(format!(
            "plaintext package size mismatch (declared {}, reassembled {})",
            package.size,
            archive.len()
        ))
        .into());
    }
    let hwm_status = PackageHwmStatus {
        is_truncated: package.is_truncated,
        last_permanent_storage_date: parse_optional_timestamp(
            package.last_permanent_storage_date.as_deref(),
            "lastPermanentStorageDate",
        )?,
        permanent_storage_hwm_date: parse_optional_timestamp(
            package.permanent_storage_hwm_date.as_deref(),
            "permanentStorageHwmDate",
        )?,
    };
    let package_format = PackageFormat::Zip;
    match process_package(&archive, package_format, &hwm_status) {
        ProcessOutcome::Processed(processed) => Ok(LiveExportCycleResult {
            export_reference: started.reference_number,
            next_hwm: processed.next_hwm,
            package: processed,
            package_format,
        }),
        ProcessOutcome::Quarantined(quarantined) => Err(LiveSyncError::Quarantined {
            digest_sha256: quarantined.digest_sha256,
        }),
    }
}

async fn build_export_request<C, R>(
    client: &C,
    hwm_from: DateTime<Utc>,
    material: &ExportEncryptionMaterial,
    rng: &mut R,
    now: DateTime<Utc>,
    subject_type: InvoiceQuerySubjectType,
) -> Result<StartExportBody, KsefError>
where
    C: KsefClient,
    R: RngCore + CryptoRng,
{
    let keys = client.get_public_key_certificates().await?;
    let catalog = KsefPublicKeyCatalog::new(keys);
    let selected = catalog
        .select(KeyPurpose::SymmetricKeyEncryption, now)
        .map_err(|error| KsefError::Internal(format!("public-key selection failed: {error}")))?;
    let public_key = selected
        .rsa_public_key()
        .map_err(|error| KsefError::Internal(format!("public-key certificate failed: {error}")))?;
    let wrapped = wrap_aes_key_oaep_sha256(&public_key, &material.aes_key, rng)
        .map_err(|_| KsefError::Internal("RSA-OAEP-SHA256 key wrapping failed".to_string()))?;
    let mut body = StartExportBody::permanent_storage_hwm_for_subject(
        &hwm_from.to_rfc3339(),
        subject_type,
        &selected.public_key_id,
        &B64.encode(wrapped),
        &B64.encode(material.iv),
    );
    // Explicitly pin the archive format so the decryptor never guesses from
    // ciphertext or plaintext magic bytes.
    body.compression_type = Some(CompressionType::Zip);
    Ok(body)
}

/// Validate that package parts form the exact sequence `1..=N`.
pub fn validate_and_order_export_parts(
    parts: &[ExportPart],
) -> Result<Vec<ExportPart>, LiveSyncError> {
    if parts.len() > MAX_ENTRY_COUNT {
        return Err(KsefError::Internal(format!(
            "export part count exceeds local limit of {MAX_ENTRY_COUNT}"
        ))
        .into());
    }
    let mut ordered = parts.to_vec();
    ordered.sort_by_key(|part| part.ordinal_number);
    for (index, part) in ordered.iter().enumerate() {
        let expected = u32::try_from(index + 1).map_err(|_| {
            LiveSyncError::from(KsefError::Internal(
                "export part count exceeds u32".to_string(),
            ))
        })?;
        if part.ordinal_number != expected {
            return Err(KsefError::Internal(format!(
                "invalid export part ordering: expected ordinal {expected}, received {}",
                part.ordinal_number
            ))
            .into());
        }
    }
    Ok(ordered)
}

fn validate_export_package_metadata(
    package: &InvoicePackage,
) -> Result<Vec<ExportPart>, LiveSyncError> {
    if package.invoice_count > MAX_EXPORT_INVOICE_COUNT {
        return Err(KsefError::Internal(format!(
            "invoice count exceeds KSeF limit of {MAX_EXPORT_INVOICE_COUNT}"
        ))
        .into());
    }
    if package.parts.is_empty() {
        return Err(LiveSyncError::EmptyParts);
    }
    if package.parts.len() > MAX_ENTRY_COUNT {
        return Err(KsefError::Internal(format!(
            "export part count exceeds local limit of {MAX_ENTRY_COUNT}"
        ))
        .into());
    }
    if package.size > MAX_ARCHIVE_BYTES {
        return Err(KsefError::Internal(format!(
            "package size exceeds local limit of {MAX_ARCHIVE_BYTES} bytes"
        ))
        .into());
    }

    let mut plaintext_total = 0_u64;
    let mut ciphertext_total = 0_u64;
    for part in &package.parts {
        plaintext_total = plaintext_total.checked_add(part.part_size).ok_or_else(|| {
            KsefError::Internal("export part plaintext size overflow".to_string())
        })?;
        if plaintext_total > MAX_ARCHIVE_BYTES {
            return Err(KsefError::Internal(format!(
                "aggregate part plaintext size exceeds local limit of {MAX_ARCHIVE_BYTES} bytes"
            ))
            .into());
        }

        let expected_ciphertext_size = part
            .part_size
            .checked_div(AES_BLOCK_BYTES)
            .and_then(|blocks| blocks.checked_add(1))
            .and_then(|blocks| blocks.checked_mul(AES_BLOCK_BYTES))
            .ok_or_else(|| {
                KsefError::Internal("export part encrypted size overflow".to_string())
            })?;
        if part.encrypted_part_size != expected_ciphertext_size {
            return Err(KsefError::Internal(format!(
                "export part {} encrypted size is inconsistent with AES-CBC padding",
                part.ordinal_number
            ))
            .into());
        }
        ciphertext_total = ciphertext_total
            .checked_add(part.encrypted_part_size)
            .ok_or_else(|| {
                KsefError::Internal("aggregate export ciphertext size overflow".to_string())
            })?;
    }
    if plaintext_total != package.size {
        return Err(KsefError::Internal(format!(
            "part plaintext sizes do not match package size (declared {}, aggregate {})",
            package.size, plaintext_total
        ))
        .into());
    }
    let padding_budget = AES_BLOCK_BYTES
        .checked_mul(package.parts.len() as u64)
        .and_then(|padding| package.size.checked_add(padding))
        .ok_or_else(|| KsefError::Internal("export ciphertext budget overflow".to_string()))?;
    if ciphertext_total > padding_budget {
        return Err(KsefError::Internal(
            "aggregate export ciphertext exceeds local limit".to_string(),
        )
        .into());
    }

    validate_and_order_export_parts(&package.parts)
}

/// Verify ciphertext metadata, decrypt one independently padded KSeF part, and
/// verify its declared plaintext hash and size.
pub fn decrypt_and_verify_export_part(
    part: &ExportPart,
    ciphertext: &[u8],
    material: &ExportEncryptionMaterial,
) -> Result<Zeroizing<Vec<u8>>, LiveSyncError> {
    verify_part_hash(part, ciphertext)?;
    let plaintext = Aes256CbcDec::new(&material.aes_key.into(), &material.iv.into())
        .decrypt_padded_vec_mut::<Pkcs7>(ciphertext)
        .map_err(|_| {
            KsefError::Internal(format!(
                "export part {} has invalid AES-256-CBC/PKCS#7 ciphertext",
                part.ordinal_number
            ))
        })?;
    if plaintext.len() as u64 != part.part_size {
        return Err(KsefError::Internal(format!(
            "export part {} plaintext size mismatch (declared {}, decrypted {})",
            part.ordinal_number,
            part.part_size,
            plaintext.len()
        ))
        .into());
    }
    let actual_hash = B64.encode(Sha256::digest(&plaintext));
    if actual_hash != part.part_hash.trim() {
        return Err(KsefError::Internal(format!(
            "export part {} plaintext hash mismatch",
            part.ordinal_number
        ))
        .into());
    }
    Ok(Zeroizing::new(plaintext))
}

fn parse_optional_timestamp(
    raw: Option<&str>,
    field: &str,
) -> Result<Option<DateTime<Utc>>, LiveSyncError> {
    raw.map(|value| {
        value.parse().map_err(|_| {
            LiveSyncError::from(KsefError::Internal(format!("invalid {field} timestamp")))
        })
    })
    .transpose()
}
