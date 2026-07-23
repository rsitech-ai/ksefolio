//! Invoice reads and writes. Writes flow through the `invoices` table whose
//! trigger records every change in the durable client change feed.

use chrono::NaiveDate;
use ksefolio_domain::{Direction, PaymentState};
use ksefolio_object_storage::ObjectRef;
use rust_decimal::Decimal;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::audit;
use crate::{Db, PersistenceError, Result};

pub struct NewInvoice {
    pub direction: Direction,
    pub counterparty_name: String,
    pub counterparty_nip: Option<String>,
    pub invoice_number: String,
    pub ksef_number: Option<String>,
    pub issue_date: NaiveDate,
    pub due_date: Option<NaiveDate>,
    pub sale_date: Option<NaiveDate>,
    pub currency: String,
    pub gross_amount: Decimal,
    pub vat_amount: Option<Decimal>,
    pub open_amount: Decimal,
    pub payment_state: PaymentState,
    pub bank_accounts: Vec<String>,
}

pub struct InvoiceSource {
    pub content_type: String,
    pub sha256: String,
    pub byte_length: i64,
    pub bytes: Vec<u8>,
    pub invoice_number: String,
}

pub struct InvoicePage {
    pub invoices: Vec<Value>,
    pub next_cursor: String,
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

impl Db {
    /// Upserts by (organization, ksef_number) so re-synchronization is
    /// idempotent; invoices without a KSeF number insert fresh rows.
    pub async fn upsert_invoice(
        &self,
        organization_id: Uuid,
        invoice: &NewInvoice,
    ) -> Result<Uuid> {
        self.upsert_invoice_with_settlement_policy(organization_id, invoice, false)
            .await
    }

    /// KSeF source refresh: update source-derived fields while preserving the
    /// settlement projection (`open_amount`, `payment_state`) on conflict.
    pub async fn upsert_synced_invoice(
        &self,
        organization_id: Uuid,
        invoice: &NewInvoice,
    ) -> Result<Uuid> {
        self.upsert_invoice_with_settlement_policy(organization_id, invoice, true)
            .await
    }

    async fn upsert_invoice_with_settlement_policy(
        &self,
        organization_id: Uuid,
        invoice: &NewInvoice,
        preserve_settlement_projection: bool,
    ) -> Result<Uuid> {
        let mut tx = self.org_tx(organization_id).await?;
        let sql = if preserve_settlement_projection {
            "insert into invoices
                (organization_id, direction, counterparty_name, counterparty_nip,
                 invoice_number, ksef_number, issue_date, due_date, sale_date,
                 currency, gross_amount, vat_amount, open_amount, payment_state,
                 bank_accounts)
             values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
             on conflict (organization_id, ksef_number) do update set
                 counterparty_name = excluded.counterparty_name,
                 counterparty_nip = excluded.counterparty_nip,
                 invoice_number = excluded.invoice_number,
                 due_date = excluded.due_date,
                 sale_date = excluded.sale_date,
                 gross_amount = excluded.gross_amount,
                 vat_amount = excluded.vat_amount,
                 bank_accounts = excluded.bank_accounts
             returning id"
        } else {
            "insert into invoices
                (organization_id, direction, counterparty_name, counterparty_nip,
                 invoice_number, ksef_number, issue_date, due_date, sale_date,
                 currency, gross_amount, vat_amount, open_amount, payment_state,
                 bank_accounts)
             values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
             on conflict (organization_id, ksef_number) do update set
                 counterparty_name = excluded.counterparty_name,
                 counterparty_nip = excluded.counterparty_nip,
                 invoice_number = excluded.invoice_number,
                 due_date = excluded.due_date,
                 sale_date = excluded.sale_date,
                 gross_amount = excluded.gross_amount,
                 vat_amount = excluded.vat_amount,
                 open_amount = excluded.open_amount,
                 payment_state = excluded.payment_state,
                 bank_accounts = excluded.bank_accounts
             returning id"
        };
        let row = sqlx::query(sql)
            .bind(organization_id)
            .bind(invoice.direction.as_str())
            .bind(&invoice.counterparty_name)
            .bind(&invoice.counterparty_nip)
            .bind(&invoice.invoice_number)
            .bind(&invoice.ksef_number)
            .bind(invoice.issue_date)
            .bind(invoice.due_date)
            .bind(invoice.sale_date)
            .bind(&invoice.currency)
            .bind(invoice.gross_amount)
            .bind(invoice.vat_amount)
            .bind(invoice.open_amount)
            .bind(payment_state_str(invoice.payment_state))
            .bind(&invoice.bank_accounts)
            .fetch_one(&mut *tx)
            .await?;
        tx.commit().await?;
        Ok(row.get("id"))
    }

