//! Financial core integration tests against PostgreSQL `ksef_test`.
//!
//! Covers import idempotency, allocation conservation, confirm conflict,
//! and cross-tenant denial for bank/reconciliation paths.

mod common;

use axum::body::Body;
use axum::http::{header, Request, StatusCode};
use axum::Router;
use base64::Engine;
use ksefolio_api_server::{router, AppState};
use ksefolio_domain::{Direction, PaymentState, Role};
use ksefolio_persistence::invoices::NewInvoice;
use ksefolio_persistence::Db;
use rust_decimal::Decimal;
use serde_json::Value;
use tower::ServiceExt;
use uuid::Uuid;

use common::destructive_test_database_url;

static DB_LOCK: std::sync::OnceLock<tokio::sync::Mutex<()>> = std::sync::OnceLock::new();

async fn fresh_db() -> (Db, tokio::sync::MutexGuard<'static, ()>) {
    let guard = DB_LOCK
        .get_or_init(|| tokio::sync::Mutex::new(()))
        .lock()
        .await;
    // Integration tests use the local FS object store, not Compose MinIO.
    std::env::remove_var("KSEFOLIO_S3_ENDPOINT");
    let db = Db::connect(&destructive_test_database_url())
        .await
        .expect("connect to explicit KSEFOLIO_TEST_DATABASE_URL");
    sqlx::raw_sql("drop schema public cascade; create schema public")
        .execute(db.pool())
        .await
        .expect("reset schema");
    db.migrate().await.expect("migrate");
    (db, guard)
}

struct World {
    app: Router,
    db: Db,
    org_a: Uuid,
    org_b: Uuid,
    user_id: Uuid,
    org_b_user_id: Uuid,
    access_token: String,
    org_b_access_token: String,
    _guard: tokio::sync::MutexGuard<'static, ()>,
}

async fn setup() -> World {
    let (db, guard) = fresh_db().await;
    let org_a = db
        .create_organization("Org A", Some("5260250274"))
        .await
        .unwrap();
    let org_b = db.create_organization("Org B", None).await.unwrap();
    let user = db.create_user("fin-subject", "Fin Owner").await.unwrap();
    db.add_member(org_a, user, Role::Owner).await.unwrap();
    let intruder = db.create_user("fin-intruder", "Other").await.unwrap();
    db.add_member(org_b, intruder, Role::Owner).await.unwrap();

    let enrollment = db.create_enrollment_token(user).await.unwrap();
    let intruder_enrollment = db.create_enrollment_token(intruder).await.unwrap();
    let app = router(AppState::for_tests(db.clone()));
    let body = post_json(
        &app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "macos",
        }),
        None,
        None,
    )
    .await;
    let intruder_body = post_json(
        &app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": intruder_enrollment,
            "platform": "macos",
        }),
        None,
        None,
    )
    .await;
    World {
        access_token: body["accessToken"].as_str().unwrap().to_string(),
        org_b_access_token: intruder_body["accessToken"].as_str().unwrap().to_string(),
        app,
        db,
        org_a,
        org_b,
        user_id: user,
        org_b_user_id: intruder,
        _guard: guard,
    }
}

async fn request(
    app: &Router,
    method: &str,
    path: &str,
    token: Option<&str>,
    body: Option<Value>,
    idempotency_key: Option<&str>,
) -> (StatusCode, Value) {
    let mut builder = Request::builder().method(method).uri(path);
    if let Some(token) = token {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
    }
    if let Some(key) = idempotency_key {
        builder = builder.header("idempotency-key", key);
    }
    let request = match body {
        Some(json) => builder
            .header(header::CONTENT_TYPE, "application/json")
            .body(Body::from(json.to_string()))
            .unwrap(),
        None => builder.body(Body::empty()).unwrap(),
    };
    let response = app.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap();
    let value = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap()
    };
    (status, value)
}

async fn request_for_org(
    app: &Router,
    method: &str,
    path: &str,
    token: &str,
    organization_id: Uuid,
    body: Option<Value>,
    idempotency_key: Option<&str>,
) -> (StatusCode, Value) {
    let mut builder = Request::builder()
        .method(method)
        .uri(path)
        .header(header::AUTHORIZATION, format!("Bearer {token}"))
        .header("x-ksef-organization", organization_id.to_string());
    if let Some(key) = idempotency_key {
        builder = builder.header("idempotency-key", key);
    }
    let request = match body {
        Some(json) => builder
            .header(header::CONTENT_TYPE, "application/json")
            .body(Body::from(json.to_string()))
            .unwrap(),
        None => builder.body(Body::empty()).unwrap(),
    };
    let response = app.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap();
    let value = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap()
    };
    (status, value)
}

async fn post_json(
    app: &Router,
    path: &str,
    body: &Value,
    token: Option<&str>,
    idempotency_key: Option<&str>,
) -> Value {
    let (status, value) = request(
        app,
        "POST",
        path,
        token,
        Some(body.clone()),
        idempotency_key,
    )
    .await;
    assert!(status.is_success(), "POST {path} failed: {status} {value}");
    value
}

fn b64(bytes: &[u8]) -> String {
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

async fn access_token_for_role(world: &World, subject: &str, role: Role) -> String {
    let user = world.db.create_user(subject, subject).await.unwrap();
    world.db.add_member(world.org_a, user, role).await.unwrap();
    let enrollment = world.db.create_enrollment_token(user).await.unwrap();
    let token = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "ios",
        }),
        None,
        None,
    )
    .await;
    token["accessToken"].as_str().unwrap().to_string()
}

async fn seed_pending_reconciliation(world: &World, idempotency_key: &str) -> (String, String) {
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: format!("FV/2026/{idempotency_key}"),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some(idempotency_key),
    )
    .await;

    let (status, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{inbox}");
    let suggestion = inbox["suggestions"]
        .as_array()
        .and_then(|suggestions| suggestions.first())
        .expect("bank import should produce a reconciliation suggestion");
    (
        suggestion["id"].as_str().unwrap().to_string(),
        suggestion["resourceVersion"].as_str().unwrap().to_string(),
    )
}

async fn seed_boundary_invoice(world: &World, invoice_number: &str) -> (Uuid, String) {
    let invoice_id = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Money Boundary".into(),
                counterparty_nip: None,
                invoice_number: invoice_number.into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    let (status, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{detail}");
    (
        invoice_id,
        detail["resourceVersion"].as_str().unwrap().to_string(),
    )
}

async fn force_audit_insert_failure(db: &Db) {
    sqlx::raw_sql(
        r#"
        create function fail_audit_insert() returns trigger
        language plpgsql as $$
        begin
            raise exception 'forced audit insert failure';
        end
        $$;
        create trigger audit_events_force_failure
        before insert on audit_events
        for each row execute function fail_audit_insert();
        "#,
    )
    .execute(db.pool())
    .await
    .unwrap();
}

#[tokio::test]
async fn financial_idempotency_replays_exact_manual_command_and_rejects_changed_body() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/MANUAL/BODY").await;
    let body = serde_json::json!({
        "invoiceID": invoice_id.to_string(),
        "amount": {"amount": "40.00", "currency": "PLN"},
        "method": "cash",
        "note": "counter payment",
        "expectedResourceVersion": resource_version,
    });

    let first = post_json(
        &world.app,
        "/v1/settlements/manual",
        &body,
        Some(&world.access_token),
        Some("financial-idempotency-manual-body"),
    )
    .await;
    let replay = post_json(
        &world.app,
        "/v1/settlements/manual",
        &body,
        Some(&world.access_token),
        Some("financial-idempotency-manual-body"),
    )
    .await;
    assert_eq!(replay, first);

    let audit_count: i64 = sqlx::query_scalar(
        "select count(*) from audit_events
         where organization_id = $1 and action = 'settlement.manual'",
    )
    .bind(world.org_a)
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert_eq!(audit_count, 1, "exact replay must not duplicate audit");

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "20.00", "currency": "PLN"},
            "method": "cash",
            "note": "counter payment",
            "expectedResourceVersion": resource_version,
        })),
        Some("financial-idempotency-manual-body"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
    assert!(!problem
        .to_string()
        .contains(first["settlementEventID"].as_str().unwrap()));

    let (_, invoice) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(invoice["openAmount"]["amount"], "60.00");
    assert_eq!(invoice["settlements"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn financial_idempotency_manual_replay_returns_original_outcome_after_later_mutation() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/MANUAL/ORIGINAL").await;
    let first_body = serde_json::json!({
        "invoiceID": invoice_id.to_string(),
        "amount": {"amount": "40.00", "currency": "PLN"},
        "method": "cash",
        "expectedResourceVersion": resource_version,
    });
    let first = post_json(
        &world.app,
        "/v1/settlements/manual",
        &first_body,
        Some(&world.access_token),
        Some("financial-idempotency-manual-original"),
    )
    .await;
    post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "10.00", "currency": "PLN"},
            "method": "card",
            "expectedResourceVersion": first["resourceVersion"],
        }),
        Some(&world.access_token),
        Some("financial-idempotency-manual-later"),
    )
    .await;

    let replay = post_json(
        &world.app,
        "/v1/settlements/manual",
        &first_body,
        Some(&world.access_token),
        Some("financial-idempotency-manual-original"),
    )
    .await;
    assert_eq!(replay, first);
}

#[tokio::test]
async fn financial_idempotency_reversal_replay_returns_original_outcome_after_later_mutation() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/REVERSE/ORIGINAL").await;
    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        }),
        Some(&world.access_token),
        Some("financial-idempotency-reverse-seed"),
    )
    .await;
    let settlement_id = settled["settlementEventID"].as_str().unwrap();
    let reverse_body = serde_json::json!({
        "reason": "wrong invoice",
        "expectedResourceVersion": settled["resourceVersion"],
    });
    let reversed = post_json(
        &world.app,
        &format!("/v1/settlements/{settlement_id}/reverse"),
        &reverse_body,
        Some(&world.access_token),
        Some("financial-idempotency-reverse-original"),
    )
    .await;
    post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "10.00", "currency": "PLN"},
            "method": "card",
            "expectedResourceVersion": reversed["resourceVersion"],
        }),
        Some(&world.access_token),
        Some("financial-idempotency-reverse-later"),
    )
    .await;

    let replay = post_json(
        &world.app,
        &format!("/v1/settlements/{settlement_id}/reverse"),
        &reverse_body,
        Some(&world.access_token),
        Some("financial-idempotency-reverse-original"),
    )
    .await;
    assert_eq!(replay, reversed);
}

#[tokio::test]
async fn financial_idempotency_rejects_cross_resource_replay_without_leaking_prior_result() {
    let world = setup().await;
    let (invoice_a, version_a) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/MANUAL/RESOURCE/A").await;
    let (invoice_b, version_b) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/MANUAL/RESOURCE/B").await;
    let first = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_a.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": version_a,
        }),
        Some(&world.access_token),
        Some("financial-idempotency-manual-resource"),
    )
    .await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_b.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": version_b,
        })),
        Some("financial-idempotency-manual-resource"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
    let rendered = problem.to_string();
    assert!(!rendered.contains(first["settlementEventID"].as_str().unwrap()));
    assert!(!rendered.contains(&invoice_a.to_string()));

    let (_, invoice) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_b}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(invoice["openAmount"]["amount"], "100.00");
    assert!(invoice["settlements"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn financial_idempotency_rejects_actor_change() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/MANUAL/ACTOR").await;
    let body = serde_json::json!({
        "invoiceID": invoice_id.to_string(),
        "amount": {"amount": "40.00", "currency": "PLN"},
        "method": "cash",
        "expectedResourceVersion": resource_version,
    });
    post_json(
        &world.app,
        "/v1/settlements/manual",
        &body,
        Some(&world.access_token),
        Some("financial-idempotency-manual-actor"),
    )
    .await;
    let other_owner =
        access_token_for_role(&world, "financial-idempotency-other-owner", Role::Owner).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&other_owner),
        Some(body),
        Some("financial-idempotency-manual-actor"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
}

#[tokio::test]
async fn financial_idempotency_rejects_changed_bank_import_content() {
    let world = setup().await;
    let camt = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let mt940 = include_bytes!("../../../tests/fixtures/banking/mt940-basic.sta");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(camt),
        }),
        Some(&world.access_token),
        Some("financial-idempotency-import-content"),
    )
    .await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/bank-imports",
        Some(&world.access_token),
        Some(serde_json::json!({
            "formatHint": "mt940",
            "contentBase64": b64(mt940),
        })),
        Some("financial-idempotency-import-content"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
    assert_eq!(
        world.db.count_bank_transactions(world.org_a).await.unwrap(),
        2
    );
}

