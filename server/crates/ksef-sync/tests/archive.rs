use flate2::write::GzEncoder;
use flate2::Compression;
use ksefolio_ksef_sync::{
    process_package, unpack_tar_gz, unpack_zip, validate_archive_entry_name, ArchiveError,
    PackageFormat, PackageHwmStatus, ProcessOutcome,
};
use std::io::{Cursor, Write};
use tar::Builder as TarBuilder;
use zip::write::SimpleFileOptions;
use zip::ZipWriter;

fn hwm_ok() -> PackageHwmStatus {
    PackageHwmStatus {
        is_truncated: false,
        last_permanent_storage_date: None,
        permanent_storage_hwm_date: Some("2026-07-21T10:15:00Z".parse().unwrap()),
    }
}
fn crc32_ieee(data: &[u8]) -> u32 {
    let mut crc = !0u32;
    for byte in data {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = if crc & 1 != 0 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}

fn build_zip(entries: &[(&str, &[u8])]) -> Vec<u8> {
    let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
    let options = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
    for (name, bytes) in entries {
        writer.start_file(*name, options).unwrap();
        writer.write_all(bytes).unwrap();
    }
    writer.finish().unwrap().into_inner()
}

fn build_zip_with_duplicate_name(name: &str, first: &[u8], second: &[u8]) -> Vec<u8> {
    let mut local = Vec::new();
    let mut central = Vec::new();
    for bytes in [first, second] {
        let name_bytes = name.as_bytes();
        let offset = u32::try_from(local.len()).expect("zip too large");
        let crc = crc32_ieee(bytes);
        local.extend_from_slice(b"PK\x03\x04");
        local.extend_from_slice(&20u16.to_le_bytes());
        local.extend_from_slice(&[0u8; 2]);
        local.extend_from_slice(&[0u8; 2]);
        local.extend_from_slice(&[0u8; 4]);
        local.extend_from_slice(&crc.to_le_bytes());
        local.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        local.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        local.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        local.extend_from_slice(&[0u8; 2]);
        local.extend_from_slice(name_bytes);
        local.extend_from_slice(bytes);

        central.extend_from_slice(b"PK\x01\x02");
        central.extend_from_slice(&20u16.to_le_bytes());
        central.extend_from_slice(&20u16.to_le_bytes());
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 4]);
        central.extend_from_slice(&crc.to_le_bytes());
        central.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        central.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        central.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 2]);
        central.extend_from_slice(&[0u8; 4]);
        central.extend_from_slice(&offset.to_le_bytes());
        central.extend_from_slice(name_bytes);
    }
    let central_offset = u32::try_from(local.len()).expect("zip too large");
    local.extend_from_slice(&central);
    local.extend_from_slice(b"PK\x05\x06");
    local.extend_from_slice(&[0u8; 4]);
    local.extend_from_slice(&2u16.to_le_bytes());
    local.extend_from_slice(&2u16.to_le_bytes());
    local.extend_from_slice(&(central.len() as u32).to_le_bytes());
    local.extend_from_slice(&central_offset.to_le_bytes());
    local.extend_from_slice(&[0u8; 2]);
    local
}

fn build_tar_gz(entries: &[(&str, &[u8])]) -> Vec<u8> {
    let mut tar_buf = Vec::new();
    {
        let mut builder = TarBuilder::new(&mut tar_buf);
        for (name, bytes) in entries {
            let mut header = tar::Header::new_gnu();
            header.set_size(bytes.len() as u64);
            header.set_mode(0o644);
            if name.contains("..") {
                let path = name.as_bytes();
                let gnu = header.as_gnu_mut().expect("gnu header");
                gnu.name[..path.len()].copy_from_slice(path);
                gnu.name[path.len()] = 0;
                header.set_cksum();
                builder.append(&header, &bytes[..]).unwrap();
            } else {
                builder.append_data(&mut header, *name, *bytes).unwrap();
            }
        }
        builder.finish().unwrap();
    }
    let mut encoder = GzEncoder::new(Vec::new(), Compression::fast());
    encoder.write_all(&tar_buf).unwrap();
    encoder.finish().unwrap()
}

#[test]
fn package_rejects_path_traversal_zip() {
    let bytes = build_zip(&[
        ("../etc/passwd", b"x"),
        ("_metadata.json", b"{\"invoices\":[]}"),
    ]);
    assert!(matches!(
        unpack_zip(&bytes).unwrap_err(),
        ArchiveError::PathTraversal(_) | ArchiveError::AbsolutePath(_)
    ));
}
#[test]
fn package_rejects_path_traversal_tar_gz() {
    assert!(matches!(
        unpack_tar_gz(&build_tar_gz(&[("../evil.xml", b"<x/>")])).unwrap_err(),
        ArchiveError::PathTraversal(_)
    ));
}
#[test]
fn package_rejects_duplicate_entry_zip() {
    let bytes = build_zip_with_duplicate_name("invoice.xml", b"<a/>", b"<b/>");
    assert!(matches!(
        unpack_zip(&bytes).unwrap_err(),
        ArchiveError::DuplicateEntry(_)
    ));
}
#[test]
fn valid_zip_processes_with_metadata() {
    let meta = br#"{"invoices":[{"ksef_number":"K-1","xml_path":"invoice.xml"}]}"#;
    let bytes = build_zip(&[("invoice.xml", b"<Faktura/>"), ("_metadata.json", meta)]);
    match process_package(&bytes, PackageFormat::Zip, &hwm_ok()) {
        ProcessOutcome::Processed(p) => assert_eq!(p.metadata.invoices[0].ksef_number, "K-1"),
        ProcessOutcome::Quarantined(q) => panic!("{:?}", q.reason),
    }
}
#[test]
fn quarantine_on_missing_xml_ref() {
    let bytes = build_zip(&[(
        "_metadata.json",
        br#"{"invoices":[{"ksef_number":"K-1","xml_path":"missing.xml"}]}"#,
    )]);
    assert!(matches!(
        process_package(&bytes, PackageFormat::Zip, &hwm_ok()),
        ProcessOutcome::Quarantined(_)
    ));
}
#[test]
fn validate_name_helpers() {
    assert!(validate_archive_entry_name("ok/a.xml").is_ok());
    assert!(validate_archive_entry_name("../evil").is_err());
}
