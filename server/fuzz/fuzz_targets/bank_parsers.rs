//! Fuzz CAMT.053 / MT940 / CSV bank parsers: no panic on untrusted bytes.

#![no_main]

use libfuzzer_sys::fuzz_target;
use ksefolio_bank_import::{
    BankStatementParser, Camt053Parser, CsvColumnMap, CsvColumns, CsvProfileParser, ImportProfile,
    Mt940Parser,
};

const MAX_FUZZ_BYTES: usize = 64 * 1024;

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
            credit_values: vec!["CRDT".into(), "C".into(), "credit".into()],
            debit_values: vec!["DBIT".into(), "D".into(), "debit".into()],
        }),
    }
}

fuzz_target!(|data: &[u8]| {
    let data = if data.len() > MAX_FUZZ_BYTES {
        &data[..MAX_FUZZ_BYTES]
    } else {
        data
    };
    let profile = csv_profile();

    let _ = Camt053Parser.detect(data);
    let _ = Camt053Parser.parse(data, &ImportProfile::default());

    let _ = Mt940Parser.detect(data);
    let _ = Mt940Parser.parse(data, &ImportProfile::default());

    let _ = CsvProfileParser.detect(data);
    let _ = CsvProfileParser.parse(data, &profile);

    // CAMT path must still reject DTD/entity markers when UTF-8.
    if let Ok(text) = std::str::from_utf8(data) {
        if text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
            assert!(matches!(
                Camt053Parser.parse(data, &ImportProfile::default()),
                Err(ksefolio_bank_import::ImportError::ForbiddenXmlConstruct)
            ));
        }
    }
});
