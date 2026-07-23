//! Append-only settlement ledger with conservation invariants.

use crate::money::{Money, MoneyError};
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct InvoiceId(pub Uuid);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct BankTransactionId(pub Uuid);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct SettlementEventId(pub Uuid);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AllocationId(pub Uuid);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SettlementPaymentState {
    Unverified,
    Unpaid,
    PartiallyPaid,
    Paid,
    Overpaid,
}

// Re-export alias used by lib.
pub use SettlementPaymentState as PaymentState;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum EvidenceCoverage {
    Complete,
    Incomplete,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ManualSettlementMethod {
    Cash,
    Card,
    Compensation,
    Other(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum SettlementEventKind {
    BankPaymentAllocated {
        transaction_id: BankTransactionId,
        invoice_id: InvoiceId,
        amount: Money,
    },
    BankPaymentAllocationReversed {
        allocation_event_id: SettlementEventId,
        reason: String,
    },
    ManualSettlementRecorded {
        invoice_id: InvoiceId,
        method: ManualSettlementMethod,
        amount: Money,
    },
    ManualSettlementReversed {
        settlement_event_id: SettlementEventId,
        reason: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SettlementEvent {
    pub id: SettlementEventId,
    pub kind: SettlementEventKind,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SettlementCommand {
    pub kind: SettlementEventKind,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SettlementProjection {
    pub open_balance: Money,
    pub payment_state: SettlementPaymentState,
    pub projection_version: u64,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum SettlementError {
    #[error("allocation exceeds available transaction value")]
    ExceedsTransaction,
    #[error("unknown allocation to reverse")]
    UnknownAllocation,
    #[error("already reversed")]
    AlreadyReversed,
    #[error(transparent)]
    Money(#[from] MoneyError),
}

#[derive(Debug, Clone)]
pub struct SettlementLedger {
    document_balance: Money,
    coverage: EvidenceCoverage,
    events: Vec<SettlementEvent>,
    active_allocations: Vec<(SettlementEventId, Money)>,
    reversed: Vec<SettlementEventId>,
}

impl SettlementLedger {
    pub fn new(document_balance: Money) -> Self {
        Self {
            document_balance,
            coverage: EvidenceCoverage::Complete,
            events: Vec::new(),
            active_allocations: Vec::new(),
            reversed: Vec::new(),
        }
    }

    pub fn with_coverage(mut self, coverage: EvidenceCoverage) -> Self {
        self.coverage = coverage;
        self
    }

    pub fn events(&self) -> &[SettlementEvent] {
        &self.events
    }

    pub fn record(
        &mut self,
        kind: SettlementEventKind,
    ) -> Result<SettlementEvent, SettlementError> {
        match &kind {
            SettlementEventKind::BankPaymentAllocated { amount, .. }
            | SettlementEventKind::ManualSettlementRecorded { amount, .. } => {
                let currency = self.document_balance.currency();
                let allocated = self
                    .active_allocations
                    .iter()
                    .try_fold(Money::new(Decimal::ZERO, currency), |sum, (_, existing)| {
                        sum.checked_add(*existing)
                    })?;
                allocated.checked_add(*amount)?;
                self.active_allocations
                    .push((SettlementEventId(Uuid::new_v4()), *amount));
            }
            SettlementEventKind::BankPaymentAllocationReversed {
                allocation_event_id,
                ..
            }
            | SettlementEventKind::ManualSettlementReversed {
                settlement_event_id: allocation_event_id,
                ..
            } => {
                if self.reversed.contains(allocation_event_id) {
                    return Err(SettlementError::AlreadyReversed);
                }
                let idx = self
                    .active_allocations
                    .iter()
                    .position(|(id, _)| id == allocation_event_id)
                    .ok_or(SettlementError::UnknownAllocation)?;
                self.active_allocations.remove(idx);
                self.reversed.push(*allocation_event_id);
            }
        }

        let id = match &kind {
            SettlementEventKind::BankPaymentAllocated { .. }
            | SettlementEventKind::ManualSettlementRecorded { .. } => {
                // Replace the placeholder id with the real event id.
                let id = SettlementEventId(Uuid::new_v4());
                if let Some(last) = self.active_allocations.last_mut() {
                    last.0 = id;
                }
                id
            }
            _ => SettlementEventId(Uuid::new_v4()),
        };

        let event = SettlementEvent { id, kind };
        self.events.push(event.clone());
        Ok(event)
    }

    pub fn projection(&self) -> SettlementProjection {
        if self.coverage == EvidenceCoverage::Incomplete && self.active_allocations.is_empty() {
            return SettlementProjection {
                open_balance: self.document_balance,
                payment_state: SettlementPaymentState::Unverified,
                projection_version: self.events.len() as u64,
            };
        }

        let currency = self.document_balance.currency();
        let mut allocated = Money::new(Decimal::ZERO, currency);
        for (_, amount) in &self.active_allocations {
            allocated = allocated.checked_add(*amount).expect("allocation sum");
        }
        let open = self
            .document_balance
            .checked_sub(allocated)
            .unwrap_or_else(|_| Money::new(Decimal::ZERO, currency));

        let payment_state = if allocated.is_zero() {
            SettlementPaymentState::Unpaid
        } else if open.is_zero() {
            SettlementPaymentState::Paid
        } else if open.is_sign_negative() {
            SettlementPaymentState::Overpaid
        } else {
            SettlementPaymentState::PartiallyPaid
        };

        SettlementProjection {
            open_balance: if open.is_sign_negative() {
                Money::new(Decimal::ZERO, currency)
            } else {
                open
            },
            payment_state,
            projection_version: self.events.len() as u64,
        }
    }
}

/// Helper used by tests: allocate against a known event id.
impl SettlementLedger {
    pub fn record_allocation(
        &mut self,
        transaction_id: BankTransactionId,
        invoice_id: InvoiceId,
        amount: Money,
    ) -> Result<SettlementEvent, SettlementError> {
        self.record(SettlementEventKind::BankPaymentAllocated {
            transaction_id,
            invoice_id,
            amount,
        })
    }

    pub fn reverse_allocation(
        &mut self,
        allocation_event_id: SettlementEventId,
        reason: impl Into<String>,
    ) -> Result<SettlementEvent, SettlementError> {
        self.record(SettlementEventKind::BankPaymentAllocationReversed {
            allocation_event_id,
            reason: reason.into(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::money::CurrencyCode;

    fn pln(amount: i64) -> Money {
        Money::new(Decimal::new(amount, 0), CurrencyCode::parse("PLN").unwrap())
    }

    #[test]
    fn reversal_restores_open_balance_without_deleting_the_original_allocation() {
        let mut ledger = SettlementLedger::new(pln(1000));
        let allocation = ledger
            .record_allocation(
                BankTransactionId(Uuid::from_u128(1)),
                InvoiceId(Uuid::from_u128(2)),
                pln(600),
            )
            .unwrap();
        assert_eq!(
            ledger.projection().open_balance.amount(),
            Decimal::new(400, 0)
        );
        ledger
            .reverse_allocation(allocation.id, "bank chargeback")
            .unwrap();
        assert_eq!(
            ledger.projection().open_balance.amount(),
            Decimal::new(1000, 0)
        );
        assert_eq!(ledger.events().len(), 2);
    }

    #[test]
    fn incomplete_account_coverage_produces_unverified_not_unpaid() {
        let ledger = SettlementLedger::new(pln(1000)).with_coverage(EvidenceCoverage::Incomplete);
        assert_eq!(
            ledger.projection().payment_state,
            SettlementPaymentState::Unverified
        );
    }

    #[test]
    fn allocation_currency_mismatch_is_rejected_without_mutating_the_ledger() {
        let mut ledger = SettlementLedger::new(pln(1000));
        let eur = Money::new(Decimal::new(600, 0), CurrencyCode::parse("EUR").unwrap());

        assert_eq!(
            ledger.record_allocation(
                BankTransactionId(Uuid::from_u128(1)),
                InvoiceId(Uuid::from_u128(2)),
                eur,
            ),
            Err(SettlementError::Money(MoneyError::CurrencyMismatch))
        );
        assert!(ledger.events().is_empty());
        assert_eq!(
            ledger.projection().open_balance.amount(),
            Decimal::new(1000, 0)
        );
    }

    #[test]
    fn allocation_sum_overflow_is_rejected_without_appending_an_event() {
        let pln = CurrencyCode::parse("PLN").unwrap();
        let mut ledger = SettlementLedger::new(Money::new(Decimal::MAX, pln));
        ledger
            .record_allocation(
                BankTransactionId(Uuid::from_u128(1)),
                InvoiceId(Uuid::from_u128(2)),
                Money::new(Decimal::MAX, pln),
            )
            .unwrap();

        assert_eq!(
            ledger.record_allocation(
                BankTransactionId(Uuid::from_u128(3)),
                InvoiceId(Uuid::from_u128(2)),
                Money::new(Decimal::ONE, pln),
            ),
            Err(SettlementError::Money(MoneyError::Overflow))
        );
        assert_eq!(ledger.events().len(), 1);
        assert_eq!(ledger.projection().open_balance.amount(), Decimal::ZERO);
    }
}
