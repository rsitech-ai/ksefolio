//! Stable no-panic smoke for archive path safety (design §15/§24).
//! Full libFuzzer targets live under `server/fuzz/`.

use ksefolio_ksef_sync::{unpack_tar_gz, unpack_zip, validate_archive_entry_name, ArchiveError};
use std::path::{Component, Path};

#[test]
fn hostile_names_and_bytes_do_not_panic() {
    let names = [
        "",
        ".",
        "..",
        "../etc/passwd",
        "/etc/passwd",
        "ok/invoice.xml",
        "a/../../b.xml",
        "ok\0evil",
        "\\\\server\\share",
    ];
    for name in names {
        if let Ok(normalized) = validate_archive_entry_name(name) {
            assert!(!name.contains('\0'));
            assert!(!normalized.split('/').any(|p| p == ".."));
            assert!(!Path::new(name.trim()).components().any(|c| {
                matches!(
                    c,
                    Component::ParentDir | Component::RootDir | Component::Prefix(_)
                )
            }));
        }
    }

    for bytes in [
        &b""[..],
        &b"PK\x03\x04garbage"[..],
        &b"\x1f\x8b\x08\x00not-a-gzip"[..],
        &[0u8; 64][..],
    ] {
        let _ = unpack_zip(bytes);
        let _ = unpack_tar_gz(bytes);
    }
}

#[test]
fn path_traversal_still_rejected() {
    assert!(matches!(
        validate_archive_entry_name("../evil.xml"),
        Err(ArchiveError::PathTraversal(_))
    ));
    assert!(matches!(
        validate_archive_entry_name("/abs.xml"),
        Err(ArchiveError::AbsolutePath(_))
    ));
}
