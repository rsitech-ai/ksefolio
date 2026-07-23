use ksefolio_domain::{CurrencyCode, Money};
use ksefolio_reconciliation::{
    InvoiceCandidate, ReconciliationEngine, ReconciliationInput, ENGINE_VERSION,
};
use rust_decimal::Decimal;
use uuid::Uuid;

#[test]
fn golden_fixture_matches_engine_v1() {
    let fixture: serde_json::Value = serde_json::from_str(include_str!(
        "../../../tests/fixtures/reconciliation/golden.json"
    ))
    .unwrap();
    let amount = fixture["transaction"]["amount"].as_str().unwrap();
    let remittance = fixture["transaction"]["remittance"].as_str().unwrap();
    let invoice_id = Uuid::from_u128(7);
    let invoices = [InvoiceCandidate {
        id: invoice_id,
        invoice_number: fixture["expectedInvoiceNumber"]
            .as_str()
            .unwrap()
            .to_string(),
        ksef_number: None,
        counterparty_nip: None,
        open_amount: Money::new(
            Decimal::from_str_exact(amount).unwrap(),
            CurrencyCode::parse("PLN").unwrap(),
        ),
        issue_date: "2026-07-01".into(),
    }];
    let result = ReconciliationEngine::v1().evaluate(&ReconciliationInput {
        transaction_amount: Money::new(
            Decimal::from_str_exact(amount).unwrap(),
            CurrencyCode::parse("PLN").unwrap(),
        ),
        transaction_credit: true,
        remittance: Some(remittance),
        counterparty_nip: None,
        counterparty_iban: None,
        invoices: &invoices,
    });
    assert_eq!(result.engine_version, ENGINE_VERSION);
    assert_eq!(result.candidates[0].invoice_id, invoice_id);
    for code in fixture["expectedFeatures"].as_array().unwrap() {
        let code = code.as_str().unwrap();
        assert!(result.candidates[0].features.iter().any(|f| f.code == code));
    }
}
