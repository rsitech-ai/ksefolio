use ksefolio_bank_import::{
    transaction_fingerprint, BankStatementParser, DetectionScore, ImportProfile, Mt940Parser,
};

#[test]
fn mt940_parser_detects_and_preserves_source_references() {
    let bytes = include_bytes!("../../../tests/fixtures/banking/mt940-basic.sta");
    let parser = Mt940Parser;
    assert!(parser.detect(bytes) >= DetectionScore::CONFIDENT);
    let parsed = parser.parse(bytes, &ImportProfile::default()).unwrap();
    assert_eq!(
        parsed.account_iban.as_deref(),
        Some("PL61109010140000071219812874")
    );
    assert_eq!(parsed.transactions.len(), 2);
    assert_eq!(parsed.transactions[0].amount.amount().to_string(), "123.45");
    assert!(parsed.transactions[0].credit);
    assert_eq!(
        parsed.transactions[0].source_reference.as_deref(),
        Some("BANKREF-001")
    );
    assert_eq!(parsed.transactions[0].booking_date, "2026-07-15");
    assert!(!parsed.transactions[1].credit);
    let fp = transaction_fingerprint(parsed.account_iban.as_deref(), &parsed.transactions[0]);
    assert_eq!(fp.len(), 64);
}

#[test]
fn mt940_truncated_input_does_not_panic() {
    let _ = Mt940Parser.parse(b":20:X\n:61:26", &ImportProfile::default());
}
