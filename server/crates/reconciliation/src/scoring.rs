//! Integer scoring with explanation features. No floating-point money or scores.

use ksefolio_domain::Money;
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

pub const ENGINE_VERSION: &str = "v1";

/// Advisory feature when bank currency ≠ invoice currency.
/// Confirm is blocked; no silent FX conversion.
pub const FEATURE_FX_MISMATCH: &str = "FX_MISMATCH";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FeatureContribution {
    pub code: String,
    pub points: i32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Candidate {
    pub invoice_id: Uuid,
    pub confidence: i32,
    pub features: Vec<FeatureContribution>,
    pub proposed_amount: Money,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReconciliationInput<'a> {
    pub transaction_amount: Money,
    pub transaction_credit: bool,
    pub remittance: Option<&'a str>,
    pub counterparty_nip: Option<&'a str>,
    pub counterparty_iban: Option<&'a str>,
    pub invoices: &'a [InvoiceCandidate],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvoiceCandidate {
    pub id: Uuid,
    pub invoice_number: String,
    pub ksef_number: Option<String>,
    pub counterparty_nip: Option<String>,
    pub open_amount: Money,
    pub issue_date: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReconciliationResult {
    pub engine_version: String,
    pub candidates: Vec<Candidate>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewMutation {
    pub suggestion_id: Uuid,
    pub action: ReviewAction,
    pub idempotency_key: String,
    pub expected_resource_version: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ReviewAction {
    Confirm,
    Reject,
}

#[derive(Debug, Default)]
pub struct ReconciliationEngine;

impl ReconciliationEngine {
    pub fn v1() -> Self {
        Self
    }

    pub fn evaluate(&self, input: &ReconciliationInput<'_>) -> ReconciliationResult {
        let mut candidates: Vec<Candidate> = input
            .invoices
            .iter()
            .filter_map(|inv| score_one(input, inv))
            .collect();
        candidates.sort_by(|a, b| {
            b.confidence
                .cmp(&a.confidence)
                .then_with(|| {
                    let da = (a.proposed_amount.amount() - input.transaction_amount.amount()).abs();
                    let db = (b.proposed_amount.amount() - input.transaction_amount.amount()).abs();
                    da.cmp(&db)
                })
                .then_with(|| a.invoice_id.cmp(&b.invoice_id))
        });
        ReconciliationResult {
            engine_version: ENGINE_VERSION.into(),
            candidates,
        }
    }

    /// Auto-confirm is only allowed via explicit policy — never by score alone.
    /// FX mismatch advisories are never auto-confirmable (no silent conversion).
    pub fn may_auto_confirm(policy_allows: bool, candidate: &Candidate, threshold: i32) -> bool {
        policy_allows
            && candidate.confidence >= threshold
            && !candidate
                .features
                .iter()
                .any(|f| f.code == FEATURE_FX_MISMATCH)
    }
}

fn score_one(input: &ReconciliationInput<'_>, inv: &InvoiceCandidate) -> Option<Candidate> {
    let mut identity = Vec::new();
    let remittance = normalize(input.remittance.unwrap_or(""));

    if let Some(ksef) = &inv.ksef_number {
        if remittance.contains(&normalize(ksef)) {
            identity.push(FeatureContribution {
                code: "EXACT_KSEF_NUMBER".into(),
                points: 70,
            });
        }
    }
    if remittance.contains(&normalize(&inv.invoice_number)) {
        identity.push(FeatureContribution {
            code: "EXACT_INVOICE_NUMBER".into(),
            points: 60,
        });
    }
    if let (Some(tx_nip), Some(inv_nip)) = (input.counterparty_nip, inv.counterparty_nip.as_deref())
    {
        if normalize(tx_nip) == normalize(inv_nip) {
            identity.push(FeatureContribution {
                code: "EXACT_NIP".into(),
                points: 20,
            });
        }
    }

    let same_currency = input.transaction_amount.currency() == inv.open_amount.currency();

    if !same_currency {
        if identity.is_empty() {
            return None;
        }
        let mut features = identity;
        features.push(FeatureContribution {
            code: FEATURE_FX_MISMATCH.into(),
            points: 0,
        });
        return Some(Candidate {
            invoice_id: inv.id,
            confidence: 0,
            features,
            proposed_amount: input.transaction_amount,
        });
    }

    let mut features = identity;
    if input.transaction_amount.amount() == inv.open_amount.amount() {
        features.push(FeatureContribution {
            code: "EXACT_OPEN_AMOUNT".into(),
            points: 30,
        });
    } else if input.transaction_amount.amount() > Decimal::ZERO
        && input.transaction_amount.amount() < inv.open_amount.amount()
    {
        features.push(FeatureContribution {
            code: "PARTIAL_OPEN_AMOUNT".into(),
            points: 10,
        });
    }

    let confidence: i32 = features.iter().map(|f| f.points).sum();
    if confidence <= 0 {
        return None;
    }
    let proposed = if input.transaction_amount.amount() <= inv.open_amount.amount() {
        input.transaction_amount
    } else {
        inv.open_amount
    };
    Some(Candidate {
        invoice_id: inv.id,
        confidence,
        features,
        proposed_amount: proposed,
    })
}

fn normalize(text: &str) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_uppercase()
}

#[cfg(test)]
mod tests {
    use super::*;
    use ksefolio_domain::CurrencyCode;

    fn pln(v: &str) -> Money {
        Money::new(
            Decimal::from_str_exact(v).unwrap(),
            CurrencyCode::parse("PLN").unwrap(),
        )
    }

    fn eur(v: &str) -> Money {
        Money::new(
            Decimal::from_str_exact(v).unwrap(),
            CurrencyCode::parse("EUR").unwrap(),
        )
    }

    #[test]
    fn exact_invoice_reference_and_amount_produce_an_explainable_top_candidate() {
        let invoice_id = Uuid::from_u128(42);
        let invoices = [InvoiceCandidate {
            id: invoice_id,
            invoice_number: "FV/2026/0001".into(),
            ksef_number: None,
            counterparty_nip: Some("2222222222".into()),
            open_amount: pln("123.45"),
            issue_date: "2026-07-01".into(),
        }];
        let input = ReconciliationInput {
            transaction_amount: pln("123.45"),
            transaction_credit: true,
            remittance: Some("FV/2026/0001"),
            counterparty_nip: Some("2222222222"),
            counterparty_iban: None,
            invoices: &invoices,
        };
        let result = ReconciliationEngine::v1().evaluate(&input);
        assert_eq!(result.candidates[0].invoice_id, invoice_id);
        assert_eq!(result.candidates[0].confidence, 110);
        assert!(result.candidates[0]
            .features
            .iter()
            .any(|f| f.code == "EXACT_INVOICE_NUMBER" && f.points == 60));
        assert!(result.candidates[0]
            .features
            .iter()
            .any(|f| f.code == "EXACT_OPEN_AMOUNT" && f.points == 30));
        assert!(!ReconciliationEngine::may_auto_confirm(
            false,
            &result.candidates[0],
            100
        ));
        assert!(ReconciliationEngine::may_auto_confirm(
            true,
            &result.candidates[0],
            100
        ));
    }

    #[test]
    fn review_mutation_carries_idempotency_and_resource_version() {
        let mutation = ReviewMutation {
            suggestion_id: Uuid::from_u128(1),
            action: ReviewAction::Confirm,
            idempotency_key: "idem-1".into(),
            expected_resource_version: 3,
        };
        let json = serde_json::to_string(&mutation).unwrap();
        assert!(json.contains("idempotencyKey"));
        assert!(json.contains("expectedResourceVersion"));
    }

    #[test]
    fn currency_mismatch_yields_fx_advisory_not_allocatable() {
        let invoice_id = Uuid::from_u128(99);
        let invoices = [InvoiceCandidate {
            id: invoice_id,
            invoice_number: "FV/2026/FX01".into(),
            ksef_number: None,
            counterparty_nip: Some("2222222222".into()),
            open_amount: pln("100.00"),
            issue_date: "2026-07-01".into(),
        }];
        let input = ReconciliationInput {
            transaction_amount: eur("100.00"),
            transaction_credit: true,
            remittance: Some("FV/2026/FX01"),
            counterparty_nip: Some("2222222222"),
            counterparty_iban: None,
            invoices: &invoices,
        };
        let result = ReconciliationEngine::v1().evaluate(&input);
        assert_eq!(result.candidates.len(), 1);
        let c = &result.candidates[0];
        assert_eq!(c.invoice_id, invoice_id);
        assert_eq!(c.confidence, 0);
        assert!(c
            .features
            .iter()
            .any(|f| f.code == FEATURE_FX_MISMATCH && f.points == 0));
        assert!(c.features.iter().any(|f| f.code == "EXACT_INVOICE_NUMBER"));
        assert!(!c.features.iter().any(|f| f.code.contains("OPEN_AMOUNT")));
        assert!(!ReconciliationEngine::may_auto_confirm(true, c, 0));
        assert_eq!(c.proposed_amount.currency().as_str(), "EUR");
    }

    #[test]
    fn currency_mismatch_without_identity_is_omitted() {
        let invoices = [InvoiceCandidate {
            id: Uuid::from_u128(1),
            invoice_number: "FV/OTHER".into(),
            ksef_number: None,
            counterparty_nip: None,
            open_amount: pln("50.00"),
            issue_date: "2026-07-01".into(),
        }];
        let input = ReconciliationInput {
            transaction_amount: eur("50.00"),
            transaction_credit: true,
            remittance: Some("unrelated remittance"),
            counterparty_nip: None,
            counterparty_iban: None,
            invoices: &invoices,
        };
        let result = ReconciliationEngine::v1().evaluate(&input);
        assert!(result.candidates.is_empty());
    }
}
