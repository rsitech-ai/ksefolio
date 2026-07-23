//! Opaque token material. Only SHA-256 hashes are ever persisted.

use rand::RngCore;
use sha2::{Digest, Sha256};

pub const ACCESS_PREFIX: &str = "ksefat_";
pub const REFRESH_PREFIX: &str = "ksefrt_";
pub const ENROLLMENT_PREFIX: &str = "ksefen_";
pub const APP_CODE_PREFIX: &str = "ksefac_";
pub const EXPORT_DOWNLOAD_PREFIX: &str = "ksefex_";

/// 256-bit random token rendered as prefix + lowercase hex.
pub fn generate(prefix: &str) -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    let mut token = String::with_capacity(prefix.len() + 64);
    token.push_str(prefix);
    for byte in bytes {
        use std::fmt::Write;
        let _ = write!(token, "{byte:02x}");
    }
    token
}

pub fn hash(token: &str) -> Vec<u8> {
    Sha256::digest(token.as_bytes()).to_vec()
}
