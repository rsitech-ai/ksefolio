//! Org-scoped Overview projections. Amounts are decimal strings (never floats).
//!
//! Approach: Overview reads `GET /v1/dashboard` from the server (authoritative
//! totals). Clients may additionally show cached invoice-derived totals as a
//! secondary offline hint; they must not invent settlement truth from cache alone.

use chrono::{DateTime, Utc};
use rust_decimal::Decimal;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{Db, Result};

/// Due-soon window for payables on Overview. Org policy can replace this later.
pub const DUE_SOON_DAYS: i32 = 7;

impl Db {
    /// Aggregates receivables/payables, pending suggestions, unmatched bank
    /// value, and sync freshness placeholders for one organization.
    pub async fn dashboard_overview(&self, organization_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;

        // ponytail: single-currency totals (largest open-book currency, else PLN);
        // multi-currency breakdown cards are the upgrade path.
        let currency: String = sqlx::query_scalar(
            "select coalesce(
                (select currency from invoices
                  where organization_id = $1 and open_amount > 0
                  group by currency order by sum(open_amount) desc limit 1),
                (select currency from bank_transactions
                  where organization_id = $1 and available_amount > 0
                  group by currency order by sum(available_amount) desc limit 1),
                'PLN'
             )",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?;

        let row = sqlx::query(
            "select
                coalesce((
                    select sum(open_amount) from invoices
                     where organization_id = $1
                       and direction = 'receivable'
                       and open_amount > 0
                       and currency = $2
                ), 0)::numeric(18,2) as receivables_total,
                coalesce((
                    select sum(open_amount) from invoices
                     where organization_id = $1
                       and direction = 'receivable'
                       and open_amount > 0
                       and currency = $2
                       and due_date is not null
                       and due_date < current_date
                ), 0)::numeric(18,2) as receivables_overdue,
                coalesce((
                    select sum(open_amount) from invoices
                     where organization_id = $1
                       and direction = 'payable'
                       and open_amount > 0
                       and currency = $2
                ), 0)::numeric(18,2) as payables_total,
                coalesce((
                    select sum(open_amount) from invoices
                     where organization_id = $1
                       and direction = 'payable'
                       and open_amount > 0
                       and currency = $2
                       and due_date is not null
                       and due_date >= current_date
                       and due_date <= current_date + ($3::int)
                ), 0)::numeric(18,2) as payables_due_soon,
                (
                    select count(*)::bigint from reconciliation_suggestions
                     where organization_id = $1 and status = 'pending'
                ) as pending_suggestions,
                coalesce((
                    select sum(available_amount) from bank_transactions
                     where organization_id = $1
                       and available_amount > 0
                       and currency = $2
                ), 0)::numeric(18,2) as unmatched_bank_total,
                (
                    select max(created_at) from bank_imports
                     where organization_id = $1 and status = 'committed'
                ) as last_bank_import_at,
                (
                    select max(updated_at) from ksef_sync_checkpoints
                     where organization_id = $1
                ) as last_ksef_checkpoint_at",
        )
        .bind(organization_id)
        .bind(&currency)
        .bind(DUE_SOON_DAYS)
        .fetch_one(&mut *tx)
        .await?;

        let certificate_alert_rows = sqlx::query(
            r#"
            select id, subject, valid_until, certificate_fingerprint
              from ksef_credentials
             where organization_id = $1
               and status = 'active'
               and valid_until <= now() + ($2::int * interval '1 day')
             order by valid_until asc, id asc
            "#,
        )
        .bind(organization_id)
        .bind(crate::credentials::CERT_WARNING_DAYS as i32)
        .fetch_all(&mut *tx)
        .await?;

        tx.commit().await?;

        let receivables_total: Decimal = row.get("receivables_total");
        let receivables_overdue: Decimal = row.get("receivables_overdue");
        let payables_total: Decimal = row.get("payables_total");
        let payables_due_soon: Decimal = row.get("payables_due_soon");
        let pending_suggestions: i64 = row.get("pending_suggestions");
        let unmatched_bank_total: Decimal = row.get("unmatched_bank_total");
        let last_bank_import_at: Option<DateTime<Utc>> = row.get("last_bank_import_at");
        let last_ksef_checkpoint_at: Option<DateTime<Utc>> = row.get("last_ksef_checkpoint_at");

        let now = Utc::now();
        let certificate_alerts: Vec<Value> = certificate_alert_rows
            .into_iter()
            .map(|alert_row| {
                let valid_until: DateTime<Utc> = alert_row.get("valid_until");
                let days = (valid_until.date_naive() - now.date_naive()).num_days();
                let severity = if valid_until <= now {
                    "expired"
                } else if days <= crate::credentials::CERT_CRITICAL_DAYS {
                    "critical"
                } else {
                    "warning"
                };
                json!({
                    "credentialID": alert_row.get::<Uuid, _>("id").to_string(),
                    "subject": alert_row.get::<String, _>("subject"),
                    "certificateFingerprint": alert_row.get::<String, _>("certificate_fingerprint"),
                    "validUntil": valid_until.to_rfc3339(),
                    "daysRemaining": days,
                    "severity": severity,
                })
            })
            .collect();

        Ok(json!({
            "asOf": Utc::now().to_rfc3339(),
            "currency": currency,
            "dueSoonDays": DUE_SOON_DAYS,
            "receivablesTotal": money(receivables_total, &currency),
            "receivablesOverdueTotal": money(receivables_overdue, &currency),
            "payablesTotal": money(payables_total, &currency),
            "payablesDueSoonTotal": money(payables_due_soon, &currency),
            "reconciliationPendingCount": pending_suggestions,
            "unmatchedBankTransactionTotal": money(unmatched_bank_total, &currency),
            // ponytail: KSeF sync not live yet — explicit unknown until HWM sync lands.
            "ksefSync": freshness(last_ksef_checkpoint_at),
            "bankImport": freshness(last_bank_import_at),
            "certificateAlerts": certificate_alerts,
        }))
    }