#[tokio::test]
async fn financial_idempotency_rejects_review_action_change() {
    let world = setup().await;
    let (suggestion_id, resource_version) =
        seed_pending_reconciliation(&world, "financial-idempotency-review-seed").await;
    let rejected = post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/reject"),
        &serde_json::json!({
            "expectedResourceVersion": resource_version,
            "reason": "not this invoice",
        }),
        Some(&world.access_token),
        Some("financial-idempotency-review-action"),
    )
    .await;
    assert_eq!(rejected["status"], "rejected");

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "expectedResourceVersion": resource_version,
        })),
        Some("financial-idempotency-review-action"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
}

#[tokio::test]
async fn financial_idempotency_key_is_bound_across_financial_command_kinds() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/IDEMPOTENCY/CROSS/KIND").await;
    post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        }),
        Some(&world.access_token),
        Some("financial-idempotency-cross-kind"),
    )
    .await;

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/bank-imports",
        Some(&world.access_token),
        Some(serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        })),
        Some("financial-idempotency-cross-kind"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{problem}");
    assert_eq!(problem["code"], "RESOURCE_VERSION_CONFLICT");
    assert_eq!(
        world.db.count_bank_transactions(world.org_a).await.unwrap(),
        0
    );
}

#[tokio::test]
async fn financial_idempotency_key_is_independent_across_organizations() {
    let world = setup().await;
    let (invoice_a, version_a) = seed_boundary_invoice(&world, "FV/IDEMPOTENCY/ORG/A").await;
    let invoice_b = world
        .db
        .upsert_invoice(
            world.org_b,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Other Organization".into(),
                counterparty_nip: None,
                invoice_number: "FV/IDEMPOTENCY/ORG/B".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    let mut org_b_tx = world.db.org_tx(world.org_b).await.unwrap();
    let version_b: i64 = sqlx::query_scalar(
        "select resource_version from invoices
         where organization_id = $1 and id = $2",
    )
    .bind(world.org_b)
    .bind(invoice_b)
    .fetch_one(&mut *org_b_tx)
    .await
    .unwrap();
    org_b_tx.commit().await.unwrap();

    let first = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_a.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": version_a,
        }),
        Some(&world.access_token),
        Some("financial-idempotency-cross-org"),
    )
    .await;
    let (status, second) = request_for_org(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        &world.org_b_access_token,
        world.org_b,
        Some(serde_json::json!({
            "invoiceID": invoice_b.to_string(),
            "amount": {"amount": "25.00", "currency": "PLN"},
            "method": "card",
            "expectedResourceVersion": version_b.to_string(),
        })),
        Some("financial-idempotency-cross-org"),
    )
    .await;

    assert_eq!(status, StatusCode::OK, "{second}");
    assert_eq!(second["invoiceID"], invoice_b.to_string());
    assert_ne!(second["settlementEventID"], first["settlementEventID"]);
    assert!(!second.to_string().contains(&invoice_a.to_string()));

    let binding_count: i64 = sqlx::query_scalar(
        "select count(*) from financial_idempotency_commands
         where idempotency_key = 'financial-idempotency-cross-org'",
    )
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert_eq!(binding_count, 2);
}

#[tokio::test]
async fn atomic_audit_failure_rolls_back_manual_settlement() {
    let world = setup().await;
    let (invoice_id, resource_version) =
        seed_boundary_invoice(&world, "FV/AUDIT/ROLLBACK/MANUAL").await;
    force_audit_insert_failure(&world.db).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        })),
        Some("audit-rollback-manual"),
    )
    .await;

    assert_eq!(status, StatusCode::SERVICE_UNAVAILABLE, "{problem}");
    let (_, invoice) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(invoice["openAmount"]["amount"], "100.00");
    assert_eq!(invoice["resourceVersion"], resource_version);
    assert!(invoice["settlements"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn atomic_audit_failure_rolls_back_bank_import() {
    let world = setup().await;
    force_audit_insert_failure(&world.db).await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/bank-imports",
        Some(&world.access_token),
        Some(serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        })),
        Some("audit-rollback-bank-import"),
    )
    .await;

    assert_eq!(status, StatusCode::SERVICE_UNAVAILABLE, "{problem}");
    let import_count: i64 = sqlx::query_scalar("select count(*) from bank_imports")
        .fetch_one(world.db.pool())
        .await
        .unwrap();
    let transaction_count: i64 = sqlx::query_scalar("select count(*) from bank_transactions")
        .fetch_one(world.db.pool())
        .await
        .unwrap();
    assert_eq!(import_count, 0);
    assert_eq!(transaction_count, 0);
}

#[tokio::test]
async fn atomic_audit_failure_rolls_back_reconciliation_review() {
    let world = setup().await;
    let (suggestion_id, resource_version) =
        seed_pending_reconciliation(&world, "audit-rollback-review-seed").await;
    let (_, inbox_before) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestion = inbox_before["suggestions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|suggestion| suggestion["id"] == suggestion_id)
        .unwrap();
    let invoice_id = suggestion["invoiceID"].as_str().unwrap();
    let bank_transaction_id = suggestion["bankTransactionID"].as_str().unwrap();
    force_audit_insert_failure(&world.db).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "expectedResourceVersion": resource_version,
            "amount": {"amount": "40.00", "currency": "PLN"},
        })),
        Some("audit-rollback-review"),
    )
    .await;

    assert_eq!(status, StatusCode::SERVICE_UNAVAILABLE, "{problem}");
    let (_, invoice) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let (_, bank_transaction) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{bank_transaction_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(invoice["openAmount"]["amount"], "123.45");
    assert_eq!(bank_transaction["availableAmount"]["amount"], "123.45");
    let (_, inbox_after) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(inbox_after["suggestions"]
        .as_array()
        .unwrap()
        .iter()
        .any(|suggestion| suggestion["id"] == suggestion_id));
}

#[tokio::test]
async fn atomic_audit_records_actor_and_resource_identity() {
    let world = setup().await;
    let (invoice_id, resource_version) = seed_boundary_invoice(&world, "FV/AUDIT/IDENTITY").await;
    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        }),
        Some(&world.access_token),
        Some("audit-identity-manual"),
    )
    .await;

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let event = audit["events"]
        .as_array()
        .unwrap()
        .iter()
        .find(|event| event["action"] == "settlement.manual")
        .expect("settlement.manual audit event");
    assert_eq!(event["actorUserID"], world.user_id.to_string());
    assert_eq!(event["resourceType"], "invoice");
    assert_eq!(event["resourceID"], invoice_id.to_string());
    assert_eq!(
        event["detail"]["settlementEventID"],
        settled["settlementEventID"]
    );
}

#[tokio::test]
async fn money_boundary_rejects_fractional_cent_amount() {
    let world = setup().await;
    let (invoice_id, resource_version) = seed_boundary_invoice(&world, "FV/MONEY/FRACTIONAL").await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "0.005", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        })),
        Some("money-boundary-fractional"),
    )
    .await;

    assert_eq!(status, StatusCode::BAD_REQUEST, "{problem}");
    assert_eq!(problem["code"], "invalidRequest");
    assert_eq!(
        problem["detail"],
        "amount.amount must be exactly representable as numeric(18,2)"
    );
}

#[tokio::test]
async fn money_boundary_rejects_numeric_overflow() {
    let world = setup().await;
    let (invoice_id, resource_version) = seed_boundary_invoice(&world, "FV/MONEY/OVERFLOW").await;

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {
                "amount": "10000000000000000.00",
                "currency": "PLN"
            },
            "method": "cash",
            "expectedResourceVersion": resource_version,
            "allowOverpayment": true,
        })),
        Some("money-boundary-overflow"),
    )
    .await;

    assert_eq!(status, StatusCode::BAD_REQUEST, "{problem}");
    assert_eq!(problem["code"], "invalidRequest");
    assert_eq!(
        problem["detail"],
        "amount.amount must be exactly representable as numeric(18,2)"
    );
}

#[tokio::test]
async fn money_boundary_response_matches_persisted_quantized_amount() {
    let world = setup().await;
    let (invoice_id, resource_version) = seed_boundary_invoice(&world, "FV/MONEY/NORMALIZED").await;

    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "1.230", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": resource_version,
        }),
        Some(&world.access_token),
        Some("money-boundary-normalized"),
    )
    .await;
    let event_id = Uuid::parse_str(settled["settlementEventID"].as_str().unwrap()).unwrap();
    let persisted: String =
        sqlx::query_scalar("select amount::text from settlement_events where id = $1")
            .bind(event_id)
            .fetch_one(world.db.pool())
            .await
            .unwrap();

    assert_eq!(persisted, "1.23");
    assert_eq!(settled["amount"]["amount"], persisted);
    assert_eq!(settled["openAmount"]["amount"], "98.77");
}

#[tokio::test]
async fn money_boundary_rejects_reconciliation_currency_mismatch() {
    let world = setup().await;
    let (suggestion_id, resource_version) =
        seed_pending_reconciliation(&world, "money-boundary-currency").await;

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "expectedResourceVersion": resource_version,
            "amount": {"amount": "40.00", "currency": "EUR"},
        })),
        Some("money-boundary-currency"),
    )
    .await;

    assert_eq!(status, StatusCode::BAD_REQUEST, "{problem}");
    assert_eq!(problem["code"], "invalidRequest");
    assert_eq!(
        problem["detail"],
        "amount.currency must match bank transaction and invoice currency"
    );
    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(inbox["suggestions"]
        .as_array()
        .unwrap()
        .iter()
        .any(|suggestion| suggestion["id"] == suggestion_id));
}

#[tokio::test]
async fn viewer_cannot_create_bank_import() {
    let world = setup().await;
    let viewer_token =
        access_token_for_role(&world, "viewer-bank-import-create", Role::Viewer).await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");

    let (status, problem) = request(
        &world.app,
        "POST",
        "/v1/bank-imports",
        Some(&viewer_token),
        Some(serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        })),
        Some("viewer-bank-import-create"),
    )
    .await;

    assert_eq!(status, StatusCode::FORBIDDEN, "{problem}");
    assert_eq!(problem["code"], "notAuthorized");
    assert_eq!(problem["detail"], "Capability bank_import.create required");
}

#[tokio::test]
async fn viewer_cannot_reverse_bank_import() {
    let world = setup().await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let imported = post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("owner-bank-import-for-viewer-reverse"),
    )
    .await;
    let viewer_token =
        access_token_for_role(&world, "viewer-bank-import-reverse", Role::Viewer).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!(
            "/v1/bank-imports/{}/reverse",
            imported["id"].as_str().unwrap()
        ),
        Some(&viewer_token),
        Some(serde_json::json!({ "reason": "not authorized" })),
        Some("viewer-bank-import-reverse"),
    )
    .await;

    assert_eq!(status, StatusCode::FORBIDDEN, "{problem}");
    assert_eq!(problem["code"], "notAuthorized");
    assert_eq!(problem["detail"], "Capability settlement.reverse required");
}

