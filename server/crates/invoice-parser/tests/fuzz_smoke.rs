//! Stable no-panic smoke for random / hostile FA(3) bytes (design §15/§24).
//! Full libFuzzer targets live under `server/fuzz/`.

use ksefolio_invoice_parser::{parse_fa3, ParseError, ParseLimits};

#[test]
fn random_bytes_do_not_panic() {
    let limits = ParseLimits::tight_for_tests();
    let samples: &[&[u8]] = &[
        b"",
        b"\x00\x01\xff",
        b"<a>",
        b"<<<<<<<<",
        &[0u8; 1024],
        br#"<!DOCTYPE x [<!ENTITY y SYSTEM "file:///etc/passwd">]><Faktura>&y;</Faktura>"#,
        br#"<?xml version="1.0"?><Faktura><P_1>x</P_1></Faktura>"#,
    ];
    for sample in samples {
        let _ = parse_fa3(sample, limits);
    }
}

#[test]
fn dtd_and_entity_still_rejected_under_fuzz_smoke() {
    let xml = br#"<!DOCTYPE x [<!ENTITY y SYSTEM 'file:///etc/passwd'>]><Invoice>&y;</Invoice>"#;
    assert!(matches!(
        parse_fa3(xml, ParseLimits::tight_for_tests()),
        Err(ParseError::ForbiddenXmlConstruct)
    ));
}
