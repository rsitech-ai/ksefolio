//! Fuzz ZIP/tar.gz unpack and path validation: no panic, traversal rejected.

#![no_main]

use libfuzzer_sys::fuzz_target;
use ksefolio_ksef_sync::{unpack_tar_gz, unpack_zip, validate_archive_entry_name};
use std::path::{Component, Path};

const MAX_FUZZ_BYTES: usize = 128 * 1024;

fuzz_target!(|data: &[u8]| {
    // First byte selects mode so libFuzzer explores names vs archive bytes.
    if data.is_empty() {
        return;
    }
    let (mode, rest) = (data[0], &data[1..]);

    match mode % 3 {
        0 => {
            let name = String::from_utf8_lossy(rest);
            match validate_archive_entry_name(&name) {
                Ok(normalized) => {
                    // Accepted names must be relative and free of `..` components.
                    assert!(!name.contains('\0'));
                    assert!(!normalized.split('/').any(|p| p == ".."));
                    assert!(!Path::new(name.trim()).components().any(|c| {
                        matches!(
                            c,
                            Component::ParentDir | Component::RootDir | Component::Prefix(_)
                        )
                    }));
                }
                Err(_) => {}
            }
        }
        1 => {
            let bytes = if rest.len() > MAX_FUZZ_BYTES {
                &rest[..MAX_FUZZ_BYTES]
            } else {
                rest
            };
            let _ = unpack_zip(bytes);
        }
        _ => {
            let bytes = if rest.len() > MAX_FUZZ_BYTES {
                &rest[..MAX_FUZZ_BYTES]
            } else {
                rest
            };
            let _ = unpack_tar_gz(bytes);
        }
    }
});