    /// Records an immutable document relation (correction / advance / final).
    /// Kind is normalized (`correction` → `corrects`). Does not touch open amounts.
    pub async fn insert_invoice_relation(
        &self,
        organization_id: Uuid,
        from_invoice_id: Uuid,
        to_invoice_id: Uuid,
        kind: &str,
    ) -> Result<()> {
        let kind = normalize_relation_kind(kind);
        let mut tx = self.org_tx(organization_id).await?;
        sqlx::query(
            "insert into invoice_relations
                (organization_id, from_invoice_id, to_invoice_id, kind)
             values ($1, $2, $3, $4)
             on conflict (organization_id, from_invoice_id, to_invoice_id, kind)
             do nothing",
        )
        .bind(organization_id)
        .bind(from_invoice_id)
        .bind(to_invoice_id)
        .bind(kind)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    /// Resolve an invoice by KSeF number within the organization.
    pub async fn find_invoice_id_by_ksef_number(
        &self,
        organization_id: Uuid,
        ksef_number: &str,
    ) -> Result<Option<Uuid>> {
        let mut tx = self.org_tx(organization_id).await?;
        let id: Option<Uuid> = sqlx::query_scalar(
            "select id from invoices
             where organization_id = $1 and ksef_number = $2
             limit 1",
        )
        .bind(organization_id)
        .bind(ksef_number)
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(id)
    }

    /// Resolve by invoice number. ponytail: first match only — upgrade to
    /// (counterparty, number) when duplicates appear in one org.
    pub async fn find_invoice_id_by_number(
        &self,
        organization_id: Uuid,
        invoice_number: &str,
    ) -> Result<Option<Uuid>> {
        let mut tx = self.org_tx(organization_id).await?;
        let id: Option<Uuid> = sqlx::query_scalar(
            "select id from invoices
             where organization_id = $1 and invoice_number = $2
             order by issue_date desc, id desc
             limit 1",
        )
        .bind(organization_id)
        .bind(invoice_number)
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(id)
    }

    /// Cursor pagination ordered by (issue_date, id) descending. The cursor is
    /// the last row's `issue_date|id`.
    pub async fn list_invoices(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
        direction: Option<Direction>,
    ) -> Result<InvoicePage> {
        let (cursor_date, cursor_id) = match cursor {
            Some(cursor) => {
                let (date, id) = cursor.split_once('|').ok_or(PersistenceError::NotFound)?;
                (
                    Some(
                        date.parse::<NaiveDate>()
                            .map_err(|_| PersistenceError::NotFound)?,
                    ),
                    Some(id.parse::<Uuid>().map_err(|_| PersistenceError::NotFound)?),
                )
            }
            None => (None, None),
        };

        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            "select invoice_summary_json(invoices.*) as summary, issue_date, id
             from invoices
             where organization_id = $1
               and ($2::date is null or (issue_date, id) < ($2, $3))
               and ($4::text is null or direction = $4)
             order by issue_date desc, id desc
             limit $5",
        )
        .bind(organization_id)
        .bind(cursor_date)
        .bind(cursor_id)
        .bind(direction.map(Direction::as_str))
        .bind(limit)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let next_cursor = rows
            .last()
            .map(|row| {
                let date: NaiveDate = row.get("issue_date");
                let id: Uuid = row.get("id");
                format!("{date}|{id}")
            })
            .unwrap_or_else(|| cursor.unwrap_or_default().to_string());
        Ok(InvoicePage {
            invoices: rows.into_iter().map(|row| row.get("summary")).collect(),
            next_cursor,
        })
    }

