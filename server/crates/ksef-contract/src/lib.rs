//! Pinned KSeF contract assets and compatibility metadata.
//!
//! Official OpenAPI/XSD bytes are committed under `server/openapi` and
//! `server/schemas`. Builds never fetch the network; digests are verified in
//! tests against `SHA256SUMS` sidecars.

#![forbid(unsafe_code)]

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};

/// Product-facing KSeF API pin label used by Gate A documentation.
pub const API_VERSION: &str = "2.6.1";

/// AuthTokenRequest schema pin (namespace 2.1).
pub const AUTH_TOKEN_REQUEST_VERSION: &str = "2.1";

/// FA(3) schema pin label.
pub const FA3_SCHEMA_LABEL: &str = "FA(3)";

/// Relative asset paths from the `server/` workspace root.
pub mod assets {
    pub const OPENAPI_JSON: &str = "openapi/ksef/2.6.1/openapi.json";
    pub const OPENAPI_SUMS: &str = "openapi/ksef/2.6.1/SHA256SUMS";
    pub const AUTH_XSD: &str = "schemas/auth-token-request/2.1/AuthTokenRequest.xsd";
    pub const AUTH_SUMS: &str = "schemas/auth-token-request/2.1/SHA256SUMS";
    pub const FA3_XSD: &str = "schemas/fa3/FA_3.xsd";
    pub const FA3_SUMS: &str = "schemas/fa3/SHA256SUMS";
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContractPin {
    pub label: String,
    pub path: String,
    pub sha256: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CompatibilityMatrixStub {
    pub api_version: String,
    pub openapi_info_version: String,
    pub auth_token_request_version: String,
    pub fa3_schema_label: String,
    pub pins: Vec<ContractPin>,
    /// Live TEST acceptance is Gate A; unit digests alone are not sufficient.
    pub live_test_required: bool,
    pub notes: Vec<String>,
}

#[derive(Debug, thiserror::Error)]
pub enum ContractError {
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
    #[error("digest mismatch for {path}: expected {expected}, got {actual}")]
    DigestMismatch {
        path: String,
        expected: String,
        actual: String,
    },
    #[error("missing digest line for {0} in SHA256SUMS")]
    MissingSumLine(String),
}

/// Locate the `server/` directory relative to this crate (`crates/ksef-contract`).
pub fn server_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .unwrap_or_else(|_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.."))
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

pub fn verify_pin(
    root: &Path,
    relative_file: &str,
    sums_relative: &str,
) -> Result<String, ContractError> {
    let file_path = root.join(relative_file);
    let sums_path = root.join(sums_relative);
    let bytes = std::fs::read(&file_path)?;
    let actual = sha256_hex(&bytes);
    let sums = std::fs::read_to_string(&sums_path)?;
    let file_name = file_path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(relative_file);
    let expected_line = format!("{actual}  {file_name}");
    if !sums.lines().any(|line| line.trim() == expected_line) {
        // Surface the committed digest if present for clearer failures.
        let committed = sums
            .lines()
            .find_map(|line| {
                let line = line.trim();
                line.strip_suffix(file_name)
                    .map(|prefix| prefix.trim().trim_end_matches("  ").to_string())
            })
            .unwrap_or_else(|| "(missing)".into());
        if committed == "(missing)" {
            return Err(ContractError::MissingSumLine(file_name.into()));
        }
        return Err(ContractError::DigestMismatch {
            path: relative_file.into(),
            expected: committed,
            actual,
        });
    }
    Ok(actual)
}

pub fn compatibility_matrix() -> Result<CompatibilityMatrixStub, ContractError> {
    let root = server_root();
    let openapi_sha = verify_pin(&root, assets::OPENAPI_JSON, assets::OPENAPI_SUMS)?;
    let auth_sha = verify_pin(&root, assets::AUTH_XSD, assets::AUTH_SUMS)?;
    let fa3_sha = verify_pin(&root, assets::FA3_XSD, assets::FA3_SUMS)?;

    let openapi_bytes = std::fs::read(root.join(assets::OPENAPI_JSON))?;
    let openapi: serde_json::Value = serde_json::from_slice(&openapi_bytes)
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
    let info_version = openapi
        .pointer("/info/version")
        .and_then(|v| v.as_str())
        .unwrap_or("unknown")
        .to_string();

    Ok(CompatibilityMatrixStub {
        api_version: API_VERSION.into(),
        openapi_info_version: info_version,
        auth_token_request_version: AUTH_TOKEN_REQUEST_VERSION.into(),
        fa3_schema_label: FA3_SCHEMA_LABEL.into(),
        pins: vec![
            ContractPin {
                label: "openapi".into(),
                path: assets::OPENAPI_JSON.into(),
                sha256: openapi_sha,
            },
            ContractPin {
                label: "auth-token-request".into(),
                path: assets::AUTH_XSD.into(),
                sha256: auth_sha,
            },
            ContractPin {
                label: "fa3".into(),
                path: assets::FA3_XSD.into(),
                sha256: fa3_sha,
            },
        ],
        live_test_required: true,
        notes: vec![
            "Official openapi info.version is currently 'v2'; product pin label remains 2.6.1."
                .into(),
            "Live KSeF TEST acceptance is required for Gate A; digest pins alone are insufficient."
                .into(),
        ],
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn contract_version_is_261() {
        assert_eq!(API_VERSION, "2.6.1");
    }

    #[test]
    fn pinned_assets_match_committed_digests() {
        let matrix = compatibility_matrix().expect("pins must verify");
        assert_eq!(matrix.pins.len(), 3);
        assert!(matrix.live_test_required);
        assert_eq!(matrix.auth_token_request_version, "2.1");
    }
}
