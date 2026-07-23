//! Stable transaction fingerprint (versioned).

use crate::model::ParsedBankTransaction;
use sha2::{Digest, Sha256};

pub const FINGERPRINT_VERSION: &str = "v1";

pub fn transaction_fingerprint(account_iban: Option<&str>, tx: &ParsedBankTransaction) -> String {
    let mut hasher = Sha256::new();
    hasher.update(FINGERPRINT_VERSION.as_bytes());
    hasher.update(b"|");
    hasher.update(account_iban.unwrap_or("").as_bytes());
    hasher.update(b"|");
    hasher.update(tx.booking_date.as_bytes());
    hasher.update(b"|");
    hasher.update(tx.value_date.as_deref().unwrap_or("").as_bytes());
    hasher.update(b"|");
    hasher.update(tx.amount.amount().to_string().as_bytes());
    hasher.update(b"|");
    hasher.update(tx.amount.currency().as_str().as_bytes());
    hasher.update(b"|");
    hasher.update(tx.source_reference.as_deref().unwrap_or("").as_bytes());
    hasher.update(b"|");
    hasher.update(tx.counterparty_iban.as_deref().unwrap_or("").as_bytes());
    hasher.update(b"|");
    let remittance = normalize_remittance(tx.remittance.as_deref().unwrap_or(""));
    hasher.update(remittance.as_bytes());
    hasher.update(b"|");
    hasher.update(if tx.credit { b"C" } else { b"D" });
    hex::encode(hasher.finalize())
}

fn normalize_remittance(text: &str) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_uppercase()
}