#[tokio::test]
async fn viewer_cannot_confirm_reconciliation_suggestion() {
    let world = setup().await;
    let (suggestion_id, resource_version) =
        seed_pending_reconciliation(&world, "viewer-confirm-seed").await;
    let viewer_token =
        access_token_for_role(&world, "viewer-reconciliation-confirm", Role::Viewer).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&viewer_token),
        Some(serde_json::json!({
            "expectedResourceVersion": resource_version,
        })),
        Some("viewer-reconciliation-confirm"),
    )
    .await;

    assert_eq!(status, StatusCode::FORBIDDEN, "{problem}");
    assert_eq!(problem["code"], "notAuthorized");
    assert_eq!(
        problem["detail"],
        "Capability reconciliation.review required"
    );
}

#[tokio::test]
async fn viewer_cannot_reject_reconciliation_suggestion() {
    let world = setup().await;
    let (suggestion_id, resource_version) =
        seed_pending_reconciliation(&world, "viewer-reject-seed").await;
    let viewer_token =
        access_token_for_role(&world, "viewer-reconciliation-reject", Role::Viewer).await;

    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/reject"),
        Some(&viewer_token),
        Some(serde_json::json!({
            "expectedResourceVersion": resource_version,
        })),
        Some("viewer-reconciliation-reject"),
    )
    .await;

    assert_eq!(status, StatusCode::FORBIDDEN, "{problem}");
    assert_eq!(problem["code"], "notAuthorized");
    assert_eq!(
        problem["detail"],
        "Capability reconciliation.review required"
    );
}

/// Mutate jobs under the worker role (FORCE RLS blocks bare pool updates).
async fn worker_exec(db: &Db, sql: &str, job_id: Uuid) {
    let mut tx = db.worker_tx().await.unwrap();
    sqlx::query(sql)
        .bind(job_id)
        .execute(&mut *tx)
        .await
        .unwrap();
    tx.commit().await.unwrap();
}

async fn worker_exec_payload(db: &Db, job_id: Uuid, payload: Value) {
    let mut tx = db.worker_tx().await.unwrap();
    sqlx::query("update jobs set payload = $2 where id = $1")
        .bind(job_id)
        .bind(payload)
        .execute(&mut *tx)
        .await
        .unwrap();
    tx.commit().await.unwrap();
}

async fn worker_scalar_string(db: &Db, sql: &str, job_id: Uuid) -> String {
    let mut tx = db.worker_tx().await.unwrap();
    let value: String = sqlx::query_scalar(sql)
        .bind(job_id)
        .fetch_one(&mut *tx)
        .await
        .unwrap();
    tx.commit().await.unwrap();
    value
}

async fn tenant_jobs_by_key_as_app(
    db: &Db,
    organization_id: Uuid,
    kind: &str,
    idempotency_key: &str,
) -> Vec<(Uuid, Uuid, Value)> {
    let mut tx = db.pool().begin().await.unwrap();
    sqlx::query("set local role ksefolio_app")
        .execute(&mut *tx)
        .await
        .unwrap();
    sqlx::query("select set_config('app.organization_id', $1, true)")
        .bind(organization_id.to_string())
        .execute(&mut *tx)
        .await
        .unwrap();
    let rows = sqlx::query_as(
        "select id, organization_id, payload from jobs
         where kind = $1 and idempotency_key = $2",
    )
    .bind(kind)
    .bind(idempotency_key)
    .fetch_all(&mut *tx)
    .await
    .unwrap();
    tx.commit().await.unwrap();
    rows
}

/// Count job_attempts under FORCE RLS as non-bypass role `ksefolio_app`.
async fn count_job_attempts_as_app(db: &Db, organization_id: Uuid, job_id: Uuid) -> i64 {
    let mut tx = db.pool().begin().await.unwrap();
    sqlx::query("set local role ksefolio_app")
        .execute(&mut *tx)
        .await
        .unwrap();
    sqlx::query("select set_config('app.organization_id', $1, true)")
        .bind(organization_id.to_string())
        .execute(&mut *tx)
        .await
        .unwrap();
    let n: i64 = sqlx::query_scalar("select count(*) from job_attempts where job_id = $1")
        .bind(job_id)
        .fetch_one(&mut *tx)
        .await
        .unwrap();
    tx.commit().await.unwrap();
    n
}

#[tokio::test]
async fn importing_the_same_statement_twice_does_not_duplicate_transactions() {
    let world = setup().await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let body = serde_json::json!({
        "formatHint": "camt.053",
        "contentBase64": b64(source),
    });

    let first = post_json(
        &world.app,
        "/v1/bank-imports",
        &body,
        Some(&world.access_token),
        Some("import-key-1"),
    )
    .await;
    let second = post_json(
        &world.app,
        "/v1/bank-imports",
        &body,
        Some(&world.access_token),
        Some("import-key-2"),
    )
    .await;

    assert_eq!(first["id"], second["id"]);
    assert_eq!(first["sourceSha256"], second["sourceSha256"]);
    assert_eq!(
        world.db.count_bank_transactions(world.org_a).await.unwrap(),
        2
    );

    // Same idempotency key replays the stored response.
    let replay = post_json(
        &world.app,
        "/v1/bank-imports",
        &body,
        Some(&world.access_token),
        Some("import-key-1"),
    )
    .await;
    assert_eq!(replay["id"], first["id"]);
    assert_eq!(
        world.db.count_bank_transactions(world.org_a).await.unwrap(),
        2
    );
}

#[tokio::test]
async fn confirm_allocates_conservatively_and_stale_version_conflicts() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-confirm"),
    )
    .await;

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestions = inbox["suggestions"].as_array().unwrap();
    assert!(
        !suggestions.is_empty(),
        "engine should propose at least one suggestion: {inbox}"
    );
    let suggestion = &suggestions[0];
    let suggestion_id = suggestion["id"].as_str().unwrap();
    let version = suggestion["resourceVersion"].as_str().unwrap();

    let confirmed = post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        &serde_json::json!({ "expectedResourceVersion": version }),
        Some(&world.access_token),
        Some("confirm-1"),
    )
    .await;
    assert_eq!(confirmed["status"], "confirmed");

    // Allocation conservation: invoice open amount reduced; change_log appended.
    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{}", suggestion["invoiceID"].as_str().unwrap()),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail["openAmount"]["amount"], "0.00");
    assert_eq!(detail["paymentState"], "paid");
    assert_eq!(detail["settlements"].as_array().unwrap().len(), 1);

    let (_, changes) = request(
        &world.app,
        "GET",
        "/v1/client/changes",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(changes["changes"]
        .as_array()
        .unwrap()
        .iter()
        .any(|c| c["payload"]["paymentState"] == "paid"));

    // Stale confirm → conflict (no last-write-wins).
    let (status, body) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({ "expectedResourceVersion": version })),
        Some("confirm-stale"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(body["code"], "RESOURCE_VERSION_CONFLICT");

    // Idempotent replay of the successful confirm.
    let replay = post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        &serde_json::json!({ "expectedResourceVersion": version }),
        Some(&world.access_token),
        Some("confirm-1"),
    )
    .await;
    assert_eq!(replay["status"], "confirmed");
}

#[tokio::test]
async fn bank_import_reverse_restores_balances_and_is_idempotent() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let imported = post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-reverse"),
    )
    .await;
    let import_id = imported["id"].as_str().unwrap();

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestions = inbox["suggestions"].as_array().unwrap();
    assert!(!suggestions.is_empty());
    let suggestion = &suggestions[0];
    let suggestion_id = suggestion["id"].as_str().unwrap();
    let invoice_id = suggestion["invoiceID"].as_str().unwrap().to_string();
    let version = suggestion["resourceVersion"].as_str().unwrap();

    post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        &serde_json::json!({ "expectedResourceVersion": version }),
        Some(&world.access_token),
        Some("confirm-before-reverse"),
    )
    .await;

    let (_, detail_paid) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_paid["paymentState"], "paid");
    assert_eq!(detail_paid["openAmount"]["amount"], "0.00");

    let reversed = post_json(
        &world.app,
        &format!("/v1/bank-imports/{import_id}/reverse"),
        &serde_json::json!({ "reason": "statement recalled" }),
        Some(&world.access_token),
        Some("reverse-1"),
    )
    .await;
    assert_eq!(reversed["status"], "reversed");
    assert_eq!(reversed["id"], import_id);

    let (_, detail_restored) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_restored["openAmount"]["amount"], "123.45");
    assert_eq!(detail_restored["paymentState"], "unpaid");
    let settlements = detail_restored["settlements"].as_array().unwrap();
    assert_eq!(settlements.len(), 2);
    assert!(settlements.iter().any(|s| s["kind"] == "allocation"));
    assert!(settlements.iter().any(|s| s["kind"] == "reversal"));

    let (_, inbox_after) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(inbox_after["suggestions"].as_array().unwrap().is_empty());

    let (_, txs) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    // Transactions remain (audit); available value cleared → unmatched total zero.
    assert_eq!(txs["transactions"].as_array().unwrap().len(), 2);

    let (_, dash) = request(
        &world.app,
        "GET",
        "/v1/dashboard",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(dash["unmatchedBankTransactionTotal"]["amount"], "0.00");
    assert_eq!(dash["reconciliationPendingCount"], 0);

    // Idempotent reverse with the same key.
    let replay = post_json(
        &world.app,
        &format!("/v1/bank-imports/{import_id}/reverse"),
        &serde_json::json!({ "reason": "statement recalled" }),
        Some(&world.access_token),
        Some("reverse-1"),
    )
    .await;
    assert_eq!(replay["status"], "reversed");
    assert_eq!(replay["resourceVersion"], reversed["resourceVersion"]);

    // Second reverse with a new key still returns reversed (no double undo).
    let again = post_json(
        &world.app,
        &format!("/v1/bank-imports/{import_id}/reverse"),
        &serde_json::json!({}),
        Some(&world.access_token),
        Some("reverse-2"),
    )
    .await;
    assert_eq!(again["status"], "reversed");

    let (_, detail_stable) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_stable["openAmount"]["amount"], "123.45");
    assert_eq!(detail_stable["settlements"].as_array().unwrap().len(), 2);
}

