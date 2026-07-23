//! Domain types shared by persistence and the API. No framework dependencies.

#![forbid(unsafe_code)]

mod invoice_graph;
mod money;
mod settlement;

pub use invoice_graph::{
    EconomicBalance, GraphError, InvoiceEconomicGroup, InvoiceRelation, InvoiceRelationKind,
};
pub use money::{CurrencyCode, InvalidCurrency, Money, MoneyError};
pub use settlement::{
    AllocationId, BankTransactionId, EvidenceCoverage, InvoiceId, ManualSettlementMethod,
    PaymentState as SettlementPaymentState, SettlementCommand, SettlementEvent, SettlementEventId,
    SettlementEventKind, SettlementLedger, SettlementProjection,
};

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    Owner,
    Administrator,
    Accountant,
    Reviewer,
    Viewer,
}

impl Role {
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "owner" => Some(Self::Owner),
            "administrator" => Some(Self::Administrator),
            "accountant" => Some(Self::Accountant),
            "reviewer" => Some(Self::Reviewer),
            "viewer" => Some(Self::Viewer),
            _ => None,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Owner => "owner",
            Self::Administrator => "administrator",
            Self::Accountant => "accountant",
            Self::Reviewer => "reviewer",
            Self::Viewer => "viewer",
        }
    }

    /// Role-to-capability mapping. The client renders from capabilities only.
    pub fn capabilities(self) -> Vec<&'static str> {
        const VIEWER: &[&str] = &["invoice.read", "dashboard.read", "ksef_connection.read"];
        const REVIEWER: &[&str] = &["reconciliation.review", "audit.read"];
        const ACCOUNTANT: &[&str] = &[
            "bank_import.create",
            "bank_transaction.read",
            "settlement.create",
            "settlement.reverse",
            "jobs.dead_letters",
        ];
        const ADMIN: &[&str] = &[
            "organization.manage",
            "client_policy.manage",
            "ksef_connection.manage",
        ];
        const OWNER: &[&str] = &["invoice.export_raw"];

        let mut capabilities: Vec<&'static str> = VIEWER.to_vec();
        if matches!(
            self,
            Self::Reviewer | Self::Accountant | Self::Administrator | Self::Owner
        ) {
            capabilities.extend(REVIEWER);
        }
        if matches!(self, Self::Accountant | Self::Administrator | Self::Owner) {
            capabilities.extend(ACCOUNTANT);
        }
        if matches!(self, Self::Administrator | Self::Owner) {
            capabilities.extend(ADMIN);
        }
        if matches!(self, Self::Owner) {
            capabilities.extend(OWNER);
        }
        capabilities
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Direction {
    Receivable,
    Payable,
}

impl Direction {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Receivable => "receivable",
            Self::Payable => "payable",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PaymentState {
    Unverified,
    Unpaid,
    PartiallyPaid,
    Paid,
    Overpaid,
}

#[cfg(test)]
mod tests {
    use super::*;
    use rust_decimal::Decimal;

    #[test]
    fn viewer_cannot_settle_and_owner_can() {
        assert!(!Role::Viewer.capabilities().contains(&"settlement.create"));
        assert!(Role::Owner.capabilities().contains(&"settlement.create"));
        assert!(Role::Owner.capabilities().contains(&"invoice.export_raw"));
        assert!(!Role::Administrator
            .capabilities()
            .contains(&"invoice.export_raw"));
    }

    #[test]
    fn accountant_and_above_have_dead_letters() {
        assert!(!Role::Viewer.capabilities().contains(&"jobs.dead_letters"));
        assert!(!Role::Reviewer.capabilities().contains(&"jobs.dead_letters"));
        assert!(Role::Accountant
            .capabilities()
            .contains(&"jobs.dead_letters"));
        assert!(Role::Administrator
            .capabilities()
            .contains(&"jobs.dead_letters"));
        assert!(Role::Owner.capabilities().contains(&"jobs.dead_letters"));
    }

    #[test]
    fn money_serializes_amount_as_string() {
        let money = Money::new(Decimal::new(123456, 2), CurrencyCode::parse("PLN").unwrap());
        let json = serde_json::to_string(&money).unwrap();
        assert_eq!(json, r#"{"amount":"1234.56","currency":"PLN"}"#);
    }

    #[test]
    fn currency_rejects_lowercase_and_wrong_length() {
        assert!(CurrencyCode::parse("pln").is_err());
        assert!(CurrencyCode::parse("PLNX").is_err());
    }
}
