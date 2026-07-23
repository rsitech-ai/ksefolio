//! Bank import models and parser trait.

use ksefolio_domain::Money;
use serde::{Deserialize, Serialize};
use thiserror::Error;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct DetectionScore(pub u8);

impl DetectionScore {
    pub const CONFIDENT: Self = Self(80);
    pub const POSSIBLE: Self = Self(40);
    pub const NO: Self = Self(0);
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ImportProfile {
    pub timezone: Option<String>,
    /// Required for `csv` format; ignored by CAMT/MT940.
    pub csv: Option<CsvColumnMap>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CsvColumnMap {
    #[serde(default = "default_delimiter")]
    pub delimiter: String,
    #[serde(default = "default_true")]
    pub has_header: bool,
    pub columns: CsvColumns,
    #[serde(default = "default_credit_values")]
    pub credit_values: Vec<String>,
    #[serde(default = "default_debit_values")]
    pub debit_values: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CsvColumns {
    pub booking_date: String,
    pub amount: String,
    pub currency: Option<String>,
    pub credit_debit: Option<String>,
    pub reference: Option<String>,
    pub remittance: Option<String>,
    pub counterparty_name: Option<String>,
    pub counterparty_iban: Option<String>,
    pub account_iban: Option<String>,
}

fn default_delimiter() -> String {
    ",".into()
}
fn default_true() -> bool {
    true
}
fn default_credit_values() -> Vec<String> {
    vec!["CRDT".into(), "C".into(), "credit".into()]
}
fn default_debit_values() -> Vec<String> {
    vec!["DBIT".into(), "D".into(), "debit".into()]
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedBankTransaction {
    pub amount: Money,
    pub booking_date: String,
    pub value_date: Option<String>,
    pub source_reference: Option<String>,
    pub counterparty_name: Option<String>,
    pub counterparty_iban: Option<String>,
    pub remittance: Option<String>,
    pub credit: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedStatement {
    pub account_iban: Option<String>,
    pub transactions: Vec<ParsedBankTransaction>,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ImportError {
    #[error("forbidden xml construct")]
    ForbiddenXmlConstruct,
    #[error("limits exceeded")]
    LimitsExceeded,
    #[error("malformed statement")]
    Malformed,
    #[error("unsupported format")]
    Unsupported,
}

pub trait BankStatementParser: Send + Sync {
    fn format_id(&self) -> &'static str;
    fn detect(&self, input: &[u8]) -> DetectionScore;
    fn parse(&self, input: &[u8], profile: &ImportProfile) -> Result<ParsedStatement, ImportError>;
}

/// Quarantine → commit workflow stub (persistence/outbox wired by migration + jobs).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ImportWorkflow {
    Quarantined,
    Detected { format_id: String },
    Parsed { transaction_count: usize },
    Committed { import_id: String },
    Failed { code: String },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QuarantineCommit {
    pub source_sha256: String,
    pub format_id: String,
    pub fingerprints: Vec<String>,
    pub workflow: ImportWorkflow,
}

impl QuarantineCommit {
    pub fn from_parsed(source: &[u8], format_id: &str, statement: &ParsedStatement) -> Self {
        use sha2::{Digest, Sha256};
        let source_sha256 = hex::encode(Sha256::digest(source));
        let fingerprints = statement
            .transactions
            .iter()
            .map(|tx| {
                crate::fingerprint::transaction_fingerprint(statement.account_iban.as_deref(), tx)
            })
            .collect();
        Self {
            source_sha256,
            format_id: format_id.into(),
            fingerprints,
            workflow: ImportWorkflow::Parsed {
                transaction_count: statement.transactions.len(),
            },
        }
    }

    pub fn commit(mut self, import_id: impl Into<String>) -> Self {
        self.workflow = ImportWorkflow::Committed {
            import_id: import_id.into(),
        };
        self
    }
}
