//! Stable no-panic smoke for bank parsers (design §15/§24).
//! Full libFuzzer targets live under `server/fuzz/`.

use ksefolio_bank_import::{
    BankStatementParser, Camt053Parser, CsvColumnMap, CsvColumns, CsvProfileParser, ImportError,
    ImportProfile, Mt940Parser,
};

fn csv_profile() -> ImportProfile {
    ImportProfile {
        timezone: None,
        csv: Some(CsvColumnMap {
            delimiter: ",".into(),
            has_header: true,
            columns: CsvColumns {
                booking_date: "date".into(),
                amount: "amount".into(),
                currency: Some("currency".into()),
                credit_debit: Some("side".into()),
                reference: Some("ref".into()),
                remittance: Some("description".into()),
                counterparty_name: Some("counterparty".into()),
                counterparty_iban: Some("iban".into()),
                account_iban: Some("account".into()),
            },
            credit_values: vec!["CRDT".into(), "C".into()],
            debit_values: vec!["DBIT".into(), "D".into()],
        }),
    }
}

#[test]
fn random_bytes_do_not_panic_across_parsers() {
    let profile = csv_profile();
    let samples: &[&[u8]] = &[
        b"",
        b"\xff\xfe",
        b":20:REF\n:61:260715C123,45NTRFNONREF",
        b"date,amount,side\n2026-01-01,10.00,C\n",
        br#"<!DOCTYPE x [<!ENTITY y SYSTEM "file:///etc/passwd">]><Document>&y;</Document>"#,
        br#"<Document xmlns='urn:iso:std:iso:20022:tech:xsd:camt.053.001.02'><BkToCstmrStmt/></Document>"#,
    ];
    for sample in samples {
        let _ = Camt053Parser.detect(sample);
        let _ = Camt053Parser.parse(sample, &ImportProfile::default());
        let _ = Mt940Parser.detect(sample);
        let _ = Mt940Parser.parse(sample, &ImportProfile::default());
        let _ = CsvProfileParser.detect(sample);
        let _ = CsvProfileParser.parse(sample, &profile);
    }
}

#[test]
fn camt_dtd_still_rejected() {
    let xml = br#"<!DOCTYPE x [<!ENTITY y SYSTEM 'file:///etc/passwd'>]><Document><BkToCstmrStmt/></Document>"#;
    assert!(matches!(
        Camt053Parser.parse(xml, &ImportProfile::default()),
        Err(ImportError::ForbiddenXmlConstruct)
    ));
}