    /// Aging buckets for open receivables and payables (due-date age, UTC calendar day).
    /// Bucket keys: `not_due`, `1_30`, `31_60`, `61_90`, `over_90`. Amounts are decimal strings.
    pub async fn aging_report(&self, organization_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;

        let currency: String = sqlx::query_scalar(
            "select coalesce(
                (select currency from invoices
                  where organization_id = $1 and open_amount > 0
                  group by currency order by sum(open_amount) desc limit 1),
                'PLN'
             )",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?;

        let receivables = aging_buckets(&mut tx, organization_id, "receivable", &currency).await?;
        let payables = aging_buckets(&mut tx, organization_id, "payable", &currency).await?;
        tx.commit().await?;

        Ok(json!({
            "asOf": Utc::now().to_rfc3339(),
            "currency": currency,
            "receivables": receivables,
            "payables": payables,
        }))
    }

    /// Upcoming receivables/payables by due-date window (UTC calendar day).
    /// Bucket keys: `1_7`, `8_14`, `15_30`, `31_90`. Overdue and undated excluded.
    /// Amounts are decimal strings.
    pub async fn cash_flow_report(&self, organization_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;

        let currency: String = sqlx::query_scalar(
            "select coalesce(
                (select currency from invoices
                  where organization_id = $1 and open_amount > 0
                  group by currency order by sum(open_amount) desc limit 1),
                'PLN'
             )",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?;

        let receivables =
            cash_flow_buckets(&mut tx, organization_id, "receivable", &currency).await?;
        let payables = cash_flow_buckets(&mut tx, organization_id, "payable", &currency).await?;
        tx.commit().await?;

        Ok(json!({
            "asOf": Utc::now().to_rfc3339(),
            "currency": currency,
            "receivables": receivables,
            "payables": payables,
        }))
    }
}