    pub async fn invoice_detail(&self, organization_id: Uuid, invoice_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select invoice_summary_json(invoices.*) as summary,
                    sale_date, vat_amount, currency, bank_accounts,
                    (select coalesce(jsonb_agg(jsonb_build_object(
                        'id', s.id::text,
                        'kind', s.kind,
                        'amount', jsonb_build_object(
                            'amount', s.amount::text, 'currency', s.currency),
                        'occurredAt', to_char(s.occurred_at at time zone 'UTC',
                            'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),
                        'note', s.note,
                        'reversesEventID', s.reverses_event_id::text
                    ) order by s.occurred_at), '[]'::jsonb)
                     from settlement_events s where s.invoice_id = invoices.id
                    ) as settlements,
                    (select coalesce(jsonb_agg(related_id::text order by related_id), '[]'::jsonb)
                     from (
                         select to_invoice_id as related_id
                         from invoice_relations
                         where organization_id = $1 and from_invoice_id = $2
                         union
                         select from_invoice_id as related_id
                         from invoice_relations
                         where organization_id = $1 and to_invoice_id = $2
                     ) related
                    ) as related_ids,
                    (select coalesce(jsonb_agg(
                        jsonb_build_object(
                            'invoiceID', peer_id::text,
                            'kind', kind,
                            'role', role
                        ) order by peer_id, kind, role
                     ), '[]'::jsonb)
                     from (
                         select to_invoice_id as peer_id, kind,
                                case kind
                                    when 'corrects' then 'correctionOf'
                                    when 'advances' then 'advances'
                                    when 'finalizes' then 'finalizes'
                                    else 'related'
                                end as role
                         from invoice_relations
                         where organization_id = $1 and from_invoice_id = $2
                         union all
                         select from_invoice_id as peer_id, kind,
                                case kind
                                    when 'corrects' then 'correctedBy'
                                    when 'advances' then 'advancedBy'
                                    when 'finalizes' then 'finalizedBy'
                                    else 'related'
                                end as role
                         from invoice_relations
                         where organization_id = $1 and to_invoice_id = $2
                     ) rels
                    ) as relations
             from invoices
             where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;

        let mut detail: Value = row.get("summary");
        detail["settlements"] = row.get("settlements");
        detail["relatedInvoiceIDs"] = row.get("related_ids");
        detail["relations"] = row.get("relations");

        let sale_date: Option<NaiveDate> = row.get("sale_date");
        if let Some(sale) = sale_date {
            detail["saleDate"] = json!(sale.to_string());
        }
        let currency: String = row.get("currency");
        let vat_amount: Option<Decimal> = row.get("vat_amount");
        if let Some(vat) = vat_amount {
            detail["vatAmount"] = json!({
                "amount": vat.to_string(),
                "currency": currency,
            });
        }
        let accounts: Vec<String> = row.get("bank_accounts");
        detail["bankAccounts"] = json!(accounts);
        Ok(detail)
    }

    pub async fn attach_invoice_source(
        &self,
        organization_id: Uuid,
        invoice_id: Uuid,
        content_type: &str,
        bytes: &[u8],
    ) -> Result<ObjectRef> {
        let store = self.object_store()?;
        let object = store
            .put_bytes(content_type, bytes)
            .await
            .map_err(|e| PersistenceError::InvalidRequest(format!("object store: {e}")))?;
        let mut tx = self.org_tx(organization_id).await?;
        let raw_id: Uuid = sqlx::query_scalar(
            "insert into raw_documents (organization_id, sha256, object_key, content_type, byte_length)
             values ($1, $2, $3, $4, $5)
             on conflict (organization_id, sha256) do update set last_seen_at = now()
             returning id",
        ).bind(organization_id).bind(&object.sha256).bind(&object.key).bind(content_type).bind(object.byte_length as i64)
        .fetch_one(&mut *tx).await?;
        let updated = sqlx::query(
            "update invoices set raw_document_id = $3 where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .bind(raw_id)
        .execute(&mut *tx)
        .await?;
        if updated.rows_affected() == 0 {
            return Err(PersistenceError::NotFound);
        }
        tx.commit().await?;
        Ok(object)
    }

    pub async fn load_invoice_source(
        &self,
        organization_id: Uuid,
        invoice_id: Uuid,
    ) -> Result<InvoiceSource> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select i.invoice_number, r.object_key, r.content_type, r.sha256, r.byte_length
               from invoices i join raw_documents r on r.id = i.raw_document_id
              where i.organization_id = $1 and i.id = $2",
        )
        .bind(organization_id)
        .bind(invoice_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        let object_key: String = row.get("object_key");
        let bytes = self
            .object_store()?
            .get_bytes(&object_key)
            .await
            .map_err(|e| PersistenceError::InvalidRequest(format!("object store: {e}")))?;
        Ok(InvoiceSource {
            content_type: row.get("content_type"),
            sha256: row.get("sha256"),
            byte_length: row.get("byte_length"),
            bytes,
            invoice_number: row.get("invoice_number"),
        })
    }

    pub async fn audit_invoice_source_export(
        &self,
        organization_id: Uuid,
        actor_user_id: Option<Uuid>,
        invoice_id: Uuid,
        sha256: &str,
        byte_length: i64,
    ) -> Result<i64> {
        self.append_audit_event(
            organization_id,
            actor_user_id,
            audit::action::INVOICE_EXPORT_RAW,
            "invoice",
            &invoice_id.to_string(),
            json!({"sha256": sha256, "byteLength": byte_length}),
        )
        .await
    }
}
fn normalize_relation_kind(kind: &str) -> &str {
    match kind {
        "correction" | "corrects" | "Corrects" => "corrects",
        "advance" | "advances" | "Advances" => "advances",
        "final" | "finalizes" | "Finalizes" => "finalizes",
        "replacesOfflineDocument" | "ReplacesOfflineDocument" => "replacesOfflineDocument",
        other => other,
    }
}
