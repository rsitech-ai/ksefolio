//! Reconciliation inbox and conflict-safe confirm/reject mutations.

use ksefolio_domain::PaymentState;
use rust_decimal::Decimal;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::financial_idempotency::{self, BindingState, FinancialCommand};
use crate::{audit, notifications};
use crate::{Db, PersistenceError, Result};

#[derive(Debug, Clone)]
pub struct ReviewResult {
    pub suggestion_id: Uuid,
    pub status: String,
    pub resource_version: i64,
    pub replayed: bool,
}

impl Db {
    pub async fn reconciliation_inbox(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
    ) -> Result<(Vec<Value>, Option<String>)> {
        let after = cursor
            .and_then(|c| Uuid::parse_str(c).ok())
            .unwrap_or(Uuid::nil());
        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            "select id, bank_transaction_id, invoice_id, confidence, engine_version,
                    features, resource_version
             from reconciliation_suggestions
             where organization_id = $1 and status = 'pending' and id > $2
             order by confidence desc, id asc
             limit $3",
        )
        .bind(organization_id)
        .bind(after)
        .bind(limit)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let next = rows.last().map(|r| r.get::<Uuid, _>("id").to_string());
        let suggestions = rows
            .into_iter()
            .map(|row| {
                json!({
                    "id": row.get::<Uuid, _>("id").to_string(),
                    "bankTransactionID": row.get::<Uuid, _>("bank_transaction_id").to_string(),
                    "invoiceID": row.get::<Uuid, _>("invoice_id").to_string(),
                    "confidence": row.get::<i32, _>("confidence"),
                    "engineVersion": row.get::<String, _>("engine_version"),
                    "features": row.get::<Value, _>("features"),
                    "resourceVersion": row.get::<i64, _>("resource_version").to_string(),
                })
            })
            .collect();
        Ok((suggestions, next))
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn review_suggestion(
        &self,
        organization_id: Uuid,
        suggestion_id: Uuid,
        action: &str, // "confirm" | "reject"
        idempotency_key: &str,
        expected_resource_version: i64,
        reason: Option<&str>,
        // Optional confirm amount (design §18.2 partial / overpayment). When set,
        // must be positive and ≤ min(available, open). Omitted → allocate that min
        // (bank > open leaves unmatched remainder on available_amount).
        allocate_amount: Option<Decimal>,
        allocate_currency: Option<&str>,
        actor_user_id: Option<Uuid>,
    ) -> Result<ReviewResult> {
        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = suggestion_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "reconciliation.review",
                resource_type: "suggestion",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "action": action,
                    "allocateAmount": allocate_amount.map(canonical_decimal),
                    "allocateCurrency": allocate_currency,
                    "expectedResourceVersion": expected_resource_version,
                    "reason": reason,
                }),
            },
        )
        .await?;

        // Idempotent replay.
        let prior = sqlx::query(
            "select result_body from reconciliation_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Value = row.get("result_body");
            return Ok(ReviewResult {
                suggestion_id,
                status: body["status"].as_str().unwrap_or(action).into(),
                resource_version: body["resourceVersion"]
                    .as_str()
                    .and_then(|s| s.parse().ok())
                    .unwrap_or(expected_resource_version),
                replayed: true,
            });
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let suggestion = sqlx::query(
            "select id, bank_transaction_id, invoice_id, status, resource_version, confidence
             from reconciliation_suggestions
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(suggestion_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let current_version: i64 = suggestion.get("resource_version");
        let status: String = suggestion.get("status");
        if current_version != expected_resource_version {
            return Err(PersistenceError::Conflict);
        }
        if status != "pending" {
            return Err(PersistenceError::Conflict);
        }

        let invoice_id: Uuid = suggestion.get("invoice_id");
        let bank_tx_id: Uuid = suggestion.get("bank_transaction_id");
        let new_status = if action == "confirm" {
            "confirmed"
        } else {
            "rejected"
        };

        if action == "confirm" {
            // Lock invoice + bank transaction; allocate conservatively.
            let invoice = sqlx::query(
                "select open_amount, currency, payment_state, gross_amount
                 from invoices
                 where organization_id = $1 and id = $2
                 for update",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .fetch_one(&mut *tx)
            .await?;

            let bank_tx = sqlx::query(
                "select amount, currency, available_amount, credit
                 from bank_transactions
                 where organization_id = $1 and id = $2
                 for update",
            )
            .bind(organization_id)
            .bind(bank_tx_id)
            .fetch_one(&mut *tx)
            .await?;

            let open: Decimal = invoice.get("open_amount");
            let gross: Decimal = invoice.get("gross_amount");
            let inv_ccy: String = invoice.get("currency");
            let available: Decimal = bank_tx.get("available_amount");
            let tx_ccy: String = bank_tx.get("currency");
            if inv_ccy != tx_ccy {
                return Err(PersistenceError::FxMismatch {
                    bank_currency: tx_ccy,
                    invoice_currency: inv_ccy,
                });
            }
            reject_bank_settlement_on_credit_note(gross)?;
            if available <= Decimal::ZERO || open <= Decimal::ZERO {
                return Err(PersistenceError::Conflict);
            }
            let max_allocate = if available < open { available } else { open };
            let allocate = match allocate_amount {
                Some(requested) => {
                    if requested <= Decimal::ZERO {
                        return Err(PersistenceError::InvalidRequest(
                            "confirm amount must be positive".into(),
                        ));
                    }
                    if requested > max_allocate {
                        return Err(PersistenceError::InvalidRequest(
                            "confirm amount exceeds min(available, open)".into(),
                        ));
                    }
                    requested
                }
                None => max_allocate,
            };

            sqlx::query(
                "insert into settlement_events
                    (organization_id, invoice_id, kind, amount, currency, occurred_at,
                     note, idempotency_key, bank_transaction_id)
                 values ($1, $2, 'allocation', $3, $4, now(), $5, $6, $7)",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .bind(allocate)
            .bind(&inv_ccy)
            .bind(reason)
            .bind(format!("confirm:{idempotency_key}"))
            .bind(bank_tx_id)
            .execute(&mut *tx)
            .await?;

            let new_open = open - allocate;
            let payment_state = payment_state_for(new_open, gross);
            sqlx::query(
                "update invoices
                 set open_amount = $3, payment_state = $4
                 where organization_id = $1 and id = $2",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .bind(new_open)
            .bind(payment_state_str(payment_state))
            .execute(&mut *tx)
            .await?;

            sqlx::query(
                "update bank_transactions
                 set available_amount = available_amount - $3
                 where organization_id = $1 and id = $2",
            )
            .bind(organization_id)
            .bind(bank_tx_id)
            .bind(allocate)
            .execute(&mut *tx)
            .await?;
        }

        // resource_version bump + change_log tombstone come from DB triggers.
        let updated = sqlx::query(
            "update reconciliation_suggestions
             set status = $3
             where organization_id = $1 and id = $2
             returning resource_version",
        )
        .bind(organization_id)
        .bind(suggestion_id)
        .bind(new_status)
        .fetch_one(&mut *tx)
        .await?;
        let new_version: i64 = updated.get("resource_version");

        let body = json!({
            "suggestionID": suggestion_id.to_string(),
            "status": new_status,
            "resourceVersion": new_version.to_string(),
        });
        sqlx::query(
            "insert into reconciliation_commands
                (organization_id, idempotency_key, suggestion_id, action,
                 expected_resource_version, result_status, result_body)
             values ($1, $2, $3, $4, $5, 200, $6)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(suggestion_id)
        .bind(action)
        .bind(expected_resource_version)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        notifications::enqueue_in_tx(
            &mut tx,
            organization_id,
            "reconciliation",
            &format!("suggestion:{suggestion_id}"),
            json!({
                "suggestionID": suggestion_id.to_string(),
                "status": new_status,
            }),
        )
        .await?;

        let result = ReviewResult {
            suggestion_id,
            status: new_status.into(),
            resource_version: new_version,
            replayed: false,
        };
        let audit_action = if action == "confirm" {
            audit::action::SETTLEMENT_CONFIRM
        } else {
            audit::action::SETTLEMENT_REJECT
        };
        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit_action,
            "suggestion",
            &suggestion_id.to_string(),
            json!({
                "status": result.status,
                "resourceVersion": result.resource_version.to_string(),
            }),
        )
        .await?;

        tx.commit().await?;
        Ok(result)
    }
}

fn payment_state_for(open: Decimal, gross: Decimal) -> PaymentState {
    // Credit / FA(3) correction differentials use signed gross (< 0). Open
    // starts ≈ gross; settlements must not treat that as overpayment.
    if gross < Decimal::ZERO {
        if open > Decimal::ZERO {
            PaymentState::Overpaid
        } else if open == Decimal::ZERO {
            PaymentState::Paid
        } else if open > gross {
            PaymentState::PartiallyPaid
        } else {
            PaymentState::Unpaid
        }
    } else if open <= Decimal::ZERO {
        if open < Decimal::ZERO {
            PaymentState::Overpaid
        } else {
            PaymentState::Paid
        }
    } else if open < gross {
        PaymentState::PartiallyPaid
    } else {
        PaymentState::Unpaid
    }
}

fn canonical_decimal(value: Decimal) -> String {
    value.normalize().to_string()
}

/// Remaining settleable exposure magnitude (toward open == 0).
fn open_exposure(open: Decimal, gross: Decimal) -> Decimal {
    if gross < Decimal::ZERO {
        if open < Decimal::ZERO {
            -open
        } else {
            Decimal::ZERO
        }
    } else if open > Decimal::ZERO {
        open
    } else {
        Decimal::ZERO
    }
}

/// Apply a positive settlement amount toward zero open.
/// Credit notes (gross < 0): open increases toward/past zero.
/// Receivables (gross >= 0): open decreases toward/past zero.
/// Excess requires allow_overpayment (§18.2).
fn apply_against_open(
    open: Decimal,
    amount: Decimal,
    allow_overpayment: bool,
    gross: Decimal,
) -> Result<(Decimal, Decimal)> {
    let exposure = open_exposure(open, gross);
    let excess = if amount > exposure {
        if !allow_overpayment {
            return Err(PersistenceError::InvalidRequest(
                "amount exceeds invoice open amount; set allowOverpayment to confirm overpayment"
                    .into(),
            ));
        }
        amount - exposure
    } else {
        Decimal::ZERO
    };
    let new_open = if gross < Decimal::ZERO {
        open + amount
    } else {
        open - amount
    };
    Ok((new_open, excess))
}

/// Restore open after reversing a settlement applied with [`apply_against_open`].
fn restore_open_after_reversal(open: Decimal, amount: Decimal, gross: Decimal) -> Decimal {
    if gross < Decimal::ZERO {
        open - amount
    } else {
        open + amount
    }
}

fn reject_bank_settlement_on_credit_note(gross: Decimal) -> Result<()> {
    if gross < Decimal::ZERO {
        Err(PersistenceError::InvalidRequest(
            "credit notes cannot be settled against bank credits; use manual settlement".into(),
        ))
    } else {
        Ok(())
    }
}

fn payment_state_str(state: PaymentState) -> &'static str {
    match state {
        PaymentState::Unverified => "unverified",
        PaymentState::Unpaid => "unpaid",
        PaymentState::PartiallyPaid => "partiallyPaid",
        PaymentState::Paid => "paid",
        PaymentState::Overpaid => "overpaid",
    }
}

#[derive(Debug, Clone)]
pub struct ManualSettlementResult {
    pub settlement_event_id: Uuid,
    pub invoice_id: Uuid,
    pub amount: Decimal,
    pub currency: String,
    pub method: String,
    pub payment_state: String,
    pub open_amount: Decimal,
    pub excess_amount: Decimal,
    pub resource_version: i64,
    pub replayed: bool,
}

impl Db {
    /// Record a manual settlement against an invoice.
    ///
    /// Uses `Idempotency-Key` via `settlement_events.idempotency_key` and
    /// `expected_resource_version` against `invoices.resource_version`.
    #[allow(clippy::too_many_arguments)]
    pub async fn record_manual_settlement(
        &self,
        organization_id: Uuid,
        invoice_id: Uuid,
        amount: Decimal,
        currency: &str,
        method: &str,
        note: Option<&str>,
        idempotency_key: &str,
        expected_resource_version: i64,
        actor_user_id: Option<Uuid>,
        allow_overpayment: bool,
    ) -> Result<ManualSettlementResult> {
        if amount <= Decimal::ZERO {
            return Err(PersistenceError::InvalidRequest(
                "amount must be positive".into(),
            ));
        }
        if !matches!(method, "cash" | "card" | "compensation" | "other") {
            return Err(PersistenceError::InvalidRequest(
                "method must be cash|card|compensation|other".into(),
            ));
        }

        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = invoice_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "settlement.manual",
                resource_type: "invoice",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "allowOverpayment": allow_overpayment,
                    "amount": canonical_decimal(amount),
                    "currency": currency,
                    "expectedResourceVersion": expected_resource_version,
                    "method": method,
                    "note": note,
                }),
            },
        )
        .await?;

        let prior = sqlx::query(
            "select idempotency_result_body
             from settlement_events
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Option<Value> = row.get("idempotency_result_body");
            let body = body.ok_or(PersistenceError::Conflict)?;
            tx.commit().await?;
            return manual_result_from_body(&body, true);
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let invoice = sqlx::query(
            "select open_amount, currency, payment_state, gross_amount, resource_version
             from invoices
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let current_version: i64 = invoice.get("resource_version");
        if current_version != expected_resource_version {
            return Err(PersistenceError::Conflict);
        }

        let inv_currency: String = invoice.get("currency");
        if inv_currency != currency {
            return Err(PersistenceError::InvalidRequest(
                "currency must match invoice currency".into(),
            ));
        }

        let open: Decimal = invoice.get("open_amount");
        let gross: Decimal = invoice.get("gross_amount");
        let (new_open, excess) = apply_against_open(open, amount, allow_overpayment, gross)?;
        let method_note = match (method, note) {
            ("other", Some(n)) if !n.is_empty() => format!("other: {n}"),
            ("other", _) => "other".into(),
            (_, Some(n)) if !n.is_empty() => format!("{method}: {n}"),
            (_, _) => method.to_string(),
        };

        let event_id: Uuid = sqlx::query_scalar(
            "insert into settlement_events
                (organization_id, invoice_id, kind, amount, currency, occurred_at,
                 note, idempotency_key, excess_amount)
             values ($1, $2, 'manual', $3, $4, now(), $5, $6, $7)
             returning id",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(amount)
        .bind(&inv_currency)
        .bind(&method_note)
        .bind(idempotency_key)
        .bind(excess)
        .fetch_one(&mut *tx)
        .await?;

        let payment_state = payment_state_for(new_open, gross);
        let payment_state_wire = payment_state_str(payment_state);

        let updated = sqlx::query(
            "update invoices
             set open_amount = $3, payment_state = $4
             where organization_id = $1 and id = $2
             returning resource_version",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(new_open)
        .bind(payment_state_wire)
        .fetch_one(&mut *tx)
        .await?;
        let new_version: i64 = updated.get("resource_version");

        let result = ManualSettlementResult {
            settlement_event_id: event_id,
            invoice_id,
            amount,
            currency: inv_currency,
            method: method.to_string(),
            payment_state: payment_state_wire.into(),
            open_amount: new_open,
            excess_amount: excess,
            resource_version: new_version,
            replayed: false,
        };
        sqlx::query(
            "update settlement_events
             set idempotency_result_body = $3
             where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(event_id)
        .bind(result.to_json())
        .execute(&mut *tx)
        .await?;
        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::SETTLEMENT_MANUAL,
            "invoice",
            &result.invoice_id.to_string(),
            json!({
                "settlementEventID": result.settlement_event_id.to_string(),
                "method": result.method,
                "amount": {
                    "amount": result.amount.to_string(),
                    "currency": result.currency,
                },
                "resourceVersion": result.resource_version.to_string(),
            }),
        )
        .await?;
        tx.commit().await?;
        Ok(result)
    }
}

impl ManualSettlementResult {
    pub fn to_json(&self) -> Value {
        json!({
            "settlementEventID": self.settlement_event_id.to_string(),
            "invoiceID": self.invoice_id.to_string(),
            "amount": {
                "amount": self.amount.to_string(),
                "currency": self.currency,
            },
            "method": self.method,
            "paymentState": self.payment_state,
            "openAmount": {
                "amount": money_amount_str(self.open_amount),
                "currency": self.currency,
            },
            "excessAmount": {
                "amount": money_amount_str(self.excess_amount),
                "currency": self.currency,
            },
            "resourceVersion": self.resource_version.to_string(),
        })
    }
}

#[derive(Debug, Clone)]
pub struct SettlementReversalResult {
    pub settlement_event_id: Uuid,
    pub reverses_event_id: Uuid,
    pub invoice_id: Uuid,
    pub amount: Decimal,
    pub currency: String,
    pub payment_state: String,
    pub open_amount: Decimal,
    pub resource_version: i64,
    pub replayed: bool,
}

impl Db {
    /// Append-only reverse of an allocation or manual settlement.
    ///
    /// Restores invoice `open_amount` / `payment_state` and, for bank
    /// allocations, the transaction's `available_amount`. Uses
    /// `Idempotency-Key` and invoice `expected_resource_version`.
    #[allow(clippy::too_many_arguments)]
    pub async fn reverse_settlement(
        &self,
        organization_id: Uuid,
        settlement_event_id: Uuid,
        reason: &str,
        idempotency_key: &str,
        expected_resource_version: i64,
        actor_user_id: Option<Uuid>,
    ) -> Result<SettlementReversalResult> {
        let reason = reason.trim();
        if reason.is_empty() {
            return Err(PersistenceError::InvalidRequest(
                "reason is required".into(),
            ));
        }

        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = settlement_event_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "settlement.reverse",
                resource_type: "settlement",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "expectedResourceVersion": expected_resource_version,
                    "reason": reason,
                }),
            },
        )
        .await?;

        let prior = sqlx::query(
            "select idempotency_result_body
             from settlement_events
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Option<Value> = row.get("idempotency_result_body");
            let body = body.ok_or(PersistenceError::Conflict)?;
            tx.commit().await?;
            return reversal_result_from_body(&body, true);
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let original = sqlx::query(
            "select id, invoice_id, kind, amount, currency, bank_transaction_id
             from settlement_events
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(settlement_event_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let kind: String = original.get("kind");
        if kind != "allocation" && kind != "manual" {
            return Err(PersistenceError::InvalidRequest(
                "only allocation or manual settlements can be reversed".into(),
            ));
        }

        let already = sqlx::query_scalar::<_, bool>(
            "select exists(
                 select 1 from settlement_events
                 where organization_id = $1
                   and kind = 'reversal'
                   and reverses_event_id = $2
             )",
        )
        .bind(organization_id)
        .bind(settlement_event_id)
        .fetch_one(&mut *tx)
        .await?;
        if already {
            return Err(PersistenceError::Conflict);
        }

        let invoice_id: Uuid = original.get("invoice_id");
        let amount: Decimal = original.get("amount");
        let currency: String = original.get("currency");
        let bank_tx_id: Option<Uuid> = original.get("bank_transaction_id");

        let invoice = sqlx::query(
            "select open_amount, gross_amount, resource_version
             from invoices
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let current_version: i64 = invoice.get("resource_version");
        if current_version != expected_resource_version {
            return Err(PersistenceError::Conflict);
        }

        let event_id: Uuid = sqlx::query_scalar(
            "insert into settlement_events
                (organization_id, invoice_id, kind, amount, currency, occurred_at,
                 note, idempotency_key, bank_transaction_id, reverses_event_id)
             values ($1, $2, 'reversal', $3, $4, now(), $5, $6, $7, $8)
             returning id",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(amount)
        .bind(&currency)
        .bind(reason)
        .bind(idempotency_key)
        .bind(bank_tx_id)
        .bind(settlement_event_id)
        .fetch_one(&mut *tx)
        .await?;

        let open: Decimal = invoice.get("open_amount");
        let gross: Decimal = invoice.get("gross_amount");
        let new_open = restore_open_after_reversal(open, amount, gross);
        let payment_state = payment_state_for(new_open, gross);
        let payment_state_wire = payment_state_str(payment_state);

        let updated = sqlx::query(
            "update invoices
             set open_amount = $3, payment_state = $4
             where organization_id = $1 and id = $2
             returning resource_version",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(new_open)
        .bind(payment_state_wire)
        .fetch_one(&mut *tx)
        .await?;
        let new_version: i64 = updated.get("resource_version");

        if let Some(bank_tx_id) = bank_tx_id {
            sqlx::query(
                "update bank_transactions
                 set available_amount = available_amount + $3
                 where organization_id = $1 and id = $2",
            )
            .bind(organization_id)
            .bind(bank_tx_id)
            .bind(amount)
            .execute(&mut *tx)
            .await?;
        }

        let result = SettlementReversalResult {
            settlement_event_id: event_id,
            reverses_event_id: settlement_event_id,
            invoice_id,
            amount,
            currency,
            payment_state: payment_state_wire.into(),
            open_amount: new_open,
            resource_version: new_version,
            replayed: false,
        };
        sqlx::query(
            "update settlement_events
             set idempotency_result_body = $3
             where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(event_id)
        .bind(result.to_json())
        .execute(&mut *tx)
        .await?;
        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::SETTLEMENT_REVERSE,
            "settlement",
            &result.settlement_event_id.to_string(),
            json!({
                "reversesEventID": result.reverses_event_id.to_string(),
                "invoiceID": result.invoice_id.to_string(),
                "reason": reason,
                "amount": {
                    "amount": result.amount.to_string(),
                    "currency": result.currency,
                },
                "resourceVersion": result.resource_version.to_string(),
            }),
        )
        .await?;
        tx.commit().await?;
        Ok(result)
    }
}

impl SettlementReversalResult {
    pub fn to_json(&self) -> Value {
        json!({
            "settlementEventID": self.settlement_event_id.to_string(),
            "reversesEventID": self.reverses_event_id.to_string(),
            "invoiceID": self.invoice_id.to_string(),
            "amount": {
                "amount": self.amount.to_string(),
                "currency": self.currency,
            },
            "paymentState": self.payment_state,
            "openAmount": {
                "amount": self.open_amount.to_string(),
                "currency": self.currency,
            },
            "resourceVersion": self.resource_version.to_string(),
        })
    }
}

/// One invoice line in a one-to-many bank allocation batch.
#[derive(Debug, Clone)]
pub struct AllocationLineInput {
    pub invoice_id: Uuid,
    pub amount: Decimal,
    pub currency: String,
    pub expected_resource_version: i64,
    pub allow_overpayment: bool,
}

#[derive(Debug, Clone)]
pub struct AllocationLineResult {
    pub settlement_event_id: Uuid,
    pub invoice_id: Uuid,
    pub amount: Decimal,
    pub payment_state: String,
    pub open_amount: Decimal,
    pub excess_amount: Decimal,
    pub resource_version: i64,
}

#[derive(Debug, Clone)]
pub struct SplitAllocationResult {
    pub bank_transaction_id: Uuid,
    pub currency: String,
    pub allocated_total: Decimal,
    pub available_amount: Decimal,
    pub bank_resource_version: i64,
    pub lines: Vec<AllocationLineResult>,
    pub replayed: bool,
}

impl SplitAllocationResult {
    pub fn to_json(&self) -> Value {
        json!({
            "bankTransactionID": self.bank_transaction_id.to_string(),
            "allocatedTotal": {
                "amount": money_amount_str(self.allocated_total),
                "currency": self.currency,
            },
            "availableAmount": {
                "amount": money_amount_str(self.available_amount),
                "currency": self.currency,
            },
            "bankTransactionResourceVersion": self.bank_resource_version.to_string(),
            "lines": self.lines.iter().map(|line| json!({
                "settlementEventID": line.settlement_event_id.to_string(),
                "invoiceID": line.invoice_id.to_string(),
                "amount": {
                    "amount": money_amount_str(line.amount),
                    "currency": self.currency,
                },
                "paymentState": line.payment_state,
                "openAmount": {
                    "amount": money_amount_str(line.open_amount),
                    "currency": self.currency,
                },
                "excessAmount": {
                    "amount": money_amount_str(line.excess_amount),
                    "currency": self.currency,
                },
                "resourceVersion": line.resource_version.to_string(),
            })).collect::<Vec<_>>(),
        })
    }
}

impl Db {
    /// One-to-many bank→invoice allocations. Line amounts must sum to at most
    /// the transaction's `available_amount` (conservation). Under-allocation
    /// leaves unmatched remainder on the bank (§18.2 overpayment). Rejects
    /// total > available and any line > invoice open.
    #[allow(clippy::too_many_arguments)]
    pub async fn record_split_allocations(
        &self,
        organization_id: Uuid,
        bank_transaction_id: Uuid,
        lines: &[AllocationLineInput],
        note: Option<&str>,
        idempotency_key: &str,
        expected_bank_resource_version: i64,
        actor_user_id: Option<Uuid>,
    ) -> Result<SplitAllocationResult> {
        if lines.len() < 2 {
            return Err(PersistenceError::InvalidRequest(
                "at least two allocation lines required for one-to-many".into(),
            ));
        }
        let mut seen = std::collections::HashSet::new();
        for line in lines {
            if line.amount <= Decimal::ZERO {
                return Err(PersistenceError::InvalidRequest(
                    "each line amount must be positive".into(),
                ));
            }
            if !seen.insert(line.invoice_id) {
                return Err(PersistenceError::InvalidRequest(
                    "duplicate invoiceID in allocation lines".into(),
                ));
            }
        }
        let total: Decimal = lines.iter().map(|l| l.amount).sum();
        let note = note.map(str::trim).filter(|s| !s.is_empty());

        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = bank_transaction_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "settlement.allocate.split",
                resource_type: "bankTransaction",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "expectedBankTransactionResourceVersion":
                        expected_bank_resource_version,
                    "lines": lines.iter().map(|line| json!({
                        "allowOverpayment": line.allow_overpayment,
                        "amount": canonical_decimal(line.amount),
                        "currency": line.currency,
                        "expectedResourceVersion": line.expected_resource_version,
                        "invoiceID": line.invoice_id.to_string(),
                    })).collect::<Vec<_>>(),
                    "note": note,
                }),
            },
        )
        .await?;

        let prior = sqlx::query(
            "select result_body from settlement_allocation_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Value = row.get("result_body");
            tx.commit().await?;
            return split_result_from_body(&body, true);
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let bank_tx = sqlx::query(
            "select amount, currency, available_amount, resource_version
             from bank_transactions
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let bank_version: i64 = bank_tx.get("resource_version");
        if bank_version != expected_bank_resource_version {
            return Err(PersistenceError::Conflict);
        }

        let available: Decimal = bank_tx.get("available_amount");
        let currency: String = bank_tx.get("currency");
        if available <= Decimal::ZERO {
            return Err(PersistenceError::InvalidRequest(
                "bank transaction has no available amount".into(),
            ));
        }
        if total > available {
            return Err(PersistenceError::InvalidRequest(
                "allocation total exceeds bank transaction available amount".into(),
            ));
        }

        let mut line_results = Vec::with_capacity(lines.len());

        for (idx, line) in lines.iter().enumerate() {
            let invoice = sqlx::query(
                "select open_amount, currency, payment_state, gross_amount, resource_version
                 from invoices
                 where organization_id = $1 and id = $2
                 for update",
            )
            .bind(organization_id)
            .bind(line.invoice_id)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or(PersistenceError::NotFound)?;

            let inv_version: i64 = invoice.get("resource_version");
            if inv_version != line.expected_resource_version {
                return Err(PersistenceError::Conflict);
            }
            let inv_currency: String = invoice.get("currency");
            if inv_currency != currency {
                return Err(PersistenceError::FxMismatch {
                    bank_currency: currency.clone(),
                    invoice_currency: inv_currency,
                });
            }
            let open: Decimal = invoice.get("open_amount");
            let gross: Decimal = invoice.get("gross_amount");
            reject_bank_settlement_on_credit_note(gross)?;
            let (new_open, excess) =
                apply_against_open(open, line.amount, line.allow_overpayment, gross)?;

            let line_key = format!("{idempotency_key}:{idx}");
            let event_id: Uuid = sqlx::query_scalar(
                "insert into settlement_events
                    (organization_id, invoice_id, kind, amount, currency, occurred_at,
                     note, idempotency_key, bank_transaction_id, excess_amount)
                 values ($1, $2, 'allocation', $3, $4, now(), $5, $6, $7, $8)
                 returning id",
            )
            .bind(organization_id)
            .bind(line.invoice_id)
            .bind(line.amount)
            .bind(&currency)
            .bind(note)
            .bind(&line_key)
            .bind(bank_transaction_id)
            .bind(excess)
            .fetch_one(&mut *tx)
            .await?;

            let payment_state = payment_state_for(new_open, gross);
            let payment_state_wire = payment_state_str(payment_state);
            let updated = sqlx::query(
                "update invoices
                 set open_amount = $3, payment_state = $4
                 where organization_id = $1 and id = $2
                 returning resource_version",
            )
            .bind(organization_id)
            .bind(line.invoice_id)
            .bind(new_open)
            .bind(payment_state_wire)
            .fetch_one(&mut *tx)
            .await?;

            line_results.push(AllocationLineResult {
                settlement_event_id: event_id,
                invoice_id: line.invoice_id,
                amount: line.amount,
                payment_state: payment_state_wire.into(),
                open_amount: new_open,
                excess_amount: excess,
                resource_version: updated.get("resource_version"),
            });
        }

        let bank_updated = sqlx::query(
            "update bank_transactions
             set available_amount = available_amount - $3
             where organization_id = $1 and id = $2
             returning available_amount, resource_version",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .bind(total)
        .fetch_one(&mut *tx)
        .await?;

        let result = SplitAllocationResult {
            bank_transaction_id,
            currency,
            allocated_total: total,
            available_amount: bank_updated.get("available_amount"),
            bank_resource_version: bank_updated.get("resource_version"),
            lines: line_results,
            replayed: false,
        };
        let body = result.to_json();
        sqlx::query(
            "insert into settlement_allocation_commands
                (organization_id, idempotency_key, kind, bank_transaction_id,
                 result_status, result_body)
             values ($1, $2, 'split', $3, 200, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(bank_transaction_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::SETTLEMENT_ALLOCATE,
            "bankTransaction",
            &result.bank_transaction_id.to_string(),
            json!({
                "kind": "split",
                "allocatedTotal": {
                    "amount": result.allocated_total.to_string(),
                    "currency": result.currency,
                },
                "lineCount": result.lines.len(),
                "bankTransactionResourceVersion": result.bank_resource_version.to_string(),
            }),
        )
        .await?;
        tx.commit().await?;
        Ok(result)
    }

    /// Many-to-one bank→invoice allocations. Each source amount must equal that
    /// bank transaction's `available_amount` (per-tx conservation). Total must
    /// not exceed invoice `open_amount`. Updates invoice open_amount atomically.
    #[allow(clippy::too_many_arguments)]
    pub async fn record_combine_allocations(
        &self,
        organization_id: Uuid,
        invoice_id: Uuid,
        sources: &[CombineSourceInput],
        note: Option<&str>,
        idempotency_key: &str,
        expected_invoice_resource_version: i64,
        actor_user_id: Option<Uuid>,
        allow_overpayment: bool,
    ) -> Result<CombineAllocationResult> {
        if sources.len() < 2 {
            return Err(PersistenceError::InvalidRequest(
                "at least two bank sources required for many-to-one".into(),
            ));
        }
        let mut seen = std::collections::HashSet::new();
        for source in sources {
            if source.amount <= Decimal::ZERO {
                return Err(PersistenceError::InvalidRequest(
                    "each source amount must be positive".into(),
                ));
            }
            if !seen.insert(source.bank_transaction_id) {
                return Err(PersistenceError::InvalidRequest(
                    "duplicate bankTransactionID in sources".into(),
                ));
            }
        }
        let total: Decimal = sources.iter().map(|s| s.amount).sum();
        let note = note.map(str::trim).filter(|s| !s.is_empty());

        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = invoice_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "settlement.allocate.combine",
                resource_type: "invoice",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "allowOverpayment": allow_overpayment,
                    "expectedInvoiceResourceVersion":
                        expected_invoice_resource_version,
                    "note": note,
                    "sources": sources.iter().map(|source| json!({
                        "amount": canonical_decimal(source.amount),
                        "bankTransactionID": source.bank_transaction_id.to_string(),
                        "currency": source.currency,
                        "expectedResourceVersion": source.expected_resource_version,
                    })).collect::<Vec<_>>(),
                }),
            },
        )
        .await?;

        let prior = sqlx::query(
            "select result_body from settlement_allocation_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Value = row.get("result_body");
            tx.commit().await?;
            return combine_result_from_body(&body, true);
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let invoice = sqlx::query(
            "select open_amount, currency, payment_state, gross_amount, resource_version
             from invoices
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let inv_version: i64 = invoice.get("resource_version");
        if inv_version != expected_invoice_resource_version {
            return Err(PersistenceError::Conflict);
        }
        let currency: String = invoice.get("currency");
        let open: Decimal = invoice.get("open_amount");
        let gross: Decimal = invoice.get("gross_amount");
        reject_bank_settlement_on_credit_note(gross)?;
        let (new_open, excess_total) = apply_against_open(open, total, allow_overpayment, gross)?;

        let mut source_results = Vec::with_capacity(sources.len());
        let last_idx = sources.len() - 1;

        for (idx, source) in sources.iter().enumerate() {
            let bank_tx = sqlx::query(
                "select amount, currency, available_amount, resource_version
                 from bank_transactions
                 where organization_id = $1 and id = $2
                 for update",
            )
            .bind(organization_id)
            .bind(source.bank_transaction_id)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or(PersistenceError::NotFound)?;

            let bank_version: i64 = bank_tx.get("resource_version");
            if bank_version != source.expected_resource_version {
                return Err(PersistenceError::Conflict);
            }
            let bank_currency: String = bank_tx.get("currency");
            if bank_currency != currency {
                return Err(PersistenceError::FxMismatch {
                    bank_currency,
                    invoice_currency: currency.clone(),
                });
            }
            let available: Decimal = bank_tx.get("available_amount");
            if available <= Decimal::ZERO {
                return Err(PersistenceError::InvalidRequest(
                    "bank transaction has no available amount".into(),
                ));
            }
            // Conservation: each selected unmatched tx is fully consumed.
            if source.amount != available {
                return Err(PersistenceError::InvalidRequest(
                    "source amount must equal bank transaction available amount".into(),
                ));
            }

            let excess = if idx == last_idx {
                excess_total
            } else {
                Decimal::ZERO
            };
            let line_key = format!("{idempotency_key}:{idx}");
            let event_id: Uuid = sqlx::query_scalar(
                "insert into settlement_events
                    (organization_id, invoice_id, kind, amount, currency, occurred_at,
                     note, idempotency_key, bank_transaction_id, excess_amount)
                 values ($1, $2, 'allocation', $3, $4, now(), $5, $6, $7, $8)
                 returning id",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .bind(source.amount)
            .bind(&currency)
            .bind(note)
            .bind(&line_key)
            .bind(source.bank_transaction_id)
            .bind(excess)
            .fetch_one(&mut *tx)
            .await?;

            let bank_updated = sqlx::query(
                "update bank_transactions
                 set available_amount = available_amount - $3
                 where organization_id = $1 and id = $2
                 returning available_amount, resource_version",
            )
            .bind(organization_id)
            .bind(source.bank_transaction_id)
            .bind(source.amount)
            .fetch_one(&mut *tx)
            .await?;

            source_results.push(CombineSourceResult {
                settlement_event_id: event_id,
                bank_transaction_id: source.bank_transaction_id,
                amount: source.amount,
                available_amount: bank_updated.get("available_amount"),
                resource_version: bank_updated.get("resource_version"),
            });
        }

        let payment_state = payment_state_for(new_open, gross);
        let payment_state_wire = payment_state_str(payment_state);
        let inv_updated = sqlx::query(
            "update invoices
             set open_amount = $3, payment_state = $4
             where organization_id = $1 and id = $2
             returning resource_version",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(new_open)
        .bind(payment_state_wire)
        .fetch_one(&mut *tx)
        .await?;

        let result = CombineAllocationResult {
            invoice_id,
            currency,
            allocated_total: total,
            open_amount: new_open,
            excess_amount: excess_total,
            payment_state: payment_state_wire.into(),
            resource_version: inv_updated.get("resource_version"),
            sources: source_results,
            replayed: false,
        };
        let body = result.to_json();
        sqlx::query(
            "insert into settlement_allocation_commands
                (organization_id, idempotency_key, kind, invoice_id,
                 result_status, result_body)
             values ($1, $2, 'combine', $3, 200, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(invoice_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::SETTLEMENT_ALLOCATE,
            "invoice",
            &result.invoice_id.to_string(),
            json!({
                "kind": "combine",
                "allocatedTotal": {
                    "amount": result.allocated_total.to_string(),
                    "currency": result.currency,
                },
                "excessAmount": {
                    "amount": result.excess_amount.to_string(),
                    "currency": result.currency,
                },
                "sourceCount": result.sources.len(),
                "resourceVersion": result.resource_version.to_string(),
            }),
        )
        .await?;
        tx.commit().await?;
        Ok(result)
    }
}

/// One bank source in a many-to-one allocation batch.
#[derive(Debug, Clone)]
pub struct CombineSourceInput {
    pub bank_transaction_id: Uuid,
    pub amount: Decimal,
    pub currency: String,
    pub expected_resource_version: i64,
}

#[derive(Debug, Clone)]
pub struct CombineSourceResult {
    pub settlement_event_id: Uuid,
    pub bank_transaction_id: Uuid,
    pub amount: Decimal,
    pub available_amount: Decimal,
    pub resource_version: i64,
}

#[derive(Debug, Clone)]
pub struct CombineAllocationResult {
    pub invoice_id: Uuid,
    pub currency: String,
    pub allocated_total: Decimal,
    pub open_amount: Decimal,
    pub excess_amount: Decimal,
    pub payment_state: String,
    pub resource_version: i64,
    pub sources: Vec<CombineSourceResult>,
    pub replayed: bool,
}

impl CombineAllocationResult {
    pub fn to_json(&self) -> Value {
        json!({
            "invoiceID": self.invoice_id.to_string(),
            "allocatedTotal": {
                "amount": money_amount_str(self.allocated_total),
                "currency": self.currency,
            },
            "openAmount": {
                "amount": money_amount_str(self.open_amount),
                "currency": self.currency,
            },
            "excessAmount": {
                "amount": money_amount_str(self.excess_amount),
                "currency": self.currency,
            },
            "paymentState": self.payment_state,
            "resourceVersion": self.resource_version.to_string(),
            "sources": self.sources.iter().map(|s| json!({
                "settlementEventID": s.settlement_event_id.to_string(),
                "bankTransactionID": s.bank_transaction_id.to_string(),
                "amount": {
                    "amount": money_amount_str(s.amount),
                    "currency": self.currency,
                },
                "availableAmount": {
                    "amount": money_amount_str(s.available_amount),
                    "currency": self.currency,
                },
                "resourceVersion": s.resource_version.to_string(),
            })).collect::<Vec<_>>(),
        })
    }
}

fn replay_string(body: &Value, pointer: &str) -> Result<String> {
    body.pointer(pointer)
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or_else(|| PersistenceError::InvalidRequest("corrupt replay body".into()))
}

fn replay_uuid(body: &Value, pointer: &str) -> Result<Uuid> {
    Uuid::parse_str(&replay_string(body, pointer)?)
        .map_err(|_| PersistenceError::InvalidRequest("corrupt replay body".into()))
}

fn replay_decimal(body: &Value, pointer: &str) -> Result<Decimal> {
    replay_string(body, pointer)?
        .parse()
        .map_err(|_| PersistenceError::InvalidRequest("corrupt replay body".into()))
}

fn replay_version(body: &Value) -> Result<i64> {
    replay_string(body, "/resourceVersion")?
        .parse()
        .map_err(|_| PersistenceError::InvalidRequest("corrupt replay body".into()))
}

fn manual_result_from_body(body: &Value, replayed: bool) -> Result<ManualSettlementResult> {
    Ok(ManualSettlementResult {
        settlement_event_id: replay_uuid(body, "/settlementEventID")?,
        invoice_id: replay_uuid(body, "/invoiceID")?,
        amount: replay_decimal(body, "/amount/amount")?,
        currency: replay_string(body, "/amount/currency")?,
        method: replay_string(body, "/method")?,
        payment_state: replay_string(body, "/paymentState")?,
        open_amount: replay_decimal(body, "/openAmount/amount")?,
        excess_amount: replay_decimal(body, "/excessAmount/amount")?,
        resource_version: replay_version(body)?,
        replayed,
    })
}

fn reversal_result_from_body(body: &Value, replayed: bool) -> Result<SettlementReversalResult> {
    Ok(SettlementReversalResult {
        settlement_event_id: replay_uuid(body, "/settlementEventID")?,
        reverses_event_id: replay_uuid(body, "/reversesEventID")?,
        invoice_id: replay_uuid(body, "/invoiceID")?,
        amount: replay_decimal(body, "/amount/amount")?,
        currency: replay_string(body, "/amount/currency")?,
        payment_state: replay_string(body, "/paymentState")?,
        open_amount: replay_decimal(body, "/openAmount/amount")?,
        resource_version: replay_version(body)?,
        replayed,
    })
}

fn split_result_from_body(body: &Value, replayed: bool) -> Result<SplitAllocationResult> {
    let bank_transaction_id = Uuid::parse_str(
        body["bankTransactionID"]
            .as_str()
            .ok_or_else(|| PersistenceError::InvalidRequest("corrupt replay body".into()))?,
    )
    .map_err(|_| PersistenceError::InvalidRequest("corrupt replay body".into()))?;
    let currency = body["allocatedTotal"]["currency"]
        .as_str()
        .unwrap_or("PLN")
        .to_string();
    let allocated_total: Decimal = body["allocatedTotal"]["amount"]
        .as_str()
        .unwrap_or("0")
        .parse()
        .unwrap_or(Decimal::ZERO);
    let available_amount: Decimal = body["availableAmount"]["amount"]
        .as_str()
        .unwrap_or("0")
        .parse()
        .unwrap_or(Decimal::ZERO);
    let bank_resource_version: i64 = body["bankTransactionResourceVersion"]
        .as_str()
        .and_then(|s| s.parse().ok())
        .unwrap_or(1);
    let lines = body["lines"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|line| {
            Some(AllocationLineResult {
                settlement_event_id: Uuid::parse_str(line["settlementEventID"].as_str()?).ok()?,
                invoice_id: Uuid::parse_str(line["invoiceID"].as_str()?).ok()?,
                amount: line["amount"]["amount"].as_str()?.parse().ok()?,
                payment_state: line["paymentState"].as_str()?.into(),
                open_amount: line["openAmount"]["amount"].as_str()?.parse().ok()?,
                excess_amount: line["excessAmount"]["amount"]
                    .as_str()
                    .unwrap_or("0")
                    .parse()
                    .ok()?,
                resource_version: line["resourceVersion"].as_str()?.parse().ok()?,
            })
        })
        .collect();
    Ok(SplitAllocationResult {
        bank_transaction_id,
        currency,
        allocated_total,
        available_amount,
        bank_resource_version,
        lines,
        replayed,
    })
}

fn combine_result_from_body(body: &Value, replayed: bool) -> Result<CombineAllocationResult> {
    let invoice_id = Uuid::parse_str(
        body["invoiceID"]
            .as_str()
            .ok_or_else(|| PersistenceError::InvalidRequest("corrupt replay body".into()))?,
    )
    .map_err(|_| PersistenceError::InvalidRequest("corrupt replay body".into()))?;
    let currency = body["allocatedTotal"]["currency"]
        .as_str()
        .unwrap_or("PLN")
        .to_string();
    let allocated_total: Decimal = body["allocatedTotal"]["amount"]
        .as_str()
        .unwrap_or("0")
        .parse()
        .unwrap_or(Decimal::ZERO);
    let open_amount: Decimal = body["openAmount"]["amount"]
        .as_str()
        .unwrap_or("0")
        .parse()
        .unwrap_or(Decimal::ZERO);
    let excess_amount: Decimal = body["excessAmount"]["amount"]
        .as_str()
        .unwrap_or("0")
        .parse()
        .unwrap_or(Decimal::ZERO);
    let payment_state = body["paymentState"]
        .as_str()
        .unwrap_or("unpaid")
        .to_string();
    let resource_version: i64 = body["resourceVersion"]
        .as_str()
        .and_then(|s| s.parse().ok())
        .unwrap_or(1);
    let sources = body["sources"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|s| {
            Some(CombineSourceResult {
                settlement_event_id: Uuid::parse_str(s["settlementEventID"].as_str()?).ok()?,
                bank_transaction_id: Uuid::parse_str(s["bankTransactionID"].as_str()?).ok()?,
                amount: s["amount"]["amount"].as_str()?.parse().ok()?,
                available_amount: s["availableAmount"]["amount"].as_str()?.parse().ok()?,
                resource_version: s["resourceVersion"].as_str()?.parse().ok()?,
            })
        })
        .collect();
    Ok(CombineAllocationResult {
        invoice_id,
        currency,
        allocated_total,
        open_amount,
        excess_amount,
        payment_state,
        resource_version,
        sources,
        replayed,
    })
}

/// Exact decimal string with scale 2 (e.g. "0.00"). Never a float.
fn money_amount_str(amount: Decimal) -> String {
    let mut scaled = amount.round_dp(2);
    scaled.rescale(2);
    scaled.to_string()
}

#[cfg(test)]
mod credit_note_settlement_tests {
    use super::*;
    use rust_decimal::Decimal;

    fn d(cents: i64) -> Decimal {
        Decimal::new(cents, 2)
    }

    #[test]
    fn credit_note_apply_moves_open_toward_zero_without_double_count() {
        let gross = d(-2000);
        let open = d(-2000);
        let (partial, excess) = apply_against_open(open, d(500), false, gross).unwrap();
        assert_eq!(partial, d(-1500));
        assert_eq!(excess, Decimal::ZERO);
        assert_eq!(
            payment_state_for(partial, gross),
            PaymentState::PartiallyPaid
        );

        let (paid, excess) = apply_against_open(partial, d(1500), false, gross).unwrap();
        assert_eq!(paid, Decimal::ZERO);
        assert_eq!(excess, Decimal::ZERO);
        assert_eq!(payment_state_for(paid, gross), PaymentState::Paid);

        let restored = restore_open_after_reversal(paid, d(1500), gross);
        assert_eq!(restored, d(-1500));
        assert_eq!(
            payment_state_for(restored, gross),
            PaymentState::PartiallyPaid
        );
    }

    #[test]
    fn credit_note_overpayment_requires_consent_and_marks_overpaid() {
        let gross = d(-2000);
        let open = d(-2000);
        assert!(apply_against_open(open, d(2500), false, gross).is_err());
        let (over, excess) = apply_against_open(open, d(2500), true, gross).unwrap();
        assert_eq!(over, d(500));
        assert_eq!(excess, d(500));
        assert_eq!(payment_state_for(over, gross), PaymentState::Overpaid);
    }

    #[test]
    fn bank_settlement_rejects_credit_notes() {
        assert!(reject_bank_settlement_on_credit_note(d(-2000)).is_err());
        assert!(reject_bank_settlement_on_credit_note(d(10000)).is_ok());
    }

    #[test]
    fn receivable_apply_unchanged() {
        let gross = d(10000);
        let (open, excess) = apply_against_open(d(10000), d(3000), false, gross).unwrap();
        assert_eq!(open, d(7000));
        assert_eq!(excess, Decimal::ZERO);
        assert_eq!(payment_state_for(open, gross), PaymentState::PartiallyPaid);
        assert_eq!(restore_open_after_reversal(open, d(3000), gross), d(10000));
    }
}
