//! Path-safe ZIP / tar.gz unpacking.

use flate2::read::GzDecoder;
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::io::{Cursor, Read};
use std::path::{Component, Path};
use tar::Archive as TarArchive;
use thiserror::Error;
use zip::ZipArchive;

/// The KSeF 2.6.1 export schema caps a package at 10,000 invoices. One
/// additional entry is reserved for package metadata.
pub const MAX_ENTRY_COUNT: usize = 10_001;
/// KSeF does not publish an export-package byte ceiling. Keep the compressed
/// input small enough for this in-process implementation to hash and retain.
pub const MAX_ARCHIVE_BYTES: u64 = 64 * 1024 * 1024;
/// A 4 MiB envelope covers KSeF's published 3 MB attached-invoice limit while
/// leaving room for encoding differences.
pub const MAX_SINGLE_ENTRY_BYTES: u64 = 4 * 1024 * 1024;
/// Extraction retains all entries, so bound their aggregate payload to 128 MiB.
pub const MAX_UNCOMPRESSED_PACKAGE_BYTES: u64 = 128 * 1024 * 1024;
pub const MAX_COMPRESSION_RATIO: u64 = 100;

#[derive(Debug, Clone, Copy)]
struct ArchiveLimits {
    max_archive_bytes: u64,
    max_entries: usize,
    max_entry_bytes: u64,
    max_total_bytes: u64,
    max_ratio: u64,
}

const DEFAULT_LIMITS: ArchiveLimits = ArchiveLimits {
    max_archive_bytes: MAX_ARCHIVE_BYTES,
    max_entries: MAX_ENTRY_COUNT,
    max_entry_bytes: MAX_SINGLE_ENTRY_BYTES,
    max_total_bytes: MAX_UNCOMPRESSED_PACKAGE_BYTES,
    max_ratio: MAX_COMPRESSION_RATIO,
};

