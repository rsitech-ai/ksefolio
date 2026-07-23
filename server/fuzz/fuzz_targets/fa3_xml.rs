//! Fuzz FA(3) invoice XML parser: no panic, DTD/XXE constructs stay rejected.

#![no_main]

use libfuzzer_sys::fuzz_target;
use ksefolio_invoice_parser::{parse_fa3, ParseError, ParseLimits};

const MAX_FUZZ_BYTES: usize = 64 * 1024;

fuzz_target!(|data: &[u8]| {
    let data = if data.len() > MAX_FUZZ_BYTES {
        &data[..MAX_FUZZ_BYTES]
    } else {
        data
    };
    let limits = ParseLimits::tight_for_tests();

    // Random bytes must never panic.
    let _ = parse_fa3(data, limits);

    // If the input still contains DTD/entity markers after UTF-8 decode,
    // the parser must reject them (no XXE / entity expansion path).
    if let Ok(text) = std::str::from_utf8(data) {
        if text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
            assert!(matches!(
                parse_fa3(data, limits),
                Err(ParseError::ForbiddenXmlConstruct)
            ));
        }
    }
});
