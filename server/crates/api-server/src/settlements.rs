//! Manual settlement and reversal HTTP handlers (design §18).

use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde_json::Value;
use uuid::Uuid;

use crate::context::OrgContext;
use crate::problem::Problem;
use crate::AppState;

fn require_settlement_create(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"settlement.create") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability settlement.create required",
        ))
    }
}

fn require_settlement_reverse(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"settlement.reverse") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability settlement.reverse required",
        ))
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ManualSettlementRequest {
    /// OpenAPI / clients use `invoiceID` (capital ID).
    #[serde(rename = "invoiceID")]
    invoice_id: Uuid,
    amount: MoneyBody,
    method: String,
    note: Option<String>,
    expected_resource_version: String,
    #[serde(default)]
    allow_overpayment: bool,
}

#[derive(Deserialize)]
struct MoneyBody {
    amount: String,
    currency: String,
}

pub(crate) fn parse_persisted_money_amount(value: &str) -> Result<rust_decimal::Decimal, Problem> {
    let amount: rust_decimal::Decimal = value.parse().map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "amount.amount must be a decimal string",
        )
    })?;
    let max = rust_decimal::Decimal::from_i128_with_scale(999_999_999_999_999_999, 2);
    let mut normalized = amount;
    normalized.rescale(2);
    if normalized != amount || amount > max || amount < -max {
        return Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "amount.amount must be exactly representable as numeric(18,2)",
        ));
    }
    Ok(normalized)
}

/// Append-only manual settlement; Idempotency-Key + invoice resourceVersion.
pub async fn create_manual_settlement(
    State(state): State<AppState>,
    context: OrgContext,
    headers: axum::http::HeaderMap,
    Json(request): Json<ManualSettlementRequest>,
) -> Result<Json<Value>, Problem> {
    require_settlement_create(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected: i64 = request.expected_resource_version.parse().map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "expectedResourceVersion must be an integer string",
        )
    })?;
    let amount = parse_persisted_money_amount(&request.amount.amount)?;
    let result = state
        .db
        .record_manual_settlement(
            context.organization_id,
            request.invoice_id,
            amount,
            &request.amount.currency,
            &request.method,
            request.note.as_deref(),
            idempotency_key,
            expected,
            Some(context.user_id),
            request.allow_overpayment,
        )
        .await?;
    Ok(Json(result.to_json()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SettlementReverseRequest {
    reason: String,
    expected_resource_version: String,
}

/// Append-only settlement reversal; Idempotency-Key + invoice resourceVersion.
pub async fn reverse_settlement(
    State(state): State<AppState>,
    context: OrgContext,
    Path(settlement_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<SettlementReverseRequest>,
) -> Result<Json<Value>, Problem> {
    require_settlement_reverse(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected: i64 = request.expected_resource_version.parse().map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "expectedResourceVersion must be an integer string",
        )
    })?;
    let result = state
        .db
        .reverse_settlement(
            context.organization_id,
            settlement_id,
            &request.reason,
            idempotency_key,
            expected,
            Some(context.user_id),
        )
        .await?;
    Ok(Json(result.to_json()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AllocationLineBody {
    #[serde(rename = "invoiceID")]
    invoice_id: Uuid,
    amount: MoneyBody,
    expected_resource_version: String,
    #[serde(default)]
    allow_overpayment: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SplitAllocationRequest {
    #[serde(rename = "bankTransactionID")]
    bank_transaction_id: Uuid,
    expected_bank_transaction_resource_version: String,
    lines: Vec<AllocationLineBody>,
    note: Option<String>,
}

/// One-to-many bank→invoice allocations; Idempotency-Key + expected versions.
pub async fn create_split_allocations(
    State(state): State<AppState>,
    context: OrgContext,
    headers: axum::http::HeaderMap,
    Json(request): Json<SplitAllocationRequest>,
) -> Result<Json<Value>, Problem> {
    require_settlement_create(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected_bank: i64 = request
        .expected_bank_transaction_resource_version
        .parse()
        .map_err(|_| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "expectedBankTransactionResourceVersion must be an integer string",
            )
        })?;
    let mut lines = Vec::with_capacity(request.lines.len());
    for line in &request.lines {
        let amount = parse_persisted_money_amount(&line.amount.amount)?;
        let expected: i64 = line.expected_resource_version.parse().map_err(|_| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "expectedResourceVersion must be an integer string",
            )
        })?;
        lines.push(ksefolio_persistence::reconciliation::AllocationLineInput {
            invoice_id: line.invoice_id,
            amount,
            currency: line.amount.currency.clone(),
            expected_resource_version: expected,
            allow_overpayment: line.allow_overpayment,
        });
    }
    let result = state
        .db
        .record_split_allocations(
            context.organization_id,
            request.bank_transaction_id,
            &lines,
            request.note.as_deref(),
            idempotency_key,
            expected_bank,
            Some(context.user_id),
        )
        .await?;
    Ok(Json(result.to_json()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CombineSourceBody {
    #[serde(rename = "bankTransactionID")]
    bank_transaction_id: Uuid,
    amount: MoneyBody,
    expected_resource_version: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CombineAllocationRequest {
    #[serde(rename = "invoiceID")]
    invoice_id: Uuid,
    expected_invoice_resource_version: String,
    sources: Vec<CombineSourceBody>,
    note: Option<String>,
    #[serde(default)]
    allow_overpayment: bool,
}

/// Many-to-one bank→invoice allocations; Idempotency-Key + expected versions.
pub async fn create_combine_allocations(
    State(state): State<AppState>,
    context: OrgContext,
    headers: axum::http::HeaderMap,
    Json(request): Json<CombineAllocationRequest>,
) -> Result<Json<Value>, Problem> {
    require_settlement_create(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected_invoice: i64 =
        request
            .expected_invoice_resource_version
            .parse()
            .map_err(|_| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "expectedInvoiceResourceVersion must be an integer string",
                )
            })?;
    let mut sources = Vec::with_capacity(request.sources.len());
    for source in &request.sources {
        let amount = parse_persisted_money_amount(&source.amount.amount)?;
        let expected: i64 = source.expected_resource_version.parse().map_err(|_| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "expectedResourceVersion must be an integer string",
            )
        })?;
        sources.push(ksefolio_persistence::reconciliation::CombineSourceInput {
            bank_transaction_id: source.bank_transaction_id,
            amount,
            currency: source.amount.currency.clone(),
            expected_resource_version: expected,
        });
    }
    let result = state
        .db
        .record_combine_allocations(
            context.organization_id,
            request.invoice_id,
            &sources,
            request.note.as_deref(),
            idempotency_key,
            expected_invoice,
            Some(context.user_id),
            request.allow_overpayment,
        )
        .await?;
    Ok(Json(result.to_json()))
}
