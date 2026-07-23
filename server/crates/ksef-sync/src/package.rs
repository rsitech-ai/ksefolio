//! Package processing with quarantine on parse / structural failure.

use crate::archive::{
    unpack_tar_gz, unpack_zip, validate_archive_entry_name, ArchiveEntry, ArchiveError,
};
use crate::hwm::{next_checkpoint, HwmError, PackageHwmStatus};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use thiserror::Error;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PackageFormat {
    Zip,
    TarGz,
}

#[derive(Debug, Clone, Error, PartialEq, Eq)]
pub enum PackageError {
    #[error(transparent)]
    Archive(#[from] ArchiveError),
    #[error("missing metadata")]
    MissingMetadata,
    #[error("duplicate metadata")]
    DuplicateMetadata,
    #[error("metadata references missing xml: {0}")]
    MissingXml(String),
    #[error("metadata parse failure")]
    MetadataParse,
    #[error(transparent)]
    Hwm(#[from] HwmError),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum QuarantineReason {
    Archive(ArchiveError),
    Package(PackageError),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QuarantinedPackage {
    pub digest_sha256: String,
    pub reason: QuarantineReason,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PackageMetadata {
    #[serde(default)]
    pub invoices: Vec<PackageInvoiceRef>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PackageInvoiceRef {
    pub ksef_number: String,
    pub xml_path: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcessedPackage {
    pub digest_sha256: String,
    pub entries: Vec<ArchiveEntry>,
    pub metadata: PackageMetadata,
    pub next_hwm: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProcessOutcome {
    Processed(ProcessedPackage),
    Quarantined(QuarantinedPackage),
}

pub fn process_package(
    bytes: &[u8],
    format: PackageFormat,
    hwm: &PackageHwmStatus,
) -> ProcessOutcome {
    let digest = hex::encode(Sha256::digest(bytes));
    match process_inner(bytes, format, hwm, digest.clone()) {
        Ok(p) => ProcessOutcome::Processed(p),
        Err(reason) => ProcessOutcome::Quarantined(QuarantinedPackage {
            digest_sha256: digest,
            reason,
        }),
    }
}

fn process_inner(
    bytes: &[u8],
    format: PackageFormat,
    hwm: &PackageHwmStatus,
    digest: String,
) -> Result<ProcessedPackage, QuarantineReason> {
    let unpacked = match format {
        PackageFormat::Zip => unpack_zip(bytes),
        PackageFormat::TarGz => unpack_tar_gz(bytes),
    }
    .map_err(QuarantineReason::Archive)?;
    let metadata = extract_metadata(&unpacked.entries).map_err(QuarantineReason::Package)?;
    validate_metadata_refs(&metadata, &unpacked.entries).map_err(QuarantineReason::Package)?;
    let next_hwm = next_checkpoint(hwm).map_err(|e| QuarantineReason::Package(e.into()))?;
    Ok(ProcessedPackage {
        digest_sha256: digest,
        entries: unpacked.entries,
        metadata,
        next_hwm,
    })
}

fn extract_metadata(entries: &[ArchiveEntry]) -> Result<PackageMetadata, PackageError> {
    let metas: Vec<_> = entries
        .iter()
        .filter(|e| e.name == "_metadata.json" || e.name.ends_with("/_metadata.json"))
        .collect();
    if metas.is_empty() {
        return Err(PackageError::MissingMetadata);
    }
    if metas.len() > 1 {
        return Err(PackageError::DuplicateMetadata);
    }
    serde_json::from_slice(&metas[0].bytes).map_err(|_| PackageError::MetadataParse)
}

fn validate_metadata_refs(
    metadata: &PackageMetadata,
    entries: &[ArchiveEntry],
) -> Result<(), PackageError> {
    let names: HashSet<&str> = entries.iter().map(|e| e.name.as_str()).collect();
    for inv in &metadata.invoices {
        let path = validate_archive_entry_name(&inv.xml_path)?;
        if !names.contains(path.as_str()) {
            return Err(PackageError::MissingXml(path));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn quarantine_on_bad_zip_bytes() {
        let hwm = PackageHwmStatus {
            is_truncated: false,
            last_permanent_storage_date: None,
            permanent_storage_hwm_date: Some("2026-07-21T10:15:00Z".parse().unwrap()),
        };
        match process_package(b"not-a-zip", PackageFormat::Zip, &hwm) {
            ProcessOutcome::Quarantined(q) => {
                assert!(matches!(q.reason, QuarantineReason::Archive(_)))
            }
            ProcessOutcome::Processed(_) => panic!("expected quarantine"),
        }
    }
}