#[tokio::test]
async fn cross_tenant_bank_import_and_inbox_are_isolated() {
    let world = setup().await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("org-a-import"),
    )
    .await;

    // Org B has zero visibility into org A's transactions (RLS + org scoping).
    assert_eq!(
        world.db.count_bank_transactions(world.org_b).await.unwrap(),
        0
    );

    let builder = Request::builder()
        .method("GET")
        .uri("/v1/reconciliation/inbox")
        .header(
            header::AUTHORIZATION,
            format!("Bearer {}", world.access_token),
        )
        .header("x-ksef-organization", world.org_b.to_string());
    let response = world
        .app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn bank_import_emits_change_feed_and_list_is_org_scoped() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-feed"),
    )
    .await;

    let (_, changes) = request(
        &world.app,
        "GET",
        "/v1/client/changes",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let rows = changes["changes"].as_array().unwrap();
    assert!(
        rows.iter().any(|c| c["resourceType"] == "bankTransaction"
            && c["operation"] == "upsert"
            && c["payload"]["credit"] == true),
        "expected bankTransaction upsert: {changes}"
    );
    assert!(
        rows.iter().any(|c| c["resourceType"] == "suggestion"
            && c["operation"] == "upsert"
            && c["payload"]["bankTransactionID"].is_string()),
        "expected suggestion upsert: {changes}"
    );

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions?limit=50",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let txs = page["transactions"].as_array().unwrap();
    assert!(!txs.is_empty(), "list should return imported txs: {page}");
    assert_eq!(txs[0]["organizationID"], world.org_a.to_string());

    let bank_id = txs[0]["id"].as_str().unwrap();
    let (detail_status, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{bank_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_status, StatusCode::OK, "{detail}");
    assert_eq!(detail["id"], bank_id);
    assert_eq!(detail["organizationID"], world.org_a.to_string());
    assert_eq!(detail["bookingDate"], txs[0]["bookingDate"]);
    assert_eq!(detail["amount"], txs[0]["amount"]);

    let (missing_status, missing) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{}", Uuid::new_v4()),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(missing_status, StatusCode::NOT_FOUND, "{missing}");

    let builder = Request::builder()
        .method("GET")
        .uri(format!("/v1/bank-transactions/{bank_id}"))
        .header(
            header::AUTHORIZATION,
            format!("Bearer {}", world.access_token),
        )
        .header("x-ksef-organization", world.org_b.to_string());
    let cross = world
        .app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(cross.status(), StatusCode::FORBIDDEN);

    // Cross-tenant: org B header with org A token → forbidden; org B has empty list
    // when authenticated as org B owner would require a second token — RLS count is enough.
    assert_eq!(
        world.db.count_bank_transactions(world.org_b).await.unwrap(),
        0
    );

    let builder = Request::builder()
        .method("GET")
        .uri("/v1/bank-transactions")
        .header(
            header::AUTHORIZATION,
            format!("Bearer {}", world.access_token),
        )
        .header("x-ksef-organization", world.org_b.to_string());
    let response = world
        .app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::FORBIDDEN);

    // Confirm emits suggestion tombstone + bankTransaction upsert (available_amount).
    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestion = &inbox["suggestions"].as_array().unwrap()[0];
    let suggestion_id = suggestion["id"].as_str().unwrap();
    let version = suggestion["resourceVersion"].as_str().unwrap();
    post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        &serde_json::json!({ "expectedResourceVersion": version }),
        Some(&world.access_token),
        Some("confirm-feed"),
    )
    .await;

    let (_, after) = request(
        &world.app,
        "GET",
        &format!(
            "/v1/client/changes?cursor={}",
            changes["nextCursor"].as_str().unwrap()
        ),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let after_rows = after["changes"].as_array().unwrap();
    assert!(
        after_rows.iter().any(|c| c["resourceType"] == "suggestion"
            && c["resourceID"] == suggestion_id
            && c["operation"] == "delete"),
        "expected suggestion tombstone: {after}"
    );
    assert!(
        after_rows
            .iter()
            .any(|c| c["resourceType"] == "bankTransaction" && c["operation"] == "upsert"),
        "expected bankTransaction upsert after allocation: {after}"
    );
}

