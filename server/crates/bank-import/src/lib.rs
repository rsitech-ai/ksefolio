//! Bank statement import: parser trait, CAMT.053 / MT940 / CSV, fingerprints.

#![forbid(unsafe_code)]

mod camt053;
mod csv_profile;
mod fingerprint;
mod model;
mod mt940;

pub use camt053::Camt053Parser;
pub use csv_profile::{parse_with_map, CsvProfileParser};
pub use fingerprint::{transaction_fingerprint, FINGERPRINT_VERSION};
pub use model::{
    BankStatementParser, CsvColumnMap, CsvColumns, DetectionScore, ImportError, ImportProfile,
    ImportWorkflow, ParsedBankTransaction, ParsedStatement, QuarantineCommit,
};
pub use mt940::Mt940Parser;

/// Pick the best parser for `input`, optionally biased by `format_hint`.
pub fn detect_parser(
    input: &[u8],
    format_hint: Option<&str>,
) -> Option<&'static dyn BankStatementParser> {
    const PARSERS: &[&dyn BankStatementParser] = &[&Camt053Parser, &Mt940Parser, &CsvProfileParser];
    if let Some(hint) = format_hint {
        let hint = hint.to_ascii_lowercase();
        for p in PARSERS {
            if p.format_id() == hint || hint.contains(p.format_id()) {
                return Some(*p);
            }
        }
    }
    PARSERS
        .iter()
        .copied()
        .max_by_key(|p| p.detect(input).0)
        .filter(|p| p.detect(input) > DetectionScore::NO)
}
