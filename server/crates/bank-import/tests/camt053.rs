use ksefolio_bank_import::{
    transaction_fingerprint, BankStatementParser, Camt053Parser, DetectionScore, ImportProfile,
    QuarantineCommit,
};

#[test]
fn camt053_parser_detects_and_preserves_source_references() {
    let bytes = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let parser = Camt053Parser;
    assert!(parser.detect(bytes) >= DetectionScore::CONFIDENT);
    let parsed = parser.parse(bytes, &ImportProfile::default()).unwrap();
    assert_eq!(parsed.transactions.len(), 2);
    assert_eq!(parsed.transactions[0].amount.amount().to_string(), "123.45");
    assert_eq!(
        parsed.transactions[0].source_reference.as_deref(),
        Some("BANKREF-001")
    );
    assert_eq!(parsed.transactions[0].booking_date, "2026-07-15");
}

#[test]
fn identical_transactions_share_fingerprint_for_idempotency() {
    let bytes = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let parsed = Camt053Parser
        .parse(bytes, &ImportProfile::default())
        .unwrap();
    let a = transaction_fingerprint(parsed.account_iban.as_deref(), &parsed.transactions[0]);
    let b = transaction_fingerprint(parsed.account_iban.as_deref(), &parsed.transactions[0]);
    assert_eq!(a, b);
    let commit = QuarantineCommit::from_parsed(bytes, "camt.053", &parsed).commit("imp-1");
    assert_eq!(commit.fingerprints.len(), 2);
}

#[test]
fn parser_never_panics_on_truncated_input() {
    let bytes = br#"<Document><BkToCstmrStmt><Stmt><Ntry><Amt Ccy="PLN">1"#;
    // Truncated input must not panic; empty or error are both acceptable.
    let _ = Camt053Parser.parse(bytes, &ImportProfile::default());
}