#[tokio::test]
async fn dashboard_overview_totals_and_cross_tenant_isolation() {
    let world = setup().await;
    let today = chrono::Utc::now().date_naive();
    let overdue = today - chrono::Duration::days(10);
    let due_soon = today + chrono::Duration::days(3);
    let far = today + chrono::Duration::days(30);

    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Buyer Overdue".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/R/1".into(),
                ksef_number: Some("5260250274-20260701-DASH00000001-AA".into()),
                issue_date: overdue,
                due_date: Some(overdue),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Buyer Open".into(),
                counterparty_nip: Some("1111111112".into()),
                invoice_number: "FV/R/2".into(),
                ksef_number: Some("5260250274-20260701-DASH00000002-AA".into()),
                issue_date: today,
                due_date: Some(far),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(5000, 2),
                vat_amount: None,
                open_amount: Decimal::new(5000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    // Matches camt053-basic remittance so import creates a pending suggestion.
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: Some(far),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Payable,
                counterparty_name: "Supplier Soon".into(),
                counterparty_nip: Some("3333333333".into()),
                invoice_number: "FV/P/1".into(),
                ksef_number: Some("5260250274-20260701-DASH00000003-AA".into()),
                issue_date: today,
                due_date: Some(due_soon),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(2000, 2),
                vat_amount: None,
                open_amount: Decimal::new(2000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Payable,
                counterparty_name: "Supplier Later".into(),
                counterparty_nip: Some("3333333334".into()),
                invoice_number: "FV/P/2".into(),
                ksef_number: Some("5260250274-20260701-DASH00000004-AA".into()),
                issue_date: today,
                due_date: Some(far),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(8000, 2),
                vat_amount: None,
                open_amount: Decimal::new(8000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    // Org B noise must not leak into org A's dashboard.
    world
        .db
        .upsert_invoice(
            world.org_b,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Other Org".into(),
                counterparty_nip: None,
                invoice_number: "FV/OTHER".into(),
                ksef_number: Some("0000000000-20260701-OTHER0000001-AA".into()),
                issue_date: today,
                due_date: Some(overdue),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(999999, 2),
                vat_amount: None,
                open_amount: Decimal::new(999999, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("dash-import"),
    )
    .await;

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let pending = inbox["suggestions"].as_array().unwrap().len() as i64;

    let (status, dash) = request(
        &world.app,
        "GET",
        "/v1/dashboard",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{dash}");
    assert_eq!(dash["dueSoonDays"], 7);
    // 100 + 50 + 123.45 open receivables
    assert_eq!(dash["receivablesTotal"]["amount"], "273.45");
    assert_eq!(dash["receivablesOverdueTotal"]["amount"], "100.00");
    assert_eq!(dash["payablesTotal"]["amount"], "100.00");
    assert_eq!(dash["payablesDueSoonTotal"]["amount"], "20.00");
    assert_eq!(dash["reconciliationPendingCount"], pending);
    assert!(pending > 0);
    // camt053-basic: 123.45 CRDT + 50.00 DBIT still fully available
    assert_eq!(dash["unmatchedBankTransactionTotal"]["amount"], "173.45");
    assert_eq!(dash["ksefSync"]["status"], "unknown");
    assert!(dash["ksefSync"]["lastSuccessAt"].is_null());
    assert_eq!(dash["bankImport"]["status"], "known");
    assert!(dash["bankImport"]["lastSuccessAt"].is_string());

    // Header for org B is forbidden for this session (membership check).
    let builder = Request::builder()
        .method("GET")
        .uri("/v1/dashboard")
        .header(
            header::AUTHORIZATION,
            format!("Bearer {}", world.access_token),
        )
        .header("x-ksef-organization", world.org_b.to_string());
    let response = world
        .app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::FORBIDDEN);

    // Direct DB projection for org B must not see org A's books.
    let other = world.db.dashboard_overview(world.org_b).await.unwrap();
    assert_eq!(other["receivablesTotal"]["amount"], "9999.99");
    assert_eq!(other["payablesTotal"]["amount"], "0.00");
    assert_eq!(other["reconciliationPendingCount"], 0);
}

#[tokio::test]
async fn aging_report_buckets_and_member_role_change() {
    let world = setup().await;
    let today = chrono::Utc::now().date_naive();

    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Not Due".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/A/1".into(),
                ksef_number: Some("5260250274-20260701-AGE000000001-AA".into()),
                issue_date: today,
                due_date: Some(today + chrono::Duration::days(14)),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Over 90".into(),
                counterparty_nip: Some("1111111112".into()),
                invoice_number: "FV/A/2".into(),
                ksef_number: Some("5260250274-20260701-AGE000000002-AA".into()),
                issue_date: today - chrono::Duration::days(120),
                due_date: Some(today - chrono::Duration::days(100)),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(5000, 2),
                vat_amount: None,
                open_amount: Decimal::new(5000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Payable,
                counterparty_name: "Pay 1-30".into(),
                counterparty_nip: Some("3333333333".into()),
                invoice_number: "FV/P/A1".into(),
                ksef_number: Some("5260250274-20260701-AGE000000003-AA".into()),
                issue_date: today - chrono::Duration::days(20),
                due_date: Some(today - chrono::Duration::days(10)),
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(2500, 2),
                vat_amount: None,
                open_amount: Decimal::new(2500, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let (status, aging) = request(
        &world.app,
        "GET",
        "/v1/reports/aging",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{aging}");
    assert_eq!(aging["currency"], "PLN");
    assert_eq!(aging["receivables"]["total"], "150.00");
    assert_eq!(aging["payables"]["total"], "25.00");

    let recv = aging["receivables"]["buckets"].as_array().unwrap();
    assert_eq!(recv.len(), 5);
    assert_eq!(recv[0]["key"], "not_due");
    assert_eq!(recv[0]["amount"], "100.00");
    assert_eq!(recv[4]["key"], "over_90");
    assert_eq!(recv[4]["amount"], "50.00");
    let pay = aging["payables"]["buckets"].as_array().unwrap();
    assert_eq!(pay[1]["key"], "1_30");
    assert_eq!(pay[1]["amount"], "25.00");

    let (status, cash) = request(
        &world.app,
        "GET",
        "/v1/reports/cash-flow",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{cash}");
    assert_eq!(cash["currency"], "PLN");
    // +14d receivable → 8_14; overdue payables/receivables excluded.
    assert_eq!(cash["receivables"]["total"], "100.00");
    let cf_recv = cash["receivables"]["buckets"].as_array().unwrap();
    assert_eq!(cf_recv.len(), 4);
    assert_eq!(cf_recv[1]["key"], "8_14");
    assert_eq!(cf_recv[1]["amount"], "100.00");
    assert_eq!(cash["payables"]["total"], "0.00");

    let accountant = world
        .db
        .create_user("age-acct", "Aging Accountant")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, accountant, Role::Accountant)
        .await
        .unwrap();
    sqlx::query("update users set email = $2 where id = $1")
        .bind(accountant)
        .bind("acct@example.com")
        .execute(world.db.pool())
        .await
        .unwrap();

    let (status, members) = request(
        &world.app,
        "GET",
        &format!("/v1/organizations/{}/members", world.org_a),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{members}");
    let list = members["members"].as_array().unwrap();
    assert!(list.len() >= 2);
    assert!(list.iter().any(|m| {
        m["userID"] == accountant.to_string()
            && m["email"] == "acct@example.com"
            && m["role"] == "accountant"
    }));

    let (status, updated) = request(
        &world.app,
        "PUT",
        &format!("/v1/organizations/{}/members/{}", world.org_a, accountant),
        Some(&world.access_token),
        Some(serde_json::json!({ "role": "reviewer" })),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{updated}");
    assert_eq!(updated["role"], "reviewer");

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(
        audit["events"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["action"] == "organization.member.role_change"),
        "expected role_change audit: {audit}"
    );

    let owner_id = {
        let (_, members) = request(
            &world.app,
            "GET",
            &format!("/v1/organizations/{}/members", world.org_a),
            Some(&world.access_token),
            None,
            None,
        )
        .await;
        members["members"]
            .as_array()
            .unwrap()
            .iter()
            .find(|m| m["role"] == "owner")
            .unwrap()["userID"]
            .as_str()
            .unwrap()
            .to_string()
    };
    let (status, err) = request(
        &world.app,
        "PUT",
        &format!("/v1/organizations/{}/members/{}", world.org_a, owner_id),
        Some(&world.access_token),
        Some(serde_json::json!({ "role": "viewer" })),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{err}");
    assert_eq!(err["code"], "invalidRequest");
}

#[tokio::test]
async fn bank_import_enqueues_reconcile_job_and_handler_is_idempotent() {
    use ksefolio_job_runner::JOB_RECONCILE_ORG;

    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/JOB1".into(),
                ksef_number: Some("5260250274-20260701-000000000099-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    let imported = post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-job-1"),
    )
    .await;
    let import_id = imported["id"].as_str().unwrap();

    let job_count: i64 =
        sqlx::query_scalar("select count(*) from jobs where kind = $1 and idempotency_key = $2")
            .bind(JOB_RECONCILE_ORG)
            .bind(format!("reconcile_org:{}:{import_id}", world.org_a))
            .fetch_one(world.db.pool())
            .await
            .unwrap();
    assert_eq!(job_count, 1);

    // Second enqueue with the same key is a no-op (same row).
    let again = world
        .db
        .enqueue_job(
            world.org_a,
            JOB_RECONCILE_ORG,
            serde_json::json!({ "organizationId": world.org_a.to_string() }),
            &format!("reconcile_org:{}:{import_id}", world.org_a),
        )
        .await
        .unwrap();
    let still: i64 = sqlx::query_scalar("select count(*) from jobs where kind = $1")
        .bind(JOB_RECONCILE_ORG)
        .fetch_one(world.db.pool())
        .await
        .unwrap();
    assert_eq!(still, 1);
    let _ = again;

    let before: i64 = sqlx::query_scalar(
        "select count(*) from reconciliation_suggestions where organization_id = $1",
    )
    .bind(world.org_a)
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert!(before > 0);

    let payload = serde_json::json!({ "organizationId": world.org_a.to_string() });
    world
        .db
        .handle_job(JOB_RECONCILE_ORG, &payload)
        .await
        .unwrap();
    world
        .db
        .handle_job(JOB_RECONCILE_ORG, &payload)
        .await
        .unwrap();

    let after: i64 = sqlx::query_scalar(
        "select count(*) from reconciliation_suggestions where organization_id = $1",
    )
    .bind(world.org_a)
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert_eq!(before, after, "reconcile_org must be idempotent");
}

#[tokio::test]
async fn tenant_scoped_job_idempotency_is_independent_across_organizations() {
    use ksefolio_job_runner::{JOB_KSEF_SYNC, JOB_ORG_EXPORT, JOB_RECONCILE_ORG};

    let world = setup().await;
    let key = "shared-reconcile-key";
    let org_a_payload = serde_json::json!({
        "organizationId": world.org_a.to_string(),
        "source": "org-a",
    });
    let org_b_payload = serde_json::json!({
        "organizationId": world.org_b.to_string(),
        "source": "org-b",
    });

    let org_a_job = world
        .db
        .enqueue_job(world.org_a, JOB_RECONCILE_ORG, org_a_payload.clone(), key)
        .await
        .expect("enqueue org A job");
    let org_a_replay = world
        .db
        .enqueue_job(world.org_a, JOB_RECONCILE_ORG, org_a_payload.clone(), key)
        .await
        .expect("replay org A job");
    assert_eq!(org_a_replay, org_a_job);

    let org_b_job = world
        .db
        .enqueue_job(world.org_b, JOB_RECONCILE_ORG, org_b_payload.clone(), key)
        .await
        .expect("same kind/key must be independent in org B");
    assert_ne!(org_b_job, org_a_job);

    let org_a_rows =
        tenant_jobs_by_key_as_app(&world.db, world.org_a, JOB_RECONCILE_ORG, key).await;
    assert_eq!(org_a_rows, vec![(org_a_job, world.org_a, org_a_payload)]);

    let org_b_rows =
        tenant_jobs_by_key_as_app(&world.db, world.org_b, JOB_RECONCILE_ORG, key).await;
    assert_eq!(org_b_rows, vec![(org_b_job, world.org_b, org_b_payload)]);

    let (_, sync_a) = world
        .db
        .enqueue_sync_run(world.org_a, "shared-sync-key", Some(world.user_id))
        .await
        .expect("enqueue org A sync");
    let (_, sync_b) = world
        .db
        .enqueue_sync_run(world.org_b, "shared-sync-key", Some(world.org_b_user_id))
        .await
        .expect("enqueue org B sync with same key");
    assert_ne!(sync_a["id"], sync_b["id"]);
    assert_ne!(sync_a["jobID"], sync_b["jobID"]);
    assert_eq!(
        tenant_jobs_by_key_as_app(&world.db, world.org_a, JOB_KSEF_SYNC, "shared-sync-key")
            .await
            .len(),
        1
    );
    assert_eq!(
        tenant_jobs_by_key_as_app(&world.db, world.org_b, JOB_KSEF_SYNC, "shared-sync-key")
            .await
            .len(),
        1
    );

    let (_, export_a) = world
        .db
        .enqueue_org_export(
            world.org_a,
            world.user_id,
            "shared-export-key",
            "json",
            false,
        )
        .await
        .expect("enqueue org A export");
    let (_, export_b) = world
        .db
        .enqueue_org_export(
            world.org_b,
            world.org_b_user_id,
            "shared-export-key",
            "json",
            false,
        )
        .await
        .expect("enqueue org B export with same key");
    assert_ne!(export_a["id"], export_b["id"]);
    assert_ne!(export_a["jobID"], export_b["jobID"]);
    assert_eq!(
        tenant_jobs_by_key_as_app(&world.db, world.org_a, JOB_ORG_EXPORT, "shared-export-key")
            .await
            .len(),
        1
    );
    assert_eq!(
        tenant_jobs_by_key_as_app(&world.db, world.org_b, JOB_ORG_EXPORT, "shared-export-key")
            .await
            .len(),
        1
    );
}

#[tokio::test]
async fn job_retry_then_success_and_exhaust_dead_letters_with_requeue() {
    use ksefolio_job_runner::{JobState, JOB_BANK_IMPORT_PARSE};

    let world = setup().await;
    let org = world.org_a.to_string();

    // --- retry then success ---
    let job_id = world
        .db
        .enqueue_job(
            world.org_a,
            JOB_BANK_IMPORT_PARSE,
            serde_json::json!({
                "organizationId": org,
                // missing idempotencyKey → handler fails
            }),
            "parse-retry-ok",
        )
        .await
        .unwrap();

    let claimed = world
        .db
        .claim_next_job("test-w", 30)
        .await
        .unwrap()
        .expect("claim");
    assert_eq!(claimed.id, job_id);
    assert_eq!(claimed.attempt, 1);
    let err = world
        .db
        .handle_job(&claimed.kind, &claimed.payload)
        .await
        .unwrap_err();
    let state = world
        .db
        .fail_job_with_max(job_id, "test-w", claimed.attempt, &err.to_string(), 3)
        .await
        .unwrap();
    assert_eq!(state, JobState::RetryScheduled);

    let mut attempts_tx = world.db.org_tx(world.org_a).await.unwrap();
    let attempts: i64 = sqlx::query_scalar("select count(*) from job_attempts where job_id = $1")
        .bind(job_id)
        .fetch_one(&mut *attempts_tx)
        .await
        .unwrap();
    attempts_tx.commit().await.unwrap();
    assert_eq!(attempts, 1);

    // Make due immediately so we can claim again.
    worker_exec(
        &world.db,
        "update jobs set run_after = now() - interval '1 second' where id = $1",
        job_id,
    )
    .await;

    // Fix payload and succeed on retry.
    worker_exec_payload(
        &world.db,
        job_id,
        serde_json::json!({
            "organizationId": org,
            "idempotencyKey": "parse-retry-ok",
            "formatHint": "camt.053",
            "contentBase64": b64(include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml")),
        }),
    )
    .await;

    let claimed2 = world
        .db
        .claim_next_job("test-w", 30)
        .await
        .unwrap()
        .expect("retry claim");
    assert_eq!(claimed2.attempt, 2);
    world
        .db
        .handle_job(&claimed2.kind, &claimed2.payload)
        .await
        .unwrap();
    world
        .db
        .complete_job(job_id, "test-w", claimed2.attempt)
        .await
        .unwrap();
    let state =
        worker_scalar_string(&world.db, "select state from jobs where id = $1", job_id).await;
    assert_eq!(state, "completed");

    // Drain reconcile_org (and any other) jobs enqueued by the successful parse.
    loop {
        let Some(extra) = world.db.claim_next_job("test-w", 30).await.unwrap() else {
            break;
        };
        world
            .db
            .complete_job(extra.id, "test-w", extra.attempt)
            .await
            .unwrap();
    }

    // --- exhaust → dead letter → list + requeue ---
    let poison_id = world
        .db
        .enqueue_job(
            world.org_a,
            JOB_BANK_IMPORT_PARSE,
            serde_json::json!({ "organizationId": org }),
            "parse-poison",
        )
        .await
        .unwrap();

    for expected_attempt in 1..=2 {
        let claimed = world
            .db
            .claim_next_job("test-w", 30)
            .await
            .unwrap()
            .expect("poison claim");
        assert_eq!(claimed.id, poison_id);
        assert_eq!(claimed.attempt, expected_attempt);
        let err = world
            .db
            .handle_job(&claimed.kind, &claimed.payload)
            .await
            .unwrap_err();
        let state = world
            .db
            .fail_job_with_max(poison_id, "test-w", claimed.attempt, &err.to_string(), 2)
            .await
            .unwrap();
        if expected_attempt < 2 {
            assert_eq!(state, JobState::RetryScheduled);
            worker_exec(
                &world.db,
                "update jobs set run_after = now() - interval '1 second' where id = $1",
                poison_id,
            )
            .await;
        } else {
            assert_eq!(state, JobState::DeadLettered);
        }
    }

    let (status, page) = request(
        &world.app,
        "GET",
        "/v1/jobs/dead-letters",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{page}");
    let jobs = page["jobs"].as_array().unwrap();
    assert_eq!(jobs.len(), 1);
    assert_eq!(jobs[0]["id"], poison_id.to_string());
    assert!(jobs[0]["lastError"]
        .as_str()
        .unwrap()
        .contains("idempotencyKey"));

    let requeued = post_json(
        &world.app,
        &format!("/v1/jobs/{poison_id}/requeue"),
        &serde_json::json!({}),
        Some(&world.access_token),
        Some("requeue-poison-1"),
    )
    .await;
    assert_eq!(requeued["state"], "pending");
    assert_eq!(requeued["attempt"], 0);

    // Same Idempotency-Key replays without requiring the job to still be dead-lettered.
    let replayed = post_json(
        &world.app,
        &format!("/v1/jobs/{poison_id}/requeue"),
        &serde_json::json!({}),
        Some(&world.access_token),
        Some("requeue-poison-1"),
    )
    .await;
    assert_eq!(replayed["id"], requeued["id"]);
    assert_eq!(replayed["state"], "pending");

    let (status, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{audit}");
    let events = audit["events"].as_array().unwrap();
    assert!(
        events
            .iter()
            .any(|e| e["action"] == "job.requeue" && e["resourceID"] == poison_id.to_string()),
        "expected one job.requeue audit event: {audit}"
    );
    assert_eq!(
        events
            .iter()
            .filter(|e| e["action"] == "job.requeue")
            .count(),
        1,
        "idempotent replay must not duplicate audit rows: {audit}"
    );

    let (status, empty) = request(
        &world.app,
        "GET",
        "/v1/jobs/dead-letters",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert!(empty["jobs"].as_array().unwrap().is_empty());

    // Missing Idempotency-Key is rejected.
    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/jobs/{poison_id}/requeue"),
        Some(&world.access_token),
        Some(serde_json::json!({})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{problem}");
    assert_eq!(problem["code"], "invalidRequest");

    // Org B header must not see org A's dead letters (membership forbid).
    let builder = Request::builder()
        .method("GET")
        .uri("/v1/jobs/dead-letters")
        .header(
            header::AUTHORIZATION,
            format!("Bearer {}", world.access_token),
        )
        .header("x-ksef-organization", world.org_b.to_string());
    let response = world
        .app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn org_a_cannot_see_or_requeue_org_b_dead_letters() {
    use ksefolio_job_runner::{JobState, JOB_BANK_IMPORT_PARSE};

    let world = setup().await;

    // Org B owner token (separate principal; not a member of org A).
    let intruder = world
        .db
        .create_user("fin-intruder-dl", "Org B Owner")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_b, intruder, Role::Owner)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(intruder).await.unwrap();
    let token_b = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "macos",
        }),
        None,
        None,
    )
    .await["accessToken"]
        .as_str()
        .unwrap()
        .to_string();

    let poison_b = world
        .db
        .enqueue_job(
            world.org_b,
            JOB_BANK_IMPORT_PARSE,
            serde_json::json!({ "organizationId": world.org_b.to_string() }),
            "parse-poison-b",
        )
        .await
        .unwrap();

    for expected_attempt in 1..=2 {
        let claimed = world
            .db
            .claim_next_job("iso-w", 30)
            .await
            .unwrap()
            .expect("claim");
        assert_eq!(claimed.id, poison_b);
        let err = world
            .db
            .handle_job(&claimed.kind, &claimed.payload)
            .await
            .unwrap_err();
        let state = world
            .db
            .fail_job_with_max(poison_b, "iso-w", claimed.attempt, &err.to_string(), 2)
            .await
            .unwrap();
        if expected_attempt < 2 {
            assert_eq!(state, JobState::RetryScheduled);
            worker_exec(
                &world.db,
                "update jobs set run_after = now() - interval '1 second' where id = $1",
                poison_b,
            )
            .await;
        } else {
            assert_eq!(state, JobState::DeadLettered);
        }
    }

    // Org A list must not include org B's dead letter.
    let (status, page_a) = request(
        &world.app,
        "GET",
        "/v1/jobs/dead-letters",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{page_a}");
    assert!(
        page_a["jobs"]
            .as_array()
            .unwrap()
            .iter()
            .all(|j| j["id"] != poison_b.to_string()),
        "org A must not see org B dead letter: {page_a}"
    );

    // Org B sees its own.
    let (status, page_b) = request(
        &world.app,
        "GET",
        "/v1/jobs/dead-letters",
        Some(&token_b),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{page_b}");
    let jobs_b = page_b["jobs"].as_array().unwrap();
    assert_eq!(jobs_b.len(), 1);
    assert_eq!(jobs_b[0]["id"], poison_b.to_string());

    // Org A requeue of org B job → not found (column + RLS), not a cross-tenant mutate.
    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/jobs/{poison_b}/requeue"),
        Some(&world.access_token),
        Some(serde_json::json!({})),
        Some("cross-org-requeue"),
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND, "{problem}");

    // job_attempts inherit org scope via jobs join — org A must not read org B attempts.
    // Drop to ksefolio_app so FORCE RLS is evaluated even when the test login is a superuser.
    assert_eq!(
        count_job_attempts_as_app(&world.db, world.org_a, poison_b).await,
        0,
        "org A must not read org B job_attempts"
    );
    assert_eq!(
        count_job_attempts_as_app(&world.db, world.org_b, poison_b).await,
        2,
        "org B must see its own job_attempts"
    );
}

#[tokio::test]
async fn manual_settlement_and_reversal_conserve_open_amount() {
    let world = setup().await;
    let invoice_id = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Cash Customer".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/MANUAL/REV/1".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let version = detail["resourceVersion"].as_str().unwrap().to_string();

    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "note": "till receipt 12",
            "expectedResourceVersion": version,
        }),
        Some(&world.access_token),
        Some("manual-settle-rev-1"),
    )
    .await;
    assert_eq!(settled["openAmount"]["amount"], "60.00");
    let settlement_id = settled["settlementEventID"].as_str().unwrap().to_string();
    let version_after = settled["resourceVersion"].as_str().unwrap().to_string();

    let reversed = post_json(
        &world.app,
        &format!("/v1/settlements/{settlement_id}/reverse"),
        &serde_json::json!({
            "reason": "entered against wrong invoice",
            "expectedResourceVersion": version_after,
        }),
        Some(&world.access_token),
        Some("manual-reverse-1"),
    )
    .await;
    assert_eq!(reversed["reversesEventID"], settlement_id);
    assert_eq!(reversed["openAmount"]["amount"], "100.00");
    assert_eq!(reversed["paymentState"], "unpaid");

    let replay = post_json(
        &world.app,
        &format!("/v1/settlements/{settlement_id}/reverse"),
        &serde_json::json!({
            "reason": "entered against wrong invoice",
            "expectedResourceVersion": version_after,
        }),
        Some(&world.access_token),
        Some("manual-reverse-1"),
    )
    .await;
    assert_eq!(replay["settlementEventID"], reversed["settlementEventID"]);

    let (_, detail_restored) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_restored["openAmount"]["amount"], "100.00");
    let settlements = detail_restored["settlements"].as_array().unwrap();
    assert!(settlements.iter().any(|s| s["kind"] == "manual"));
    assert!(settlements.iter().any(|s| s["kind"] == "reversal"));

    let (status, _) = request(
        &world.app,
        "POST",
        &format!("/v1/settlements/{settlement_id}/reverse"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "reason": "again",
            "expectedResourceVersion": detail_restored["resourceVersion"],
        })),
        Some("manual-reverse-again"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT);

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(audit["events"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["action"] == "settlement.reverse"));
}

#[tokio::test]
async fn sync_runs_enqueue_worker_skips_without_credentials_and_isolates_orgs() {
    use ksefolio_job_runner::JOB_KSEF_SYNC;

    let world = setup().await;

    let (status, accepted) = request(
        &world.app,
        "POST",
        "/v1/sync-runs",
        Some(&world.access_token),
        Some(serde_json::json!({})),
        Some("sync-enqueue-1"),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{accepted}");
    assert_eq!(accepted["status"], "queued");
    let run_id = accepted["id"].as_str().unwrap().to_string();
    assert!(accepted["jobID"].as_str().is_some());

    let (status, replayed) = request(
        &world.app,
        "POST",
        "/v1/sync-runs",
        Some(&world.access_token),
        Some(serde_json::json!({})),
        Some("sync-enqueue-1"),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{replayed}");
    assert_eq!(replayed["id"], run_id);

    let claimed = world
        .db
        .claim_next_job("sync-w", 30)
        .await
        .unwrap()
        .expect("ksef.sync claim");
    assert_eq!(claimed.kind, JOB_KSEF_SYNC);
    world
        .db
        .handle_job(&claimed.kind, &claimed.payload)
        .await
        .unwrap();
    world
        .db
        .complete_job(claimed.id, "sync-w", claimed.attempt)
        .await
        .unwrap();

    let (status, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/sync-runs/{run_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{detail}");
    assert_eq!(detail["status"], "skipped");
    assert_eq!(detail["skipReason"], "no_credentials");
    assert_eq!(detail["errorQuarantineCount"], 0);
    assert_eq!(detail["detail"]["mode"], "dry_run");

    let (status, page) = request(
        &world.app,
        "GET",
        "/v1/sync-runs?limit=50",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{page}");
    assert_eq!(page["runs"].as_array().unwrap().len(), 1);
    assert_eq!(page["runs"][0]["id"], run_id);

    let accountant = world
        .db
        .create_user("acct-sync", "Accountant")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, accountant, Role::Accountant)
        .await
        .unwrap();
    let acct_enrollment = world.db.create_enrollment_token(accountant).await.unwrap();
    let acct_tokens = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": acct_enrollment,
            "platform": "ios",
        }),
        None,
        None,
    )
    .await;
    let acct_token = acct_tokens["accessToken"].as_str().unwrap();

    let (status, _) = request(
        &world.app,
        "GET",
        "/v1/sync-runs",
        Some(acct_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);

    let (status, forbidden) = request(
        &world.app,
        "POST",
        "/v1/sync-runs",
        Some(acct_token),
        Some(serde_json::json!({})),
        Some("acct-cannot-enqueue"),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{forbidden}");
    assert_eq!(forbidden["code"], "notAuthorized");

    let org_b_user = world
        .db
        .create_user("org-b-sync", "Org B Owner")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_b, org_b_user, Role::Owner)
        .await
        .unwrap();
    let b_enrollment = world.db.create_enrollment_token(org_b_user).await.unwrap();
    let b_tokens = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": b_enrollment,
            "platform": "macos",
        }),
        None,
        None,
    )
    .await;
    let b_token = b_tokens["accessToken"].as_str().unwrap();
    let (status, b_run) = request(
        &world.app,
        "POST",
        "/v1/sync-runs",
        Some(b_token),
        Some(serde_json::json!({})),
        Some("sync-org-b"),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{b_run}");
    let b_id = b_run["id"].as_str().unwrap();

    let (status, page_a) = request(
        &world.app,
        "GET",
        "/v1/sync-runs?limit=50",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert!(
        page_a["runs"]
            .as_array()
            .unwrap()
            .iter()
            .all(|r| r["id"] != b_id),
        "org A must not see org B sync run: {page_a}"
    );

    let (status, missing) = request(
        &world.app,
        "GET",
        &format!("/v1/sync-runs/{b_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND, "{missing}");

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(
        audit["events"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["action"] == "sync.enqueue" && e["resourceID"] == run_id),
        "expected sync.enqueue audit: {audit}"
    );
}

#[tokio::test]
async fn manual_settlement_updates_ledger_and_handles_conflict_and_capability() {
    let world = setup().await;
    let invoice_id = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Cash Customer".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/MANUAL/1".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let version = detail["resourceVersion"].as_str().unwrap().to_string();

    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "note": "till receipt 12",
            "expectedResourceVersion": version,
        }),
        Some(&world.access_token),
        Some("manual-settle-1"),
    )
    .await;
    assert_eq!(settled["paymentState"], "partiallyPaid");
    assert_eq!(settled["openAmount"]["amount"], "60.00");
    assert_eq!(settled["method"], "cash");

    let replay = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "40.00", "currency": "PLN"},
            "method": "cash",
            "note": "till receipt 12",
            "expectedResourceVersion": version,
        }),
        Some(&world.access_token),
        Some("manual-settle-1"),
    )
    .await;
    assert_eq!(replay["settlementEventID"], settled["settlementEventID"]);
    assert_eq!(replay["openAmount"]["amount"], "60.00");

    let (_, detail_after) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail_after["openAmount"]["amount"], "60.00");
    assert_eq!(detail_after["paymentState"], "partiallyPaid");
    let settlements = detail_after["settlements"].as_array().unwrap();
    assert!(settlements.iter().any(|s| s["kind"] == "manual"));

    let (status, conflict) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "10.00", "currency": "PLN"},
            "method": "card",
            "expectedResourceVersion": version,
        })),
        Some("manual-settle-stale"),
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT, "{conflict}");
    assert_eq!(conflict["code"], "RESOURCE_VERSION_CONFLICT");

    let viewer = world.db.create_user("fin-viewer", "Viewer").await.unwrap();
    world
        .db
        .add_member(world.org_a, viewer, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(viewer).await.unwrap();
    let token_body = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "ios",
        }),
        None,
        None,
    )
    .await;
    let viewer_token = token_body["accessToken"].as_str().unwrap();
    let fresh_version = detail_after["resourceVersion"].as_str().unwrap();
    let (status, forbidden) = request(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(viewer_token),
        Some(serde_json::json!({
            "invoiceID": invoice_id.to_string(),
            "amount": {"amount": "10.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": fresh_version,
        })),
        Some("manual-viewer"),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{forbidden}");
    assert_eq!(forbidden["code"], "notAuthorized");

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(
        audit["events"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["action"] == "settlement.manual"),
        "expected settlement.manual audit: {audit}"
    );
}

#[tokio::test]
async fn split_allocation_conserves_available_across_invoices() {
    let world = setup().await;
    let inv_a = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Split A".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/SPLIT/A".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(8000, 2),
                vat_amount: None,
                open_amount: Decimal::new(8000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    let inv_b = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Split B".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/SPLIT/B".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(4345, 2),
                vat_amount: None,
                open_amount: Decimal::new(4345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-split"),
    )
    .await;

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let credit = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "123.45")
        .expect("credit 123.45");
    assert_eq!(credit["availableAmount"]["amount"], "123.45");
    let bank_id = credit["id"].as_str().unwrap();
    let bank_version = credit["resourceVersion"].as_str().unwrap();

    let (_, detail_a) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_a}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let (_, detail_b) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_b}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let allocated = post_json(
        &world.app,
        "/v1/settlements/allocations",
        &serde_json::json!({
            "bankTransactionID": bank_id,
            "expectedBankTransactionResourceVersion": bank_version,
            "lines": [
                {
                    "invoiceID": inv_a.to_string(),
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": detail_a["resourceVersion"],
                },
                {
                    "invoiceID": inv_b.to_string(),
                    "amount": {"amount": "43.45", "currency": "PLN"},
                    "expectedResourceVersion": detail_b["resourceVersion"],
                },
            ],
        }),
        Some(&world.access_token),
        Some("split-allocate-1"),
    )
    .await;
    assert_eq!(allocated["allocatedTotal"]["amount"], "123.45");
    assert_eq!(allocated["availableAmount"]["amount"], "0.00");
    assert_eq!(allocated["lines"].as_array().unwrap().len(), 2);

    let (_, after_a) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_a}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let (_, after_b) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_b}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(after_a["openAmount"]["amount"], "0.00");
    assert_eq!(after_a["paymentState"], "paid");
    assert_eq!(after_b["openAmount"]["amount"], "0.00");
    assert_eq!(after_b["paymentState"], "paid");

    let replay = post_json(
        &world.app,
        "/v1/settlements/allocations",
        &serde_json::json!({
            "bankTransactionID": bank_id,
            "expectedBankTransactionResourceVersion": bank_version,
            "lines": [
                {
                    "invoiceID": inv_a.to_string(),
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": detail_a["resourceVersion"],
                },
                {
                    "invoiceID": inv_b.to_string(),
                    "amount": {"amount": "43.45", "currency": "PLN"},
                    "expectedResourceVersion": detail_b["resourceVersion"],
                },
            ],
        }),
        Some(&world.access_token),
        Some("split-allocate-1"),
    )
    .await;
    assert_eq!(
        replay["lines"][0]["settlementEventID"],
        allocated["lines"][0]["settlementEventID"]
    );

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(
        audit["events"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["action"] == "settlement.allocate"),
        "expected settlement.allocate audit: {audit}"
    );
}

