//! Bank import persistence: quarantine → parse → commit with idempotency.

use chrono::NaiveDate;
use ksefolio_bank_import::{
    transaction_fingerprint, Camt053Parser, CsvColumnMap, CsvProfileParser, DetectionScore,
    ImportProfile, Mt940Parser, ParsedStatement, FINGERPRINT_VERSION,
};
use ksefolio_bank_import::{BankStatementParser, ImportError};
use ksefolio_domain::{CurrencyCode, Money};
use ksefolio_job_runner::JOB_RECONCILE_ORG;
use ksefolio_object_storage::{open_from_env, ImmutableObjectStore, ObjectRef};
use ksefolio_reconciliation::{
    InvoiceCandidate, ReconciliationEngine, ReconciliationInput, ENGINE_VERSION,
};
use rust_decimal::Decimal;
use serde_json::{json, Value};
use sqlx::Row;
use std::sync::Arc;
use uuid::Uuid;

use crate::financial_idempotency::{self, BindingState, FinancialCommand};
use crate::{audit, notifications};
use crate::{Db, PersistenceError, Result};

#[derive(Debug, Clone)]
pub struct BankImportResult {
    pub id: Uuid,
    pub status: String,
    pub format_id: String,
    pub source_sha256: String,
    pub transaction_count: i32,
    pub resource_version: i64,
    pub duplicated: bool,
}

impl Db {
    /// Content-addressed object store: S3 when `KSEFOLIO_S3_ENDPOINT` is set, else local FS.
    pub fn object_store(&self) -> Result<Arc<dyn ImmutableObjectStore>> {
        open_from_env().map_err(|e| PersistenceError::InvalidRequest(e.to_string()))
    }

