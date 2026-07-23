use ksefolio_bank_import::{
    BankStatementParser, CsvColumnMap, CsvProfileParser, DetectionScore, ImportProfile,
};

#[test]
fn csv_profile_parser_reads_mapped_columns() {
    let profile_json = include_str!("../../../tests/fixtures/banking/profile.json");
    let map = CsvColumnMap::from_profile_json(profile_json).unwrap();
    let bytes = include_bytes!("../../../tests/fixtures/banking/profile-basic.csv");
    let parser = CsvProfileParser;
    assert!(parser.detect(bytes) >= DetectionScore::POSSIBLE);
    let parsed = parser
        .parse(
            bytes,
            &ImportProfile {
                timezone: None,
                csv: Some(map),
            },
        )
        .unwrap();
    assert_eq!(parsed.transactions.len(), 2);
    assert_eq!(parsed.transactions[0].amount.amount().to_string(), "123.45");
    assert_eq!(
        parsed.transactions[0].source_reference.as_deref(),
        Some("BANKREF-001")
    );
    assert_eq!(
        parsed.transactions[0].remittance.as_deref(),
        Some("FV/2026/0001")
    );
    assert!(parsed.transactions[0].credit);
    assert!(!parsed.transactions[1].credit);
}

#[test]
fn csv_without_profile_is_unsupported() {
    let bytes = include_bytes!("../../../tests/fixtures/banking/profile-basic.csv");
    assert!(matches!(
        CsvProfileParser.parse(bytes, &ImportProfile::default()),
        Err(ksefolio_bank_import::ImportError::Unsupported)
    ));
}