#[tokio::test]
async fn split_allocation_rejects_over_allocation() {
    let world = setup().await;
    let inv_a = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Over A".into(),
                counterparty_nip: None,
                invoice_number: "FV/OVER/A".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    let inv_b = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Over B".into(),
                counterparty_nip: None,
                invoice_number: "FV/OVER/B".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-overalloc"),
    )
    .await;

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let credit = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "123.45")
        .expect("credit 123.45");
    let bank_id = credit["id"].as_str().unwrap();
    let bank_version = credit["resourceVersion"].as_str().unwrap();

    let (_, detail_a) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_a}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let (_, detail_b) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_b}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let (status, body) = request(
        &world.app,
        "POST",
        "/v1/settlements/allocations",
        Some(&world.access_token),
        Some(serde_json::json!({
            "bankTransactionID": bank_id,
            "expectedBankTransactionResourceVersion": bank_version,
            "lines": [
                {
                    "invoiceID": inv_a.to_string(),
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": detail_a["resourceVersion"],
                },
                {
                    "invoiceID": inv_b.to_string(),
                    "amount": {"amount": "50.00", "currency": "PLN"},
                    "expectedResourceVersion": detail_b["resourceVersion"],
                },
            ],
        })),
        Some("split-overalloc-1"),
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    assert_eq!(body["code"], "invalidRequest");
    assert!(
        body["detail"]
            .as_str()
            .unwrap_or_default()
            .contains("exceeds"),
        "expected over-allocation detail: {body}"
    );

    let (_, still) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_a}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(still["openAmount"]["amount"], "100.00");
}