const AGING_BUCKET_KEYS: &[&str] = &["not_due", "1_30", "31_60", "61_90", "over_90"];
const CASH_FLOW_BUCKET_KEYS: &[&str] = &["1_7", "8_14", "15_30", "31_90"];

async fn aging_buckets(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    organization_id: Uuid,
    direction: &str,
    currency: &str,
) -> Result<Value> {
    let rows = sqlx::query(
        "select
            case
                when due_date is null or due_date >= current_date then 'not_due'
                when (current_date - due_date) <= 30 then '1_30'
                when (current_date - due_date) <= 60 then '31_60'
                when (current_date - due_date) <= 90 then '61_90'
                else 'over_90'
            end as bucket,
            coalesce(sum(open_amount), 0)::numeric(18,2) as amount
           from invoices
          where organization_id = $1
            and direction = $2
            and open_amount > 0
            and currency = $3
          group by 1",
    )
    .bind(organization_id)
    .bind(direction)
    .bind(currency)
    .fetch_all(&mut **tx)
    .await?;

    let mut amounts = std::collections::HashMap::<String, Decimal>::new();
    for row in rows {
        let key: String = row.get("bucket");
        let amount: Decimal = row.get("amount");
        amounts.insert(key, amount);
    }

    let mut total = Decimal::ZERO;
    let buckets: Vec<Value> = AGING_BUCKET_KEYS
        .iter()
        .map(|key| {
            let amount = amounts.get(*key).copied().unwrap_or(Decimal::ZERO);
            total += amount;
            json!({
                "key": key,
                "amount": format_money_amount(amount),
            })
        })
        .collect();

    Ok(json!({
        "buckets": buckets,
        "total": format_money_amount(total),
        "currency": currency,
    }))
}

async fn cash_flow_buckets(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    organization_id: Uuid,
    direction: &str,
    currency: &str,
) -> Result<Value> {
    let rows = sqlx::query(
        "select
            case
                when (due_date - current_date) <= 7 then '1_7'
                when (due_date - current_date) <= 14 then '8_14'
                when (due_date - current_date) <= 30 then '15_30'
                else '31_90'
            end as bucket,
            coalesce(sum(open_amount), 0)::numeric(18,2) as amount
           from invoices
          where organization_id = $1
            and direction = $2
            and open_amount > 0
            and currency = $3
            and due_date is not null
            and due_date >= current_date
            and due_date <= current_date + 90
          group by 1",
    )
    .bind(organization_id)
    .bind(direction)
    .bind(currency)
    .fetch_all(&mut **tx)
    .await?;

    let mut amounts = std::collections::HashMap::<String, Decimal>::new();
    for row in rows {
        let key: String = row.get("bucket");
        let amount: Decimal = row.get("amount");
        amounts.insert(key, amount);
    }

    let mut total = Decimal::ZERO;
    let buckets: Vec<Value> = CASH_FLOW_BUCKET_KEYS
        .iter()
        .map(|key| {
            let amount = amounts.get(*key).copied().unwrap_or(Decimal::ZERO);
            total += amount;
            json!({
                "key": key,
                "amount": format_money_amount(amount),
            })
        })
        .collect();

    Ok(json!({
        "buckets": buckets,
        "total": format_money_amount(total),
        "currency": currency,
    }))
}

fn money(amount: Decimal, currency: &str) -> Value {
    json!({
        "amount": format_money_amount(amount),
        "currency": currency,
    })
}

/// Exact decimal string with scale 2 (e.g. "0.00", "123.45"). Never a float.
fn format_money_amount(amount: Decimal) -> String {
    let mut scaled = amount.round_dp(2);
    scaled.rescale(2);
    scaled.to_string()
}

fn freshness(last_success_at: Option<DateTime<Utc>>) -> Value {
    match last_success_at {
        Some(at) => json!({
            "status": "known",
            "lastSuccessAt": at.to_rfc3339(),
        }),
        None => json!({
            "status": "unknown",
            "lastSuccessAt": Value::Null,
        }),
    }
}