#[derive(Debug, Clone, Error, PartialEq, Eq)]
pub enum ArchiveError {
    #[error("absolute path rejected: {0}")]
    AbsolutePath(String),
    #[error("path traversal rejected: {0}")]
    PathTraversal(String),
    #[error("NUL in path")]
    NulInPath,
    #[error("duplicate entry: {0}")]
    DuplicateEntry(String),
    #[error("unsupported entry type: {0}")]
    UnsupportedEntry(String),
    #[error("entry too large")]
    EntryTooLarge,
    #[error("package too large")]
    PackageTooLarge,
    #[error("too many entries")]
    TooManyEntries,
    #[error("suspicious compression ratio")]
    CompressionBomb,
    #[error("archive error: {0}")]
    Format(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArchiveEntry {
    pub name: String,
    pub bytes: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnpackedArchive {
    pub entries: Vec<ArchiveEntry>,
    pub sha256_hex: String,
}

pub fn validate_archive_entry_name(name: &str) -> Result<String, ArchiveError> {
    if name.contains('\0') {
        return Err(ArchiveError::NulInPath);
    }
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(ArchiveError::Format("empty entry name".into()));
    }
    if trimmed.starts_with('/') || trimmed.starts_with('\\') || trimmed.chars().nth(1) == Some(':')
    {
        return Err(ArchiveError::AbsolutePath(trimmed.into()));
    }
    let path = Path::new(trimmed);
    for component in path.components() {
        match component {
            Component::ParentDir => return Err(ArchiveError::PathTraversal(trimmed.into())),
            Component::RootDir | Component::Prefix(_) => {
                return Err(ArchiveError::AbsolutePath(trimmed.into()))
            }
            Component::CurDir => {}
            Component::Normal(_) => {}
        }
    }
    let parts: Vec<_> = path
        .components()
        .filter_map(|c| match c {
            Component::Normal(p) => Some(p.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect();
    if parts.is_empty() {
        return Err(ArchiveError::Format("empty normalized path".into()));
    }
    Ok(parts.join("/"))
}

fn reject_duplicate_zip_central_names(
    bytes: &[u8],
    limits: ArchiveLimits,
) -> Result<(), ArchiveError> {
    const EOCD: [u8; 4] = [0x50, 0x4b, 0x05, 0x06];
    let pos = bytes
        .windows(4)
        .rposition(|w| w == EOCD)
        .ok_or_else(|| ArchiveError::Format("missing EOCD".into()))?;
    if pos + 22 > bytes.len() {
        return Err(ArchiveError::Format("truncated EOCD".into()));
    }
    let declared_count = u16::from_le_bytes(bytes[pos + 10..pos + 12].try_into().unwrap()) as usize;
    if declared_count > limits.max_entries {
        return Err(ArchiveError::TooManyEntries);
    }
    let central_size = u32::from_le_bytes(bytes[pos + 12..pos + 16].try_into().unwrap()) as usize;
    let central_offset = u32::from_le_bytes(bytes[pos + 16..pos + 20].try_into().unwrap()) as usize;
    let central_end = central_offset.saturating_add(central_size);
    if central_end > bytes.len() {
        return Err(ArchiveError::Format("truncated central directory".into()));
    }
    let mut seen = HashSet::new();
    let mut cursor = central_offset;
    let mut count = 0usize;
    while cursor + 46 <= central_end {
        if bytes.get(cursor..cursor + 4) != Some(b"PK\x01\x02") {
            break;
        }
        count = count.checked_add(1).ok_or(ArchiveError::TooManyEntries)?;
        if count > limits.max_entries {
            return Err(ArchiveError::TooManyEntries);
        }
        let name_len =
            u16::from_le_bytes(bytes[cursor + 28..cursor + 30].try_into().unwrap()) as usize;
        let extra_len =
            u16::from_le_bytes(bytes[cursor + 30..cursor + 32].try_into().unwrap()) as usize;
        let comment_len =
            u16::from_le_bytes(bytes[cursor + 32..cursor + 34].try_into().unwrap()) as usize;
        let name_start = cursor + 46;
        let name_end = name_start.saturating_add(name_len);
        if name_end > central_end {
            return Err(ArchiveError::Format("truncated central entry name".into()));
        }
        let raw = std::str::from_utf8(&bytes[name_start..name_end])
            .map_err(|e| ArchiveError::Format(e.to_string()))?;
        let normalized = validate_archive_entry_name(raw)?;
        if !seen.insert(normalized.clone()) {
            return Err(ArchiveError::DuplicateEntry(normalized));
        }
        cursor = name_end
            .saturating_add(extra_len)
            .saturating_add(comment_len);
    }
    Ok(())
}

pub fn unpack_zip(bytes: &[u8]) -> Result<UnpackedArchive, ArchiveError> {
    unpack_zip_with_limits(bytes, DEFAULT_LIMITS)
}

fn unpack_zip_with_limits(
    bytes: &[u8],
    limits: ArchiveLimits,
) -> Result<UnpackedArchive, ArchiveError> {
    reject_oversized_archive(bytes, limits)?;
    let digest = hex::encode(Sha256::digest(bytes));
    reject_duplicate_zip_central_names(bytes, limits)?;
    let mut archive =
        ZipArchive::new(Cursor::new(bytes)).map_err(|e| ArchiveError::Format(e.to_string()))?;
    if archive.len() > limits.max_entries {
        return Err(ArchiveError::TooManyEntries);
    }
    let mut seen = HashSet::with_capacity(archive.len());
    let mut entries = Vec::with_capacity(archive.len());
    let mut total = 0u64;
    for i in 0..archive.len() {
        let mut file = archive
            .by_index(i)
            .map_err(|e| ArchiveError::Format(e.to_string()))?;
        if file.is_dir() {
            continue;
        }
        let name = validate_archive_entry_name(file.name())?;
        if !seen.insert(name.clone()) {
            return Err(ArchiveError::DuplicateEntry(name));
        }
        let declared = file.size();
        let compressed = file.compressed_size();
        reject_compression_ratio(declared, compressed, limits)?;
        let buf = read_entry_bounded(&mut file, declared, total, limits)?;
        reject_compression_ratio(buf.len() as u64, compressed, limits)?;
        total = checked_total(total, buf.len() as u64, limits)?;
        entries.push(ArchiveEntry { name, bytes: buf });
    }
    Ok(UnpackedArchive {
        entries,
        sha256_hex: digest,
    })
}

pub fn unpack_tar_gz(bytes: &[u8]) -> Result<UnpackedArchive, ArchiveError> {
    unpack_tar_gz_with_limits(bytes, DEFAULT_LIMITS)
}

fn unpack_tar_gz_with_limits(
    bytes: &[u8],
    limits: ArchiveLimits,
) -> Result<UnpackedArchive, ArchiveError> {
    reject_oversized_archive(bytes, limits)?;
    let digest = hex::encode(Sha256::digest(bytes));
    let mut archive = TarArchive::new(GzDecoder::new(Cursor::new(bytes)));
    let mut seen = HashSet::new();
    let mut entries = Vec::new();
    let mut total = 0u64;
    let mut count = 0usize;
    for entry in archive
        .entries()
        .map_err(|e| ArchiveError::Format(e.to_string()))?
    {
        let mut entry = entry.map_err(|e| ArchiveError::Format(e.to_string()))?;
        count = count.checked_add(1).ok_or(ArchiveError::TooManyEntries)?;
        if count > limits.max_entries {
            return Err(ArchiveError::TooManyEntries);
        }
        let header = entry.header().clone();
        let et = header.entry_type();
        if et.is_dir() {
            continue;
        }
        if et.is_symlink()
            || et.is_hard_link()
            || et.is_fifo()
            || et.is_block_special()
            || et.is_character_special()
        {
            let name = entry
                .path()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|_| "<unknown>".into());
            return Err(ArchiveError::UnsupportedEntry(name));
        }
        if !et.is_file() {
            continue;
        }
        let raw = entry
            .path()
            .map_err(|e| ArchiveError::Format(e.to_string()))?
            .to_string_lossy()
            .into_owned();
        let name = validate_archive_entry_name(&raw)?;
        if !seen.insert(name.clone()) {
            return Err(ArchiveError::DuplicateEntry(name));
        }
        let declared = header
            .size()
            .map_err(|e| ArchiveError::Format(e.to_string()))?;
        let declared_total = checked_total(total, declared, limits)?;
        reject_compression_ratio(declared_total, bytes.len() as u64, limits)?;
        let buf = read_entry_bounded(&mut entry, declared, total, limits)?;
        total = checked_total(total, buf.len() as u64, limits)?;
        reject_compression_ratio(total, bytes.len() as u64, limits)?;
        entries.push(ArchiveEntry { name, bytes: buf });
    }
    Ok(UnpackedArchive {
        entries,
        sha256_hex: digest,
    })
}

fn reject_oversized_archive(bytes: &[u8], limits: ArchiveLimits) -> Result<(), ArchiveError> {
    if bytes.len() as u64 > limits.max_archive_bytes {
        return Err(ArchiveError::PackageTooLarge);
    }
    Ok(())
}

fn checked_total(
    current: u64,
    additional: u64,
    limits: ArchiveLimits,
) -> Result<u64, ArchiveError> {
    let total = current
        .checked_add(additional)
        .ok_or(ArchiveError::PackageTooLarge)?;
    if total > limits.max_total_bytes {
        return Err(ArchiveError::PackageTooLarge);
    }
    Ok(total)
}

fn reject_compression_ratio(
    uncompressed: u64,
    compressed: u64,
    limits: ArchiveLimits,
) -> Result<(), ArchiveError> {
    let permitted = compressed.saturating_mul(limits.max_ratio);
    if uncompressed > permitted {
        return Err(ArchiveError::CompressionBomb);
    }
    Ok(())
}

fn read_entry_bounded<R: Read>(
    reader: R,
    declared: u64,
    current_total: u64,
    limits: ArchiveLimits,
) -> Result<Vec<u8>, ArchiveError> {
    if declared > limits.max_entry_bytes {
        return Err(ArchiveError::EntryTooLarge);
    }
    checked_total(current_total, declared, limits)?;

    let remaining_total = limits
        .max_total_bytes
        .checked_sub(current_total)
        .ok_or(ArchiveError::PackageTooLarge)?;
    let read_limit = limits.max_entry_bytes.min(remaining_total);
    let probe_limit = read_limit
        .checked_add(1)
        .ok_or(ArchiveError::EntryTooLarge)?;
    let initial_capacity = usize::try_from(declared.min(read_limit).min(16 * 1024))
        .map_err(|_| ArchiveError::EntryTooLarge)?;
    let mut output = Vec::with_capacity(initial_capacity);
    reader
        .take(probe_limit)
        .read_to_end(&mut output)
        .map_err(|error| ArchiveError::Format(error.to_string()))?;
    let actual = output.len() as u64;
    if actual > read_limit {
        if remaining_total < limits.max_entry_bytes {
            return Err(ArchiveError::PackageTooLarge);
        }
        return Err(ArchiveError::EntryTooLarge);
    }
    if actual != declared {
        return Err(ArchiveError::Format(format!(
            "entry size mismatch (declared {declared}, read {actual})"
        )));
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::write::GzEncoder;
    use flate2::Compression;
    use std::io::Write;
    use tar::Builder as TarBuilder;
    use zip::write::SimpleFileOptions;
    use zip::ZipWriter;

    fn limits(
        max_entries: usize,
        max_entry_bytes: u64,
        max_total_bytes: u64,
        max_ratio: u64,
    ) -> ArchiveLimits {
        ArchiveLimits {
            max_archive_bytes: 1024 * 1024,
            max_entries,
            max_entry_bytes,
            max_total_bytes,
            max_ratio,
        }
    }

    fn build_zip(entries: &[(&str, &[u8])], compression: zip::CompressionMethod) -> Vec<u8> {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        let options = SimpleFileOptions::default().compression_method(compression);
        for (name, bytes) in entries {
            writer.start_file(*name, options).unwrap();
            writer.write_all(bytes).unwrap();
        }
        writer.finish().unwrap().into_inner()
    }

    fn build_tar_gz(entries: &[(&str, &[u8])]) -> Vec<u8> {
        let mut tar = Vec::new();
        {
            let mut builder = TarBuilder::new(&mut tar);
            for (name, bytes) in entries {
                let mut header = tar::Header::new_gnu();
                header.set_size(bytes.len() as u64);
                header.set_mode(0o644);
                header.set_cksum();
                builder.append_data(&mut header, *name, *bytes).unwrap();
            }
            builder.finish().unwrap();
        }
        let mut encoder = GzEncoder::new(Vec::new(), Compression::best());
        encoder.write_all(&tar).unwrap();
        encoder.finish().unwrap()
    }

    #[test]
    fn rejects_path_traversal_names() {
        assert!(matches!(
            validate_archive_entry_name("../etc/passwd"),
            Err(ArchiveError::PathTraversal(_))
        ));
        assert!(matches!(
            validate_archive_entry_name("/etc/passwd"),
            Err(ArchiveError::AbsolutePath(_))
        ));
        assert!(validate_archive_entry_name("ok/invoice.xml").is_ok());
    }

    #[test]
    fn resource_limits_reject_actual_bytes_past_entry_cap_even_when_declared_size_lies() {
        let error = read_entry_bounded(Cursor::new(vec![0; 17]), 1, 0, limits(10, 16, 64, 100))
            .unwrap_err();
        assert_eq!(error, ArchiveError::EntryTooLarge);
    }

    #[test]
    fn resource_limits_reject_zip_entry_count() {
        let zip = build_zip(
            &[("one.xml", b"1"), ("two.xml", b"2"), ("three.xml", b"3")],
            zip::CompressionMethod::Stored,
        );
        assert_eq!(
            unpack_zip_with_limits(&zip, limits(2, 16, 64, 100)).unwrap_err(),
            ArchiveError::TooManyEntries
        );
    }

    #[test]
    fn resource_limits_reject_tar_aggregate_actual_bytes() {
        let tar = build_tar_gz(&[("one.xml", b"12345678"), ("two.xml", b"abcdefgh")]);
        assert_eq!(
            unpack_tar_gz_with_limits(&tar, limits(10, 16, 15, 100)).unwrap_err(),
            ArchiveError::PackageTooLarge
        );
    }

    #[test]
    fn resource_limits_reject_zip_compression_bomb() {
        let payload = vec![0; 32 * 1024];
        let zip = build_zip(&[("bomb.xml", &payload)], zip::CompressionMethod::Deflated);
        assert_eq!(
            unpack_zip_with_limits(&zip, limits(10, 64 * 1024, 64 * 1024, 10)).unwrap_err(),
            ArchiveError::CompressionBomb
        );
    }

    #[test]
    fn resource_limits_reject_tar_gz_compression_bomb() {
        let payload = vec![0; 32 * 1024];
        let tar = build_tar_gz(&[("bomb.xml", &payload)]);
        assert_eq!(
            unpack_tar_gz_with_limits(&tar, limits(10, 64 * 1024, 64 * 1024, 10)).unwrap_err(),
            ArchiveError::CompressionBomb
        );
    }
}