#[tokio::test]
async fn combine_allocation_conserves_each_bank_available() {
    let world = setup().await;
    let inv = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Combine Target".into(),
                counterparty_nip: Some("3333333333".into()),
                invoice_number: "FV/COMBINE/1".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let camt = concat!(
        r#"<?xml version="1.0" encoding="UTF-8"?>"#,
        r#"<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02">"#,
        r#"<BkToCstmrStmt><Stmt>"#,
        r#"<Acct><Id><IBAN>PL61109010140000071219812874</IBAN></Id></Acct>"#,
        r#"<Ntry><Amt Ccy="PLN">80.00</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-15</Dt></BookgDt><ValDt><Dt>2026-07-15</Dt></ValDt>"#,
        r#"<AcctSvcrRef>COMBINE-A</AcctSvcrRef>"#,
        r#"<NtryDtls><TxDtls><RmtInf><Ustrd>part-a</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>"#,
        r#"<Ntry><Amt Ccy="PLN">43.45</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-16</Dt></BookgDt><ValDt><Dt>2026-07-16</Dt></ValDt>"#,
        r#"<AcctSvcrRef>COMBINE-B</AcctSvcrRef>"#,
        r#"<NtryDtls><TxDtls><RmtInf><Ustrd>part-b</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>"#,
        r#"</Stmt></BkToCstmrStmt></Document>"#,
    );
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(camt.as_bytes()),
        }),
        Some(&world.access_token),
        Some("import-for-combine"),
    )
    .await;

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let credits: Vec<_> = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|t| t["credit"] == true)
        .cloned()
        .collect();
    assert!(credits.len() >= 2, "expected two credits: {page}");
    let a = credits
        .iter()
        .find(|t| t["amount"]["amount"] == "80.00")
        .expect("80.00");
    let b = credits
        .iter()
        .find(|t| t["amount"]["amount"] == "43.45")
        .expect("43.45");

    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let allocated = post_json(
        &world.app,
        "/v1/settlements/allocations/combine",
        &serde_json::json!({
            "invoiceID": inv.to_string(),
            "expectedInvoiceResourceVersion": detail["resourceVersion"],
            "sources": [
                {
                    "bankTransactionID": a["id"],
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": a["resourceVersion"],
                },
                {
                    "bankTransactionID": b["id"],
                    "amount": {"amount": "43.45", "currency": "PLN"},
                    "expectedResourceVersion": b["resourceVersion"],
                },
            ],
        }),
        Some(&world.access_token),
        Some("combine-allocate-1"),
    )
    .await;
    assert_eq!(allocated["allocatedTotal"]["amount"], "123.45");
    assert_eq!(allocated["openAmount"]["amount"], "0.00");
    assert_eq!(allocated["paymentState"], "paid");
    assert_eq!(allocated["sources"].as_array().unwrap().len(), 2);
    assert_eq!(allocated["sources"][0]["availableAmount"]["amount"], "0.00");
    assert_eq!(allocated["sources"][1]["availableAmount"]["amount"], "0.00");

    let replay = post_json(
        &world.app,
        "/v1/settlements/allocations/combine",
        &serde_json::json!({
            "invoiceID": inv.to_string(),
            "expectedInvoiceResourceVersion": detail["resourceVersion"],
            "sources": [
                {
                    "bankTransactionID": a["id"],
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": a["resourceVersion"],
                },
                {
                    "bankTransactionID": b["id"],
                    "amount": {"amount": "43.45", "currency": "PLN"},
                    "expectedResourceVersion": b["resourceVersion"],
                },
            ],
        }),
        Some(&world.access_token),
        Some("combine-allocate-1"),
    )
    .await;
    assert_eq!(
        replay["sources"][0]["settlementEventID"],
        allocated["sources"][0]["settlementEventID"]
    );

    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(
        audit["events"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["action"] == "settlement.allocate"),
        "expected settlement.allocate audit: {audit}"
    );
}

#[tokio::test]
async fn combine_allocation_rejects_total_over_open() {
    let world = setup().await;
    let inv = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Combine Over".into(),
                counterparty_nip: None,
                invoice_number: "FV/COMBINE/OVER".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let camt = concat!(
        r#"<?xml version="1.0" encoding="UTF-8"?>"#,
        r#"<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02">"#,
        r#"<BkToCstmrStmt><Stmt>"#,
        r#"<Acct><Id><IBAN>PL61109010140000071219812874</IBAN></Id></Acct>"#,
        r#"<Ntry><Amt Ccy="PLN">80.00</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-15</Dt></BookgDt><ValDt><Dt>2026-07-15</Dt></ValDt>"#,
        r#"<AcctSvcrRef>OVER-A</AcctSvcrRef></Ntry>"#,
        r#"<Ntry><Amt Ccy="PLN">43.45</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-16</Dt></BookgDt><ValDt><Dt>2026-07-16</Dt></ValDt>"#,
        r#"<AcctSvcrRef>OVER-B</AcctSvcrRef></Ntry>"#,
        r#"</Stmt></BkToCstmrStmt></Document>"#,
    );
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(camt.as_bytes()),
        }),
        Some(&world.access_token),
        Some("import-for-combine-over"),
    )
    .await;

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let a = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "80.00")
        .expect("80");
    let b = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "43.45")
        .expect("43.45");
    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let (status, body) = request(
        &world.app,
        "POST",
        "/v1/settlements/allocations/combine",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": inv.to_string(),
            "expectedInvoiceResourceVersion": detail["resourceVersion"],
            "sources": [
                {
                    "bankTransactionID": a["id"],
                    "amount": {"amount": "80.00", "currency": "PLN"},
                    "expectedResourceVersion": a["resourceVersion"],
                },
                {
                    "bankTransactionID": b["id"],
                    "amount": {"amount": "43.45", "currency": "PLN"},
                    "expectedResourceVersion": b["resourceVersion"],
                },
            ],
        })),
        Some("combine-over-1"),
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    assert!(
        body["detail"]
            .as_str()
            .unwrap_or_default()
            .contains("exceeds"),
        "expected over-open detail: {body}"
    );
    let (_, still) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(still["openAmount"]["amount"], "100.00");
}

#[tokio::test]
async fn confirm_partial_amount_leaves_open_then_second_payment_completes() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-partial-confirm"),
    )
    .await;

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestion = &inbox["suggestions"].as_array().unwrap()[0];
    let suggestion_id = suggestion["id"].as_str().unwrap();
    let version = suggestion["resourceVersion"].as_str().unwrap();
    let invoice_id = suggestion["invoiceID"].as_str().unwrap();
    let bank_id = suggestion["bankTransactionID"].as_str().unwrap();

    // Partial confirm: allocate 40.00 of 123.45.
    let confirmed = post_json(
        &world.app,
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        &serde_json::json!({
            "expectedResourceVersion": version,
            "amount": {"amount": "40.00", "currency": "PLN"},
        }),
        Some(&world.access_token),
        Some("confirm-partial-1"),
    )
    .await;
    assert_eq!(confirmed["status"], "confirmed");

    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail["openAmount"]["amount"], "83.45");
    assert_eq!(detail["paymentState"], "partiallyPaid");

    let (_, bank) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{bank_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(
        bank["availableAmount"]["amount"], "83.45",
        "available reduced by allocated only: {bank}"
    );

    // Second payment completes the invoice.
    let settled = post_json(
        &world.app,
        "/v1/settlements/manual",
        &serde_json::json!({
            "invoiceID": invoice_id,
            "amount": {"amount": "83.45", "currency": "PLN"},
            "method": "cash",
            "note": "remainder",
            "expectedResourceVersion": detail["resourceVersion"],
        }),
        Some(&world.access_token),
        Some("manual-complete-after-partial"),
    )
    .await;
    assert_eq!(settled["openAmount"]["amount"], "0.00");
    assert_eq!(settled["paymentState"], "paid");

    let (_, bank_after) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{bank_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(
        bank_after["availableAmount"]["amount"], "83.45",
        "manual settlement must not touch bank available: {bank_after}"
    );
}

#[tokio::test]
async fn confirm_partial_amount_rejects_when_exceeds_max() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent Test".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/0001".into(),
                ksef_number: Some("5260250274-20260701-000000000001-AA".into()),
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(12345, 2),
                vat_amount: None,
                open_amount: Decimal::new(12345, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-partial-reject"),
    )
    .await;

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestion = &inbox["suggestions"].as_array().unwrap()[0];
    let suggestion_id = suggestion["id"].as_str().unwrap();
    let version = suggestion["resourceVersion"].as_str().unwrap();

    let (status, body) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "expectedResourceVersion": version,
            "amount": {"amount": "200.00", "currency": "PLN"},
        })),
        Some("confirm-partial-too-big"),
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    assert_eq!(body["code"], "invalidRequest");

    let (_, still) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{}", suggestion["invoiceID"].as_str().unwrap()),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(still["openAmount"]["amount"], "123.45");
    assert_eq!(still["paymentState"], "unpaid");
}

