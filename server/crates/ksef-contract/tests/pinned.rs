use ksefolio_ksef_contract::{assets, compatibility_matrix, server_root, verify_pin, API_VERSION};
use sha2::{Digest, Sha256};
use std::fs;

#[test]
fn contract_version_is_261() {
    assert_eq!(API_VERSION, "2.6.1");
}

#[test]
fn committed_openapi_matches_committed_digest() {
    let root = server_root();
    let bytes = fs::read(root.join(assets::OPENAPI_JSON)).unwrap();
    let expected = fs::read_to_string(root.join(assets::OPENAPI_SUMS)).unwrap();
    let actual = hex::encode(Sha256::digest(bytes));
    assert!(
        expected
            .lines()
            .any(|line| line.trim() == format!("{actual}  openapi.json")),
        "openapi digest missing from SHA256SUMS"
    );
}

#[test]
fn all_committed_pins_verify() {
    let root = server_root();
    verify_pin(&root, assets::OPENAPI_JSON, assets::OPENAPI_SUMS).unwrap();
    verify_pin(&root, assets::AUTH_XSD, assets::AUTH_SUMS).unwrap();
    verify_pin(&root, assets::FA3_XSD, assets::FA3_SUMS).unwrap();
    let matrix = compatibility_matrix().unwrap();
    assert!(!matrix.openapi_info_version.is_empty());
}