    pub async fn create_bank_import(
        &self,
        organization_id: Uuid,
        idempotency_key: &str,
        format_hint: Option<&str>,
        content: &[u8],
        csv_profile_json: Option<&str>,
    ) -> Result<BankImportResult> {
        self.create_bank_import_with_actor(
            organization_id,
            idempotency_key,
            format_hint,
            None,
            content,
            csv_profile_json,
            None,
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn create_bank_import_with_actor(
        &self,
        organization_id: Uuid,
        idempotency_key: &str,
        format_hint: Option<&str>,
        profile_id: Option<&str>,
        content: &[u8],
        csv_profile_json: Option<&str>,
        actor_user_id: Option<Uuid>,
    ) -> Result<BankImportResult> {
        let mut tx = self.org_tx(organization_id).await?;
        let source_sha256 = financial_idempotency::sha256_hex(content);
        let resource_identity = format!("sha256:{source_sha256}");
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "bankImport.create",
                resource_type: "bankImportSource",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({
                    "contentSha256": source_sha256,
                    "csvProfileJson": csv_profile_json,
                    "formatHint": format_hint,
                    "profileID": profile_id,
                }),
            },
        )
        .await?;

        // Replay prior result for the same idempotency key.
        let prior = sqlx::query(
            "select result_body from bank_import_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Value = row.get("result_body");
            return Ok(BankImportResult {
                id: Uuid::parse_str(body["id"].as_str().unwrap_or_default())
                    .map_err(|_| PersistenceError::NotFound)?,
                status: body["status"].as_str().unwrap_or("committed").into(),
                format_id: body["formatId"].as_str().unwrap_or("").into(),
                source_sha256: body["sourceSha256"].as_str().unwrap_or("").into(),
                transaction_count: body["transactionCount"].as_i64().unwrap_or(0) as i32,
                resource_version: body["resourceVersion"]
                    .as_str()
                    .and_then(|s| s.parse().ok())
                    .unwrap_or(1),
                duplicated: true,
            });
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let store = self.object_store()?;
        let object: ObjectRef = store
            .put_bytes("application/octet-stream", content)
            .await
            .map_err(|e| PersistenceError::InvalidRequest(format!("object store: {e}")))?;

        // Source-hash idempotency: same bytes → same import.
        if let Some(existing) = sqlx::query(
            "select id, status, format_id, source_sha256, transaction_count, resource_version
             from bank_imports
             where organization_id = $1 and source_sha256 = $2",
        )
        .bind(organization_id)
        .bind(&object.sha256)
        .fetch_optional(&mut *tx)
        .await?
        {
            let result = BankImportResult {
                id: existing.get("id"),
                status: existing.get("status"),
                format_id: existing.get("format_id"),
                source_sha256: existing.get("source_sha256"),
                transaction_count: existing.get("transaction_count"),
                resource_version: existing.get("resource_version"),
                duplicated: true,
            };
            let body = import_json(&result);
            sqlx::query(
                "insert into bank_import_commands
                    (organization_id, idempotency_key, import_id, result_status, result_body)
                 values ($1, $2, $3, 202, $4)",
            )
            .bind(organization_id)
            .bind(idempotency_key)
            .bind(result.id)
            .bind(&body)
            .execute(&mut *tx)
            .await?;
            tx.commit().await?;
            return Ok(result);
        }

        let raw_doc_id: Uuid = sqlx::query(
            "insert into raw_documents
                (organization_id, sha256, object_key, content_type, byte_length)
             values ($1, $2, $3, $4, $5)
             on conflict (organization_id, sha256) do update set last_seen_at = now()
             returning id",
        )
        .bind(organization_id)
        .bind(&object.sha256)
        .bind(&object.key)
        .bind(&object.content_type)
        .bind(object.byte_length as i64)
        .fetch_one(&mut *tx)
        .await?
        .get("id");

        let (format_id, statement) =
            parse_statement(content, format_hint, csv_profile_json).map_err(map_import_err)?;

        let import_id: Uuid = sqlx::query(
            "insert into bank_imports
                (organization_id, source_sha256, format_id, status, raw_document_id, transaction_count)
             values ($1, $2, $3, 'committed', $4, $5)
             returning id",
        )
        .bind(organization_id)
        .bind(&object.sha256)
        .bind(&format_id)
        .bind(raw_doc_id)
        .bind(statement.transactions.len() as i32)
        .fetch_one(&mut *tx)
        .await?
        .get("id");

        // DO NOTHING on fingerprint conflict so change-feed triggers do not
        // re-emit / bump resource_version for duplicate imports.
        let mut inserted_tx_ids = Vec::new();
        for parsed_tx in &statement.transactions {
            let fp = transaction_fingerprint(statement.account_iban.as_deref(), parsed_tx);
            let booking =
                NaiveDate::parse_from_str(&parsed_tx.booking_date, "%Y-%m-%d").map_err(|_| {
                    PersistenceError::InvalidRequest(format!(
                        "invalid booking date: {:?}",
                        parsed_tx.booking_date
                    ))
                })?;
            let value_date = parsed_tx
                .value_date
                .as_deref()
                .and_then(|d| NaiveDate::parse_from_str(d, "%Y-%m-%d").ok());
            let inserted = sqlx::query(
                "insert into bank_transactions
                    (organization_id, import_id, fingerprint, fingerprint_version,
                     booking_date, value_date, amount, currency, credit, source_reference,
                     remittance, counterparty_name, counterparty_iban, available_amount)
                 values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$7)
                 on conflict (organization_id, fingerprint) do nothing
                 returning id",
            )
            .bind(organization_id)
            .bind(import_id)
            .bind(&fp)
            .bind(FINGERPRINT_VERSION)
            .bind(booking)
            .bind(value_date)
            .bind(parsed_tx.amount.amount())
            .bind(parsed_tx.amount.currency().as_str())
            .bind(parsed_tx.credit)
            .bind(&parsed_tx.source_reference)
            .bind(&parsed_tx.remittance)
            .bind(&parsed_tx.counterparty_name)
            .bind(&parsed_tx.counterparty_iban)
            .fetch_optional(&mut *tx)
            .await?;
            if let Some(row) = inserted {
                let tx_id: Uuid = row.get("id");
                inserted_tx_ids.push((tx_id, parsed_tx.clone()));
            }
        }

        // Generate reconciliation suggestions for newly inserted credit transactions.
        let open_invoices = load_open_invoices(&mut tx, organization_id).await?;
        let engine = ReconciliationEngine::v1();
        for (tx_id, parsed_tx) in &inserted_tx_ids {
            if !parsed_tx.credit {
                continue;
            }
            let input = ReconciliationInput {
                transaction_amount: parsed_tx.amount,
                transaction_credit: parsed_tx.credit,
                remittance: parsed_tx.remittance.as_deref(),
                counterparty_nip: None,
                counterparty_iban: parsed_tx.counterparty_iban.as_deref(),
                invoices: &open_invoices,
            };
            let result = engine.evaluate(&input);
            for candidate in result.candidates.into_iter().take(5) {
                let features =
                    serde_json::to_value(&candidate.features).unwrap_or_else(|_| json!([]));
                sqlx::query(
                    "insert into reconciliation_suggestions
                        (organization_id, bank_transaction_id, invoice_id, engine_version,
                         confidence, features, status)
                     values ($1, $2, $3, $4, $5, $6, 'pending')",
                )
                .bind(organization_id)
                .bind(tx_id)
                .bind(candidate.invoice_id)
                .bind(ENGINE_VERSION)
                .bind(candidate.confidence)
                .bind(features)
                .execute(&mut *tx)
                .await?;
            }
        }

        let result = BankImportResult {
            id: import_id,
            status: "committed".into(),
            format_id,
            source_sha256: object.sha256,
            transaction_count: statement.transactions.len() as i32,
            resource_version: 1,
            duplicated: false,
        };
        let body = import_json(&result);
        sqlx::query(
            "insert into bank_import_commands
                (organization_id, idempotency_key, import_id, result_status, result_body)
             values ($1, $2, $3, 202, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(import_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::IMPORT_CREATE,
            "bankImport",
            &result.id.to_string(),
            json!({
                "formatId": result.format_id,
                "transactionCount": result.transaction_count,
                "sourceSha256": result.source_sha256,
            }),
        )
        .await?;
        tx.commit().await?;

        // Import is sync today; enqueue reconcile so the worker path is exercised.
        // Handler is idempotent (skips txs that already have suggestions).
        if !result.duplicated {
            self.enqueue_job(
                organization_id,
                JOB_RECONCILE_ORG,
                json!({ "organizationId": organization_id.to_string() }),
                &format!("reconcile_org:{organization_id}:{}", result.id),
            )
            .await?;
        }

        Ok(result)
    }

    /// Reverse a committed import append-only: reverse allocations, restore
    /// invoice open amounts, zero available amounts, cancel pending suggestions.
    /// Source bytes, transactions, and settlement history are retained.
    pub async fn reverse_bank_import(
        &self,
        organization_id: Uuid,
        import_id: Uuid,
        idempotency_key: &str,
        reason: Option<&str>,
        actor_user_id: Option<Uuid>,
    ) -> Result<BankImportResult> {
        let mut tx = self.org_tx(organization_id).await?;
        let resource_identity = import_id.to_string();
        let binding = financial_idempotency::bind_in_tx(
            &mut tx,
            organization_id,
            idempotency_key,
            &FinancialCommand {
                kind: "bankImport.reverse",
                resource_type: "bankImport",
                resource_identity: &resource_identity,
                actor_user_id,
                payload: json!({ "reason": reason }),
            },
        )
        .await?;

        let prior = sqlx::query(
            "select result_body from bank_import_reversal_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?;
        if binding == BindingState::Replay {
            let row = prior.ok_or(PersistenceError::Conflict)?;
            let body: Value = row.get("result_body");
            return result_from_body(&body, true);
        }
        if prior.is_some() {
            return Err(PersistenceError::Conflict);
        }

        let import = sqlx::query(
            "select id, status, format_id, source_sha256, transaction_count, resource_version
             from bank_imports
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(import_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let status: String = import.get("status");
        if status == "reversed" {
            let result = BankImportResult {
                id: import.get("id"),
                status,
                format_id: import.get("format_id"),
                source_sha256: import.get("source_sha256"),
                transaction_count: import.get("transaction_count"),
                resource_version: import.get("resource_version"),
                duplicated: true,
            };
            let body = import_json(&result);
            sqlx::query(
                "insert into bank_import_reversal_commands
                    (organization_id, idempotency_key, import_id, result_status, result_body)
                 values ($1, $2, $3, 200, $4)",
            )
            .bind(organization_id)
            .bind(idempotency_key)
            .bind(import_id)
            .bind(&body)
            .execute(&mut *tx)
            .await?;
            tx.commit().await?;
            return Ok(result);
        }
        if status != "committed" {
            return Err(PersistenceError::Conflict);
        }

        // Reverse active allocations tied to this import's transactions.
        let allocations = sqlx::query(
            "select s.id, s.invoice_id, s.amount, s.currency, s.bank_transaction_id
             from settlement_events s
             where s.organization_id = $1
               and s.kind = 'allocation'
               and s.bank_transaction_id in (
                   select id from bank_transactions
                   where organization_id = $1 and import_id = $2
               )
               and not exists (
                   select 1 from settlement_events r
                   where r.organization_id = $1
                     and r.kind = 'reversal'
                     and r.reverses_event_id = s.id
               )
             for update",
        )
        .bind(organization_id)
        .bind(import_id)
        .fetch_all(&mut *tx)
        .await?;

        for alloc in &allocations {
            let event_id: Uuid = alloc.get("id");
            let invoice_id: Uuid = alloc.get("invoice_id");
            let amount: Decimal = alloc.get("amount");
            let currency: String = alloc.get("currency");
            let bank_tx_id: Option<Uuid> = alloc.get("bank_transaction_id");

            sqlx::query(
                "insert into settlement_events
                    (organization_id, invoice_id, kind, amount, currency, occurred_at,
                     note, idempotency_key, bank_transaction_id, reverses_event_id)
                 values ($1, $2, 'reversal', $3, $4, now(), $5, $6, $7, $8)",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .bind(amount)
            .bind(&currency)
            .bind(reason.unwrap_or("bank import reversed"))
            .bind(format!("reverse-import:{import_id}:{event_id}"))
            .bind(bank_tx_id)
            .bind(event_id)
            .execute(&mut *tx)
            .await?;

            let invoice = sqlx::query(
                "select open_amount, gross_amount
                 from invoices
                 where organization_id = $1 and id = $2
                 for update",
            )
            .bind(organization_id)
            .bind(invoice_id)
            .fetch_one(&mut *tx)
            .await?;
            let open: Decimal = invoice.get("open_amount");
            let gross: Decimal = invoice.get("gross_amount");
            let new_open = if gross < Decimal::ZERO {
                open - amount
            } else {
                open + amount
            };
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
        }

        // Cancel pending suggestions (tombstone via trigger); leave confirmed/rejected.
        sqlx::query(
            "update reconciliation_suggestions
             set status = 'cancelled'
             where organization_id = $1
               and status = 'pending'
               and bank_transaction_id in (
                   select id from bank_transactions
                   where organization_id = $1 and import_id = $2
               )",
        )
        .bind(organization_id)
        .bind(import_id)
        .execute(&mut *tx)
        .await?;

        // Transactions remain for audit; available value is cleared.
        sqlx::query(
            "update bank_transactions
             set available_amount = 0
             where organization_id = $1 and import_id = $2",
        )
        .bind(organization_id)
        .bind(import_id)
        .execute(&mut *tx)
        .await?;

        let updated = sqlx::query(
            "update bank_imports
             set status = 'reversed', resource_version = resource_version + 1
             where organization_id = $1 and id = $2
             returning id, status, format_id, source_sha256, transaction_count, resource_version",
        )
        .bind(organization_id)
        .bind(import_id)
        .fetch_one(&mut *tx)
        .await?;

        sqlx::query(
            "insert into bank_import_reversals
                (organization_id, import_id, reason)
             values ($1, $2, $3)
             on conflict (organization_id, import_id) do nothing",
        )
        .bind(organization_id)
        .bind(import_id)
        .bind(reason)
        .execute(&mut *tx)
        .await?;

        let result = BankImportResult {
            id: updated.get("id"),
            status: updated.get("status"),
            format_id: updated.get("format_id"),
            source_sha256: updated.get("source_sha256"),
            transaction_count: updated.get("transaction_count"),
            resource_version: updated.get("resource_version"),
            duplicated: false,
        };
        let body = import_json(&result);
        sqlx::query(
            "insert into bank_import_reversal_commands
                (organization_id, idempotency_key, import_id, result_status, result_body)
             values ($1, $2, $3, 200, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(import_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        notifications::enqueue_in_tx(
            &mut tx,
            organization_id,
            "import",
            &format!("import:{import_id}"),
            json!({
                "importID": import_id.to_string(),
                "status": result.status,
            }),
        )
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::IMPORT_REVERSE,
            "bankImport",
            &result.id.to_string(),
            json!({ "reason": reason }),
        )
        .await?;
        tx.commit().await?;
        Ok(result)
    }

    pub async fn count_bank_transactions(&self, organization_id: Uuid) -> Result<i64> {
        let mut tx = self.org_tx(organization_id).await?;
        let count: i64 =
            sqlx::query_scalar("select count(*) from bank_transactions where organization_id = $1")
                .bind(organization_id)
                .fetch_one(&mut *tx)
                .await?;
        tx.commit().await?;
        Ok(count)
    }

    /// Cursor-paginated bank transactions (`id` ascending). Cursor is the last id.
    pub async fn list_bank_transactions(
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
            "select bank_transaction_json(bank_transactions.*) as summary, id
             from bank_transactions
             where organization_id = $1 and id > $2
             order by id asc
             limit $3",
        )
        .bind(organization_id)
        .bind(after)
        .bind(limit)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let next = rows.last().map(|r| r.get::<Uuid, _>("id").to_string());
        let transactions = rows
            .into_iter()
            .map(|row| row.get::<Value, _>("summary"))
            .collect();
        Ok((transactions, next))
    }

    /// Single bank transaction for the active organization (`BankTransactionSummary`).
    pub async fn bank_transaction_detail(
        &self,
        organization_id: Uuid,
        bank_transaction_id: Uuid,
    ) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select bank_transaction_json(bank_transactions.*) as summary
             from bank_transactions
             where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        Ok(row.get("summary"))
    }

    /// Classify a bank transaction as duplicate/irrelevant/other without settlement.
    #[allow(clippy::too_many_arguments)]
    pub async fn classify_bank_transaction(
        &self,
        organization_id: Uuid,
        bank_transaction_id: Uuid,
        reason: &str,
        note: Option<&str>,
        idempotency_key: &str,
        expected_resource_version: i64,
        _actor_user_id: Option<Uuid>,
    ) -> Result<ClassifyBankTransactionResult> {
        let reason = reason.trim();
        if !matches!(reason, "duplicate" | "irrelevant" | "other") {
            return Err(PersistenceError::InvalidRequest(
                "reason must be duplicate, irrelevant, or other".into(),
            ));
        }
        let note = note.map(str::trim).filter(|s| !s.is_empty());
        if reason == "other" && note.is_none() {
            return Err(PersistenceError::InvalidRequest(
                "note is required when reason is other".into(),
            ));
        }
        let mut tx = self.org_tx(organization_id).await?;
        if let Some(existing) = sqlx::query(
            "select result_status, result_body from bank_transaction_classify_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?
        {
            let status: i32 = existing.get("result_status");
            if status != 200 {
                return Err(PersistenceError::Conflict);
            }
            let body: Value = existing.get("result_body");
            return ClassifyBankTransactionResult::from_body(&body, true);
        }
        let row = sqlx::query(
            "select available_amount, resource_version, classification
             from bank_transactions
             where organization_id = $1 and id = $2
             for update",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        let version: i64 = row.get("resource_version");
        if version != expected_resource_version {
            return Err(PersistenceError::Conflict);
        }
        let available: Decimal = row.get("available_amount");
        let existing_class: Option<String> = row.get("classification");
        if existing_class.is_some() || available <= Decimal::ZERO {
            return Err(PersistenceError::InvalidRequest(
                "bank transaction is not in the unmatched pool".into(),
            ));
        }
        sqlx::query(
            "update reconciliation_suggestions
             set status = 'cancelled'
             where organization_id = $1 and bank_transaction_id = $2 and status = 'pending'",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .execute(&mut *tx)
        .await?;
        let updated = sqlx::query(
            "update bank_transactions
             set available_amount = 0, classification = $3, classification_note = $4
             where organization_id = $1 and id = $2
             returning available_amount, resource_version, classification, classification_note, currency",
        )
        .bind(organization_id)
        .bind(bank_transaction_id)
        .bind(reason)
        .bind(note)
        .fetch_one(&mut *tx)
        .await?;
        let result = ClassifyBankTransactionResult {
            bank_transaction_id,
            classification: updated.get("classification"),
            classification_note: updated.get("classification_note"),
            available_amount: updated.get("available_amount"),
            currency: updated.get("currency"),
            resource_version: updated.get("resource_version"),
            replayed: false,
        };
        let body = result.to_json();
        sqlx::query(
            "insert into bank_transaction_classify_commands
                (organization_id, idempotency_key, bank_transaction_id, result_status, result_body)
             values ($1, $2, $3, 200, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(bank_transaction_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(result)
    }
}

#[derive(Debug, Clone)]
pub struct ClassifyBankTransactionResult {
    pub bank_transaction_id: Uuid,
    pub classification: String,
    pub classification_note: Option<String>,
    pub available_amount: Decimal,
    pub currency: String,
    pub resource_version: i64,
    pub replayed: bool,
}

impl ClassifyBankTransactionResult {
    pub fn to_json(&self) -> Value {
        let mut body = json!({
            "bankTransactionID": self.bank_transaction_id.to_string(),
            "classification": self.classification,
            "availableAmount": {
                "amount": classify_money_amount_str(self.available_amount),
                "currency": self.currency,
            },
            "resourceVersion": self.resource_version.to_string(),
        });
        if let Some(note) = &self.classification_note {
            body["classificationNote"] = json!(note);
        }
        body
    }
    fn from_body(body: &Value, replayed: bool) -> Result<Self> {
        let bank_transaction_id = Uuid::parse_str(
            body["bankTransactionID"]
                .as_str()
                .ok_or(PersistenceError::NotFound)?,
        )
        .map_err(|_| PersistenceError::NotFound)?;
        Ok(Self {
            bank_transaction_id,
            classification: body["classification"].as_str().unwrap_or_default().into(),
            classification_note: body["classificationNote"].as_str().map(str::to_string),
            available_amount: body["availableAmount"]["amount"]
                .as_str()
                .and_then(|s| s.parse().ok())
                .unwrap_or(Decimal::ZERO),
            currency: body["availableAmount"]["currency"]
                .as_str()
                .unwrap_or("PLN")
                .into(),
            resource_version: body["resourceVersion"]
                .as_str()
                .and_then(|s| s.parse().ok())
                .unwrap_or(1),
            replayed,
        })
    }
}

fn classify_money_amount_str(amount: Decimal) -> String {
    let mut scaled = amount.round_dp(2);
    scaled.rescale(2);
    scaled.to_string()
}

fn import_json(result: &BankImportResult) -> Value {
    json!({
        "id": result.id.to_string(),
        "status": result.status,
        "formatId": result.format_id,
        "sourceSha256": result.source_sha256,
        "transactionCount": result.transaction_count,
        "resourceVersion": result.resource_version.to_string(),
    })
}

fn result_from_body(body: &Value, duplicated: bool) -> Result<BankImportResult> {
    Ok(BankImportResult {
        id: Uuid::parse_str(body["id"].as_str().unwrap_or_default())
            .map_err(|_| PersistenceError::NotFound)?,
        status: body["status"].as_str().unwrap_or("reversed").into(),
        format_id: body["formatId"].as_str().unwrap_or("").into(),
        source_sha256: body["sourceSha256"].as_str().unwrap_or("").into(),
        transaction_count: body["transactionCount"].as_i64().unwrap_or(0) as i32,
        resource_version: body["resourceVersion"]
            .as_str()
            .and_then(|s| s.parse().ok())
            .unwrap_or(1),
        duplicated,
    })
}

fn payment_state_for(open: Decimal, gross: Decimal) -> ksefolio_domain::PaymentState {
    use ksefolio_domain::PaymentState;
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

fn payment_state_str(state: ksefolio_domain::PaymentState) -> &'static str {
    use ksefolio_domain::PaymentState;
    match state {
        PaymentState::Unverified => "unverified",
        PaymentState::Unpaid => "unpaid",
        PaymentState::PartiallyPaid => "partiallyPaid",
        PaymentState::Paid => "paid",
        PaymentState::Overpaid => "overpaid",
    }
}

fn parse_statement(
    content: &[u8],
    format_hint: Option<&str>,
    csv_profile_json: Option<&str>,
) -> std::result::Result<(String, ParsedStatement), ImportError> {
    let profile = ImportProfile {
        timezone: None,
        csv: csv_profile_json
            .map(CsvColumnMap::from_profile_json)
            .transpose()?,
    };

    let parsers: &[(&dyn BankStatementParser, &str)] = &[
        (&Camt053Parser, "camt.053"),
        (&Mt940Parser, "mt940"),
        (&CsvProfileParser, "csv"),
    ];

    if let Some(hint) = format_hint {
        let hint_l = hint.to_ascii_lowercase();
        for (parser, id) in parsers {
            if hint_l.contains(id) || hint_l == *id {
                let parsed = parser.parse(content, &profile)?;
                return Ok(((*id).into(), parsed));
            }
        }
    }

    let mut best: Option<(&dyn BankStatementParser, &str, DetectionScore)> = None;
    for (parser, id) in parsers {
        let score = parser.detect(content);
        if best
            .as_ref()
            .map(|b| score > b.2)
            .unwrap_or(score > DetectionScore::NO)
        {
            best = Some((*parser, *id, score));
        }
    }
    let (parser, id, _) = best.ok_or(ImportError::Unsupported)?;
    // CSV still needs a profile even when auto-detected.
    if id == "csv" && profile.csv.is_none() {
        return Err(ImportError::Unsupported);
    }
    let parsed = parser.parse(content, &profile)?;
    Ok((id.into(), parsed))
}

async fn load_open_invoices(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    organization_id: Uuid,
) -> Result<Vec<InvoiceCandidate>> {
    let rows = sqlx::query(
        "select id, invoice_number, ksef_number, counterparty_nip, open_amount, currency, issue_date
         from invoices
         where organization_id = $1
           and payment_state in ('unpaid', 'partiallyPaid', 'unverified')
           and open_amount > 0",
    )
    .bind(organization_id)
    .fetch_all(&mut **tx)
    .await?;

    let mut out = Vec::with_capacity(rows.len());
    for row in rows {
        let currency: String = row.get("currency");
        let amount: Decimal = row.get("open_amount");
        let ccy = CurrencyCode::parse(&currency).map_err(|_| PersistenceError::NotFound)?;
        let issue: NaiveDate = row.get("issue_date");
        out.push(InvoiceCandidate {
            id: row.get("id"),
            invoice_number: row.get("invoice_number"),
            ksef_number: row.get("ksef_number"),
            counterparty_nip: row.get("counterparty_nip"),
            open_amount: Money::new(amount, ccy),
            issue_date: issue.to_string(),
        });
    }
    Ok(out)
}

fn map_import_err(err: ImportError) -> PersistenceError {
    match err {
        ImportError::Unsupported => {
            PersistenceError::InvalidRequest("unsupported or undetectable bank format".into())
        }
        ImportError::Malformed
        | ImportError::ForbiddenXmlConstruct
        | ImportError::LimitsExceeded => PersistenceError::InvalidRequest(err.to_string()),
    }
}