#[tokio::test]
async fn split_allocation_can_leave_invoices_partially_paid() {
    let world = setup().await;
    let inv_a = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Partial A".into(),
                counterparty_nip: Some("1111111111".into()),
                invoice_number: "FV/PARTIAL/A".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();
    let inv_b = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Partial B".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/PARTIAL/B".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-split-partial"),
    )
    .await;

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let credit = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "123.45")
        .expect("credit 123.45");
    let bank_id = credit["id"].as_str().unwrap();
    let bank_version = credit["resourceVersion"].as_str().unwrap();

    let (_, detail_a) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_a}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let (_, detail_b) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv_b}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let allocated = post_json(
        &world.app,
        "/v1/settlements/allocations",
        &serde_json::json!({
            "bankTransactionID": bank_id,
            "expectedBankTransactionResourceVersion": bank_version,
            "lines": [
                {
                    "invoiceID": inv_a.to_string(),
                    "amount": {"amount": "50.00", "currency": "PLN"},
                    "expectedResourceVersion": detail_a["resourceVersion"],
                },
                {
                    "invoiceID": inv_b.to_string(),
                    "amount": {"amount": "73.45", "currency": "PLN"},
                    "expectedResourceVersion": detail_b["resourceVersion"],
                },
            ],
        }),
        Some(&world.access_token),
        Some("split-partial-1"),
    )
    .await;
    assert_eq!(allocated["allocatedTotal"]["amount"], "123.45");
    assert_eq!(allocated["availableAmount"]["amount"], "0.00");
    assert_eq!(allocated["lines"][0]["openAmount"]["amount"], "50.00");
    assert_eq!(allocated["lines"][0]["paymentState"], "partiallyPaid");
    assert_eq!(allocated["lines"][1]["openAmount"]["amount"], "26.55");
    assert_eq!(allocated["lines"][1]["paymentState"], "partiallyPaid");
}

#[tokio::test]
async fn classify_bank_transaction_leaves_unmatched_pool_with_audit() {
    let world = setup().await;
    let source = include_bytes!("../../../tests/fixtures/banking/camt053-basic.xml");
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-for-classify"),
    )
    .await;
    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let credit = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["availableAmount"]["amount"] != "0.00")
        .expect("unmatched credit");
    let bank_id = credit["id"].as_str().unwrap();
    let bank_version = credit["resourceVersion"].as_str().unwrap();
    let classified = post_json(
        &world.app,
        &format!("/v1/bank-transactions/{bank_id}/classify"),
        &serde_json::json!({
            "reason": "duplicate",
            "note": "same transfer twice",
            "expectedResourceVersion": bank_version,
        }),
        Some(&world.access_token),
        Some("classify-1"),
    )
    .await;
    assert_eq!(classified["classification"], "duplicate");
    assert_eq!(classified["availableAmount"]["amount"], "0.00");
    let replay = post_json(
        &world.app,
        &format!("/v1/bank-transactions/{bank_id}/classify"),
        &serde_json::json!({
            "reason": "duplicate",
            "note": "same transfer twice",
            "expectedResourceVersion": bank_version,
        }),
        Some(&world.access_token),
        Some("classify-1"),
    )
    .await;
    assert_eq!(replay["resourceVersion"], classified["resourceVersion"]);
    let (_, after) = request(
        &world.app,
        "GET",
        &format!("/v1/bank-transactions/{bank_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(after["classification"], "duplicate");
    let (_, inbox_after) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(inbox_after["suggestions"]
        .as_array()
        .unwrap()
        .iter()
        .all(|s| s["bankTransactionID"] != bank_id));
    let (again_status, _) = request(
        &world.app,
        "POST",
        &format!("/v1/bank-transactions/{bank_id}/classify"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "reason": "irrelevant",
            "expectedResourceVersion": classified["resourceVersion"],
        })),
        Some("classify-again"),
    )
    .await;
    assert_eq!(again_status, StatusCode::BAD_REQUEST);
    let (_, audit) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(audit["events"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["action"] == "bank_transaction.classify"));
    let (_, changes) = request(
        &world.app,
        "GET",
        "/v1/client/changes?limit=200",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert!(changes["changes"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["resourceType"] == "bankTransaction"
            && e["resourceID"] == bank_id
            && e["operation"] == "upsert"));
}

#[tokio::test]
async fn fx_mismatch_advisory_blocks_confirm_without_conversion() {
    let world = setup().await;
    let invoice_id = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Kontrahent EUR".into(),
                counterparty_nip: Some("2222222222".into()),
                invoice_number: "FV/2026/FX01".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let source = br#"<?xml version="1.0" encoding="UTF-8"?>
<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02">
  <BkToCstmrStmt>
    <Stmt>
      <Acct><Id><IBAN>PL61109010140000071219812874</IBAN></Id></Acct>
      <Ntry>
        <Amt Ccy="EUR">100.00</Amt>
        <CdtDbtInd>CRDT</CdtDbtInd>
        <BookgDt><Dt>2026-07-15</Dt></BookgDt>
        <ValDt><Dt>2026-07-15</Dt></ValDt>
        <AcctSvcrRef>BANKREF-FX-001</AcctSvcrRef>
        <NtryDtls>
          <TxDtls>
            <RmtInf><Ustrd>FV/2026/FX01</Ustrd></RmtInf>
          </TxDtls>
        </NtryDtls>
      </Ntry>
    </Stmt>
  </BkToCstmrStmt>
</Document>"#;
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(source),
        }),
        Some(&world.access_token),
        Some("import-fx-mismatch"),
    )
    .await;

    let (_, inbox) = request(
        &world.app,
        "GET",
        "/v1/reconciliation/inbox",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let suggestions = inbox["suggestions"].as_array().unwrap();
    let suggestion = suggestions
        .iter()
        .find(|s| s["invoiceID"] == invoice_id.to_string())
        .expect("FX advisory suggestion for PLN invoice");
    assert_eq!(suggestion["confidence"], 0);
    let features = suggestion["features"].as_array().unwrap();
    assert!(
        features
            .iter()
            .any(|f| f["code"] == "FX_MISMATCH" && f["points"] == 0),
        "expected FX_MISMATCH feature: {suggestion}"
    );
    assert!(
        features.iter().any(|f| f["code"] == "EXACT_INVOICE_NUMBER"),
        "identity evidence should remain visible: {suggestion}"
    );

    let suggestion_id = suggestion["id"].as_str().unwrap();
    let version = suggestion["resourceVersion"].as_str().unwrap();
    let (status, problem) = request(
        &world.app,
        "POST",
        &format!("/v1/reconciliation/suggestions/{suggestion_id}/confirm"),
        Some(&world.access_token),
        Some(serde_json::json!({ "expectedResourceVersion": version })),
        Some("confirm-fx-blocked"),
    )
    .await;
    assert_eq!(status, StatusCode::UNPROCESSABLE_ENTITY, "{problem}");
    assert_eq!(problem["code"], "fxMismatch");
    assert!(
        problem["detail"]
            .as_str()
            .unwrap_or("")
            .contains("no FX conversion"),
        "{problem}"
    );

    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    assert_eq!(detail["openAmount"]["amount"], "100.00");
    assert_eq!(detail["openAmount"]["currency"], "PLN");
    assert_eq!(detail["paymentState"], "unpaid");
    assert!(detail["settlements"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn combine_allocation_allows_explicit_overpayment() {
    let world = setup().await;
    let inv = world
        .db
        .upsert_invoice(
            world.org_a,
            &NewInvoice {
                direction: Direction::Receivable,
                counterparty_name: "Overpay Target".into(),
                counterparty_nip: None,
                invoice_number: "FV/OVERPAY/1".into(),
                ksef_number: None,
                issue_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap(),
                due_date: None,
                sale_date: None,
                currency: "PLN".into(),
                gross_amount: Decimal::new(10000, 2),
                vat_amount: None,
                open_amount: Decimal::new(10000, 2),
                payment_state: PaymentState::Unpaid,
                bank_accounts: vec![],
            },
        )
        .await
        .unwrap();

    let camt = concat!(
        r#"<?xml version="1.0" encoding="UTF-8"?>"#,
        r#"<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02">"#,
        r#"<BkToCstmrStmt><Stmt>"#,
        r#"<Acct><Id><IBAN>PL61109010140000071219812874</IBAN></Id></Acct>"#,
        r#"<Ntry><Amt Ccy="PLN">80.00</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-15</Dt></BookgDt><ValDt><Dt>2026-07-15</Dt></ValDt>"#,
        r#"<AcctSvcrRef>OV-A</AcctSvcrRef></Ntry>"#,
        r#"<Ntry><Amt Ccy="PLN">43.45</Amt><CdtDbtInd>CRDT</CdtDbtInd>"#,
        r#"<BookgDt><Dt>2026-07-16</Dt></BookgDt><ValDt><Dt>2026-07-16</Dt></ValDt>"#,
        r#"<AcctSvcrRef>OV-B</AcctSvcrRef></Ntry>"#,
        r#"</Stmt></BkToCstmrStmt></Document>"#,
    );
    post_json(
        &world.app,
        "/v1/bank-imports",
        &serde_json::json!({
            "formatHint": "camt.053",
            "contentBase64": b64(camt.as_bytes()),
        }),
        Some(&world.access_token),
        Some("import-for-overpay-ok"),
    )
    .await;
    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/bank-transactions",
        Some(&world.access_token),
        None,
        None,
    )
    .await;
    let a = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "80.00")
        .unwrap();
    let b = page["transactions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["credit"] == true && t["amount"]["amount"] == "43.45")
        .unwrap();
    let (_, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{inv}"),
        Some(&world.access_token),
        None,
        None,
    )
    .await;

    let allocated = post_json(
        &world.app,
        "/v1/settlements/allocations/combine",
        &serde_json::json!({
            "invoiceID": inv.to_string(),
            "expectedInvoiceResourceVersion": detail["resourceVersion"],
            "allowOverpayment": true,
            "sources": [
                {"bankTransactionID": a["id"], "amount": {"amount": "80.00", "currency": "PLN"}, "expectedResourceVersion": a["resourceVersion"]},
                {"bankTransactionID": b["id"], "amount": {"amount": "43.45", "currency": "PLN"}, "expectedResourceVersion": b["resourceVersion"]},
            ],
        }),
        Some(&world.access_token),
        Some("combine-overpay-ok-1"),
    )
    .await;
    assert_eq!(allocated["allocatedTotal"]["amount"], "123.45");
    assert_eq!(allocated["openAmount"]["amount"], "-23.45");
    assert_eq!(allocated["excessAmount"]["amount"], "23.45");
    assert_eq!(allocated["paymentState"], "overpaid");
}
