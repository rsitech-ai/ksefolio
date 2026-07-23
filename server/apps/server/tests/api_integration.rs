//! End-to-end API tests against a real PostgreSQL database.
//!
//! Requires an explicit KSEFOLIO_TEST_DATABASE_URL ending in `_test`.
//! Each run recreates the schema from migrations.

mod common;

use axum::body::Body;
use axum::http::{header, Request, StatusCode};
use axum::Router;
use ksefolio_api_server::{router, AppState};
use ksefolio_domain::{Direction, PaymentState, Role};
use ksefolio_persistence::invoices::NewInvoice;
use ksefolio_persistence::Db;
use rust_decimal::Decimal;
use serde_json::Value;
use tower::ServiceExt;
use uuid::Uuid;

use common::destructive_test_database_url;

/// Tests share one database, so schema resets must not interleave.
static DB_LOCK: std::sync::OnceLock<tokio::sync::Mutex<()>> = std::sync::OnceLock::new();

async fn fresh_db() -> (Db, tokio::sync::MutexGuard<'static, ()>) {
    let guard = DB_LOCK
        .get_or_init(|| tokio::sync::Mutex::new(()))
        .lock()
        .await;
    std::env::remove_var("KSEFOLIO_S3_ENDPOINT");
    let database_url = destructive_test_database_url();
    let db = Db::connect(&database_url)
        .await
        .expect("connect to explicit KSEFOLIO_TEST_DATABASE_URL");
    sqlx::raw_sql("drop schema public cascade; create schema public")
        .execute(db.pool())
        .await
        .expect("reset schema");
    db.migrate().await.expect("migrate");
    (db, guard)
}

struct TestWorld {
    app: Router,
    db: Db,
    org_a: Uuid,
    org_b: Uuid,
    access_token: String,
    refresh_token: String,
    device_id: String,
    _guard: tokio::sync::MutexGuard<'static, ()>,
}

#[tokio::test]
async fn health_ready_reports_doctor_shape_without_secrets() {
    let world = setup().await;
    let (status, body) = request(&world.app, "GET", "/health/ready", None, None).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    ksefolio_api_server::doctor::assert_doctor_json_shape(&body).expect("doctor shape");
    assert_eq!(body["status"], "ready");
    assert_eq!(body["database"]["ok"], true);
    assert_eq!(body["migrationsPending"], 0);
    assert_eq!(body["objectStore"]["kind"], "filesystem");
    assert_eq!(body["objectStore"]["reachable"], true);
    assert_eq!(body["oidc"]["status"], "unconfigured");
    assert_eq!(body["clockSkew"]["allowedSkewSeconds"], 60);
    assert!(body["clockSkew"]["note"]
        .as_str()
        .unwrap()
        .contains("JWT exp tolerance"));
    assert!(body["certificateExpiryWarnings"].as_i64().unwrap() >= 0);
    assert_eq!(
        body["certificateWarningHorizonDays"].as_i64().unwrap(),
        ksefolio_persistence::credentials::CERT_WARNING_DAYS
    );
    // No secrets / URLs in the payload.
    let serialized = body.to_string();
    assert!(!serialized.contains("password"));
    assert!(!serialized.contains("secret"));
    assert!(!serialized.contains("postgres://"));
}

async fn setup() -> TestWorld {
    let (db, guard) = fresh_db().await;
    let org_a = db
        .create_organization("Org A", Some("5260250274"))
        .await
        .unwrap();
    let org_b = db.create_organization("Org B", None).await.unwrap();
    let user = db.create_user("test-subject", "Test Owner").await.unwrap();
    db.add_member(org_a, user, Role::Owner).await.unwrap();

    let intruder = db.create_user("intruder", "Other User").await.unwrap();
    db.add_member(org_b, intruder, Role::Owner).await.unwrap();

    let enrollment = db.create_enrollment_token(user).await.unwrap();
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
    )
    .await;
    TestWorld {
        access_token: body["accessToken"].as_str().unwrap().to_string(),
        refresh_token: body["refreshToken"].as_str().unwrap().to_string(),
        device_id: body["deviceSessionID"].as_str().unwrap().to_string(),
        app,
        db,
        org_a,
        org_b,
        _guard: guard,
    }
}

async fn request(
    app: &Router,
    method: &str,
    path: &str,
    token: Option<&str>,
    body: Option<Value>,
) -> (StatusCode, Value) {
    let mut builder = Request::builder().method(method).uri(path);
    if let Some(token) = token {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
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

async fn post_json(app: &Router, path: &str, body: &Value, token: Option<&str>) -> Value {
    let (status, value) = request(app, "POST", path, token, Some(body.clone())).await;
    assert!(status.is_success(), "POST {path} failed: {status} {value}");
    value
}

fn sample_invoice(number: u32, state: PaymentState) -> NewInvoice {
    NewInvoice {
        direction: if number % 2 == 0 {
            Direction::Payable
        } else {
            Direction::Receivable
        },
        counterparty_name: format!("Kontrahent {number}"),
        counterparty_nip: Some("5260250274".into()),
        invoice_number: format!("FV/2026/{number:03}"),
        ksef_number: Some(format!("5260250274-20260615-0000000000{number:02}-AA")),
        issue_date: chrono::NaiveDate::from_ymd_opt(2026, 6, number % 28 + 1).unwrap(),
        due_date: chrono::NaiveDate::from_ymd_opt(2026, 7, number % 28 + 1),
        sale_date: None,
        currency: "PLN".into(),
        gross_amount: Decimal::new(123_456, 2) * Decimal::from(number),
        vat_amount: None,
        open_amount: Decimal::new(123_456, 2),
        payment_state: state,
        bank_accounts: vec![],
    }
}

#[tokio::test]
async fn bootstrap_returns_capabilities_policy_and_cursor() {
    let world = setup().await;
    let (status, body) = request(
        &world.app,
        "GET",
        "/v1/client/bootstrap",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["organizations"][0]["name"], "Org A");
    assert_eq!(body["policy"]["aiPolicy"], "onDeviceOnly");
    assert!(body["capabilities"]
        .as_array()
        .unwrap()
        .iter()
        .any(|capability| capability == "settlement.create"));
    assert_eq!(body["changeCursor"], "0");
}

#[tokio::test]
async fn change_feed_records_invoice_upserts_and_paginates() {
    let world = setup().await;
    for number in 1..=25 {
        world
            .db
            .upsert_invoice(world.org_a, &sample_invoice(number, PaymentState::Unpaid))
            .await
            .unwrap();
    }

    let (_, page1) = request(
        &world.app,
        "GET",
        "/v1/client/changes?limit=10",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(page1["changes"].as_array().unwrap().len(), 10);
    assert_eq!(page1["nextCursor"], "10");
    assert_eq!(page1["highWaterMark"], "25");
    assert_eq!(page1["changes"][0]["payload"]["paymentState"], "unpaid");
    assert_eq!(
        page1["changes"][0]["payload"]["grossAmount"]["amount"],
        "1234.56"
    );

    let (status, body) = request(
        &world.app,
        "GET",
        "/v1/client/changes?cursor=not-a-sequence",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["code"], "invalidRequest");

    // Updating an invoice appends a new change with a bumped version.
    world
        .db
        .upsert_invoice(world.org_a, &sample_invoice(1, PaymentState::Paid))
        .await
        .unwrap();
    let (_, tail) = request(
        &world.app,
        "GET",
        "/v1/client/changes?cursor=25",
        Some(&world.access_token),
        None,
    )
    .await;
    let changes = tail["changes"].as_array().unwrap();
    assert_eq!(changes.len(), 1);
    assert_eq!(changes[0]["resourceVersion"], "2");
    assert_eq!(changes[0]["payload"]["paymentState"], "paid");
}

#[tokio::test]
async fn refresh_rotation_works_and_reuse_revokes_family() {
    let world = setup().await;

    let rotated = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({ "refreshToken": world.refresh_token }),
        None,
    )
    .await;
    let new_refresh = rotated["refreshToken"].as_str().unwrap();
    let new_access = rotated["accessToken"].as_str().unwrap();
    assert_ne!(new_refresh, world.refresh_token);

    // Replaying the old token is theft: whole family dies.
    let (status, body) = request(
        &world.app,
        "POST",
        "/v1/auth/token",
        None,
        Some(serde_json::json!({ "refreshToken": world.refresh_token })),
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert_eq!(body["code"], "sessionRevoked");

    // The rotated token was in the same family, so it is dead too.
    let (status, _) = request(
        &world.app,
        "POST",
        "/v1/auth/token",
        None,
        Some(serde_json::json!({ "refreshToken": new_refresh })),
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    // Reuse marks the device session compromised, invalidating both access
    // tokens immediately instead of waiting for their natural expiry.
    for access_token in [&world.access_token[..], new_access] {
        let (status, _) = request(
            &world.app,
            "GET",
            "/v1/client/bootstrap",
            Some(access_token),
            None,
        )
        .await;
        assert_eq!(status, StatusCode::UNAUTHORIZED);
    }
}

#[tokio::test]
async fn cross_organization_access_is_denied() {
    let world = setup().await;
    world
        .db
        .upsert_invoice(world.org_b, &sample_invoice(1, PaymentState::Unpaid))
        .await
        .unwrap();

    // Selecting an organization the session does not belong to fails.
    let (status, body) = request(
        &world.app,
        "GET",
        "/v1/client/bootstrap",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        body["organizations"].as_array().unwrap().len(),
        1,
        "session must see only its own organizations"
    );

    let builder = Request::builder()
        .method("GET")
        .uri("/v1/invoices")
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

    // And org A's feed never contains org B's invoice.
    let (_, changes) = request(
        &world.app,
        "GET",
        "/v1/client/changes",
        Some(&world.access_token),
        None,
    )
    .await;
    assert!(changes["changes"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn device_revocation_kills_access_and_refresh() {
    let world = setup().await;
    let (status, _) = request(
        &world.app,
        "DELETE",
        &format!("/v1/devices/{}", world.device_id),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    let (status, _) = request(
        &world.app,
        "GET",
        "/v1/client/bootstrap",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let (status, _) = request(
        &world.app,
        "POST",
        "/v1/auth/token",
        None,
        Some(serde_json::json!({ "refreshToken": world.refresh_token })),
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn invoice_list_paginates_and_detail_includes_settlements() {
    let world = setup().await;
    for number in 1..=7 {
        world
            .db
            .upsert_invoice(world.org_a, &sample_invoice(number, PaymentState::Unpaid))
            .await
            .unwrap();
    }

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/invoices?limit=5",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(page["invoices"].as_array().unwrap().len(), 5);
    let cursor = page["nextCursor"].as_str().unwrap();

    let (_, rest) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices?limit=5&cursor={}", urlencode(cursor)),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(rest["invoices"].as_array().unwrap().len(), 2);

    let invoice_id = page["invoices"][0]["id"].as_str().unwrap();
    let (status, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert!(detail["settlements"].as_array().unwrap().is_empty());
    assert_eq!(detail["grossAmount"]["currency"], "PLN");
}

#[tokio::test]
async fn invoice_detail_includes_enrichment_and_related_ids() {
    let world = setup().await;
    let primary = NewInvoice {
        direction: Direction::Receivable,
        counterparty_name: "Sprzedawca".into(),
        counterparty_nip: Some("1111111111".into()),
        invoice_number: "FV/2026/DET".into(),
        ksef_number: Some("5260250274-20260614-DETAIL000001-AA".into()),
        issue_date: chrono::NaiveDate::from_ymd_opt(2026, 6, 14).unwrap(),
        due_date: chrono::NaiveDate::from_ymd_opt(2026, 7, 14),
        sale_date: chrono::NaiveDate::from_ymd_opt(2026, 6, 13),
        currency: "PLN".into(),
        gross_amount: Decimal::new(1_230_000, 2),
        vat_amount: Some(Decimal::new(230_000, 2)),
        open_amount: Decimal::new(1_230_000, 2),
        payment_state: PaymentState::Unpaid,
        bank_accounts: vec!["PL61109010140000071219812874".into()],
    };
    let related = NewInvoice {
        direction: Direction::Receivable,
        counterparty_name: "Sprzedawca".into(),
        counterparty_nip: Some("1111111111".into()),
        invoice_number: "FK/2026/DET".into(),
        ksef_number: Some("5260250274-20260614-DETAIL000002-AA".into()),
        issue_date: chrono::NaiveDate::from_ymd_opt(2026, 6, 15).unwrap(),
        due_date: None,
        sale_date: None,
        currency: "PLN".into(),
        gross_amount: Decimal::new(10000, 2),
        vat_amount: None,
        open_amount: Decimal::new(10000, 2),
        payment_state: PaymentState::Unpaid,
        bank_accounts: vec![],
    };
    let primary_id = world
        .db
        .upsert_invoice(world.org_a, &primary)
        .await
        .unwrap();
    let related_id = world
        .db
        .upsert_invoice(world.org_a, &related)
        .await
        .unwrap();
    world
        .db
        .insert_invoice_relation(world.org_a, related_id, primary_id, "corrects")
        .await
        .unwrap();

    let (status, detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{primary_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(detail["saleDate"], "2026-06-13");
    assert_eq!(detail["vatAmount"]["amount"], "2300.00");
    assert_eq!(detail["vatAmount"]["currency"], "PLN");
    assert_eq!(detail["bankAccounts"][0], "PL61109010140000071219812874");
    let related_ids = detail["relatedInvoiceIDs"].as_array().unwrap();
    assert_eq!(related_ids.len(), 1);
    assert_eq!(related_ids[0], related_id.to_string());
    let relations = detail["relations"].as_array().unwrap();
    assert_eq!(relations.len(), 1);
    assert_eq!(relations[0]["invoiceID"], related_id.to_string());
    assert_eq!(relations[0]["kind"], "corrects");
    assert_eq!(relations[0]["role"], "correctedBy");

    let (status, corr_detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{related_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let corr_rels = corr_detail["relations"].as_array().unwrap();
    assert_eq!(corr_rels.len(), 1);
    assert_eq!(corr_rels[0]["invoiceID"], primary_id.to_string());
    assert_eq!(corr_rels[0]["role"], "correctionOf");

    // change_log invoice payload stays summary-shaped (no detail-only fields).
    let (_, changes) = request(
        &world.app,
        "GET",
        "/v1/client/changes",
        Some(&world.access_token),
        None,
    )
    .await;
    let invoice_upsert = changes["changes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["resourceType"] == "invoice" && c["resourceID"] == primary_id.to_string())
        .expect("invoice change");
    assert!(invoice_upsert["payload"]["saleDate"].is_null());
    assert!(invoice_upsert["payload"]["vatAmount"].is_null());
    assert!(invoice_upsert["payload"]["bankAccounts"].is_null());
    assert!(invoice_upsert["payload"]["relatedInvoiceIDs"].is_null());
    assert!(invoice_upsert["payload"]["relations"].is_null());
    assert_eq!(invoice_upsert["payload"]["invoiceNumber"], "FV/2026/DET");
}

#[tokio::test]
async fn correction_relation_preserves_peer_open_amounts_on_settlement() {
    let world = setup().await;
    let original = NewInvoice {
        direction: Direction::Receivable,
        counterparty_name: "Sprzedawca".into(),
        counterparty_nip: Some("1111111111".into()),
        invoice_number: "FV/2026/CORR/1".into(),
        ksef_number: Some("5260250274-20260614-CORR00000001-AA".into()),
        issue_date: chrono::NaiveDate::from_ymd_opt(2026, 6, 1).unwrap(),
        due_date: None,
        sale_date: None,
        currency: "PLN".into(),
        gross_amount: Decimal::new(10000, 2),
        vat_amount: None,
        open_amount: Decimal::new(10000, 2),
        payment_state: PaymentState::Unpaid,
        bank_accounts: vec![],
    };
    let correction = NewInvoice {
        direction: Direction::Receivable,
        counterparty_name: "Sprzedawca".into(),
        counterparty_nip: Some("1111111111".into()),
        invoice_number: "FK/2026/CORR/1".into(),
        ksef_number: Some("5260250274-20260614-CORR00000002-AA".into()),
        issue_date: chrono::NaiveDate::from_ymd_opt(2026, 6, 2).unwrap(),
        due_date: None,
        sale_date: None,
        currency: "PLN".into(),
        gross_amount: Decimal::new(-2000, 2),
        vat_amount: None,
        open_amount: Decimal::new(-2000, 2),
        payment_state: PaymentState::Unpaid,
        bank_accounts: vec![],
    };
    let original_id = world
        .db
        .upsert_invoice(world.org_a, &original)
        .await
        .unwrap();
    let correction_id = world
        .db
        .upsert_invoice(world.org_a, &correction)
        .await
        .unwrap();
    world
        .db
        .insert_invoice_relation(world.org_a, correction_id, original_id, "corrects")
        .await
        .unwrap();

    let (_, before_corr) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{correction_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(before_corr["openAmount"]["amount"], "-20.00");
    assert_eq!(before_corr["paymentState"], "unpaid");
    assert_eq!(before_corr["relations"][0]["role"], "correctionOf");

    let (_, orig_detail) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{original_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    let version = orig_detail["resourceVersion"].as_str().unwrap();

    let (status, settled) = request_with_idempotency(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": original_id.to_string(),
            "amount": {"amount": "30.00", "currency": "PLN"},
            "method": "cash",
            "expectedResourceVersion": version
        })),
        Some("corr-open-integrity-1"),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{settled}");
    assert_eq!(settled["openAmount"]["amount"], "70.00");
    assert_eq!(settled["paymentState"], "partiallyPaid");

    let (_, after_orig) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{original_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(after_orig["openAmount"]["amount"], "70.00");

    let (_, after_corr) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{correction_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(
        after_corr["openAmount"]["amount"], "-20.00",
        "settling the original must not mutate the correction open amount"
    );
    assert_eq!(after_corr["paymentState"], "unpaid");

    // Pair conservation: each document settles only its own open; net open
    // moves by ±settlement amount (receivable −, credit note + toward zero).
    let pair_open = |orig: &serde_json::Value, corr: &serde_json::Value| -> Decimal {
        let o: Decimal = orig["openAmount"]["amount"]
            .as_str()
            .unwrap()
            .parse()
            .unwrap();
        let c: Decimal = corr["openAmount"]["amount"]
            .as_str()
            .unwrap()
            .parse()
            .unwrap();
        o + c
    };
    assert_eq!(pair_open(&after_orig, &after_corr), Decimal::new(5000, 2));

    let corr_version = after_corr["resourceVersion"].as_str().unwrap();
    let (status, settled_corr) = request_with_idempotency(
        &world.app,
        "POST",
        "/v1/settlements/manual",
        Some(&world.access_token),
        Some(serde_json::json!({
            "invoiceID": correction_id.to_string(),
            "amount": {"amount": "20.00", "currency": "PLN"},
            "method": "compensation",
            "expectedResourceVersion": corr_version
        })),
        Some("corr-open-integrity-2"),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{settled_corr}");
    assert_eq!(settled_corr["openAmount"]["amount"], "0.00");
    assert_eq!(settled_corr["paymentState"], "paid");

    let (_, final_orig) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{original_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    let (_, final_corr) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{correction_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(final_orig["openAmount"]["amount"], "70.00");
    assert_eq!(final_orig["paymentState"], "partiallyPaid");
    assert_eq!(final_corr["openAmount"]["amount"], "0.00");
    assert_eq!(final_corr["paymentState"], "paid");
    // Initial pair open 80; −30 on original, +20 on credit note → 70.
    assert_eq!(pair_open(&final_orig, &final_corr), Decimal::new(7000, 2));

    // Reversal on the credit note restores its open only.
    let settle_id = settled_corr["settlementEventID"].as_str().unwrap();
    let corr_v2 = final_corr["resourceVersion"].as_str().unwrap();
    let (status, reversed) = request_with_idempotency(
        &world.app,
        "POST",
        &format!("/v1/settlements/{settle_id}/reverse"),
        Some(&world.access_token),
        Some(serde_json::json!({
            "reason": "undo credit application",
            "expectedResourceVersion": corr_v2
        })),
        Some("corr-open-integrity-3"),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{reversed}");
    assert_eq!(reversed["openAmount"]["amount"], "-20.00");
    assert_eq!(reversed["paymentState"], "unpaid");

    let (_, peer_orig) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{original_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(peer_orig["openAmount"]["amount"], "70.00");
}

#[tokio::test]
async fn problem_json_shape_for_unknown_route_resource() {
    let world = setup().await;
    let (status, body) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{}", Uuid::new_v4()),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(body["code"], "notFound");
    assert_eq!(body["status"], 404);
}

#[tokio::test]
async fn audit_append_lists_and_isolates_across_orgs() {
    let world = setup().await;

    world
        .db
        .append_audit_event(
            world.org_a,
            None,
            "settlement.confirm",
            "suggestion",
            "sug-a-1",
            serde_json::json!({ "resourceVersion": "1" }),
        )
        .await
        .unwrap();
    world
        .db
        .append_audit_event(
            world.org_b,
            None,
            "settlement.reject",
            "suggestion",
            "sug-b-1",
            serde_json::json!({ "resourceVersion": "2" }),
        )
        .await
        .unwrap();

    let (status, page) = request(
        &world.app,
        "GET",
        "/v1/audit-events?limit=50",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let events = page["events"].as_array().unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["action"], "settlement.confirm");
    assert_eq!(events[0]["resourceID"], "sug-a-1");
    assert!(events[0]["detail"].get("invoiceNumber").is_none());

    // Viewer lacks audit.read → 403
    let viewer = world.db.create_user("viewer-sub", "Viewer").await.unwrap();
    world
        .db
        .add_member(world.org_a, viewer, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(viewer).await.unwrap();
    let viewer_token = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "ios",
        }),
        None,
    )
    .await;
    let (status, _) = request(
        &world.app,
        "GET",
        "/v1/audit-events",
        Some(viewer_token["accessToken"].as_str().unwrap()),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN);

    // Device push token update path
    let device_id = &world.device_id;
    let (status, _) = request(
        &world.app,
        "PATCH",
        &format!("/v1/devices/{device_id}"),
        Some(&world.access_token),
        Some(serde_json::json!({ "pushToken": "apns-token-abc12345" })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);

    // Policy update records audit
    let (status, policy) = request(
        &world.app,
        "PATCH",
        "/v1/client-policy",
        Some(&world.access_token),
        Some(serde_json::json!({ "notificationPreviewAllowed": true })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(policy["notificationPreviewAllowed"], true);

    let (_, page2) = request(
        &world.app,
        "GET",
        "/v1/audit-events?limit=50",
        Some(&world.access_token),
        None,
    )
    .await;
    let actions: Vec<&str> = page2["events"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["action"].as_str().unwrap())
        .collect();
    assert!(actions.contains(&"settlement.confirm"));
    assert!(actions.contains(&"policy.update"));
    assert!(!actions.contains(&"settlement.reject"));
}

#[tokio::test]
async fn client_policy_put_and_patch_require_manage_and_audit() {
    let world = setup().await;

    let viewer = world
        .db
        .create_user("policy-viewer", "Viewer")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, viewer, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(viewer).await.unwrap();
    let viewer_token = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "ios",
        }),
        None,
    )
    .await;
    let (status, problem) = request(
        &world.app,
        "PUT",
        "/v1/client-policy",
        Some(viewer_token["accessToken"].as_str().unwrap()),
        Some(serde_json::json!({ "spotlightIndexingAllowed": true })),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_eq!(problem["code"], "notAuthorized");

    let (status, policy) = request(
        &world.app,
        "PUT",
        "/v1/client-policy",
        Some(&world.access_token),
        Some(serde_json::json!({
            "aiPolicy": "aiDisabled",
            "spotlightIndexingAllowed": true,
            "cacheRetentionDays": 30,
            "notificationPreviewAllowed": false
        })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(policy["aiPolicy"], "aiDisabled");
    assert_eq!(policy["spotlightIndexingAllowed"], true);
    assert_eq!(policy["cacheRetentionDays"], 30);
    assert_eq!(policy["notificationPreviewAllowed"], false);
    assert_eq!(policy["requireLocalAuthForSensitiveActions"], true);

    let (status, policy) = request(
        &world.app,
        "PATCH",
        "/v1/client-policy",
        Some(&world.access_token),
        Some(serde_json::json!({ "cacheRetentionDays": 14 })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(policy["cacheRetentionDays"], 14);
    assert_eq!(policy["aiPolicy"], "aiDisabled");
    assert_eq!(policy["requireLocalAuthForSensitiveActions"], true);

    let (status, policy) = request(
        &world.app,
        "PATCH",
        "/v1/client-policy",
        Some(&world.access_token),
        Some(serde_json::json!({ "requireLocalAuthForSensitiveActions": false })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(policy["requireLocalAuthForSensitiveActions"], false);
    assert_eq!(policy["cacheRetentionDays"], 14);

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/audit-events?limit=50",
        Some(&world.access_token),
        None,
    )
    .await;
    let policy_updates: Vec<_> = page["events"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|e| e["action"] == "policy.update")
        .collect();
    assert!(policy_updates.len() >= 2);
    assert!(policy_updates
        .iter()
        .all(|e| e["resourceType"] == "clientPolicy"));
    assert!(policy_updates
        .iter()
        .all(|e| e["detail"].get("xml").is_none() && e["detail"].get("token").is_none()));
}

#[tokio::test]
async fn invoice_source_requires_export_raw_and_audits_owner_download() {
    let world = setup().await;
    let xml = br#"<?xml version="1.0"?><Faktura><Numer>FV/SRC/1</Numer></Faktura>"#;
    let invoice_id = world
        .db
        .upsert_invoice(world.org_a, &sample_invoice(42, PaymentState::Unpaid))
        .await
        .unwrap();
    world
        .db
        .attach_invoice_source(world.org_a, invoice_id, "application/xml", xml)
        .await
        .unwrap();

    let viewer = world.db.create_user("src-viewer", "Viewer").await.unwrap();
    world
        .db
        .add_member(world.org_a, viewer, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(viewer).await.unwrap();
    let viewer_token = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token", "enrollmentToken": enrollment, "platform": "ios",
        }),
        None,
    )
    .await;
    let (status, problem) = request(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}/source"),
        Some(viewer_token["accessToken"].as_str().unwrap()),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_eq!(problem["code"], "notAuthorized");

    let (status, headers, body) = request_raw(
        &world.app,
        "GET",
        &format!("/v1/invoices/{invoice_id}/source"),
        Some(&world.access_token),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body, xml);
    assert!(headers
        .get(header::CONTENT_DISPOSITION)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.contains("attachment")));

    let (_, page) = request(
        &world.app,
        "GET",
        "/v1/audit-events?limit=50",
        Some(&world.access_token),
        None,
    )
    .await;
    let export = page["events"]
        .as_array()
        .unwrap()
        .iter()
        .find(|e| e["action"] == "invoice.export_raw")
        .expect("export audit");
    assert_eq!(export["resourceType"], "invoice");
    assert_eq!(export["detail"]["byteLength"], xml.len() as i64);
    assert!(export["detail"].get("content").is_none());
}

async fn request_raw(
    app: &Router,
    method: &str,
    path: &str,
    token: Option<&str>,
) -> (StatusCode, axum::http::HeaderMap, Vec<u8>) {
    let mut builder = Request::builder().method(method).uri(path);
    if let Some(token) = token {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
    }
    let response = app
        .clone()
        .oneshot(builder.body(Body::empty()).unwrap())
        .await
        .unwrap();
    let status = response.status();
    let headers = response.headers().clone();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap()
        .to_vec();
    (status, headers, bytes)
}

#[tokio::test]
async fn oidc_dev_identity_pkce_issues_device_bound_tokens_and_lists_sessions() {
    use ksefolio_persistence::oidc::verify_s256;
    use sha2::{Digest, Sha256};

    let (db, guard) = fresh_db().await;
    let _ = db.create_user("dev-user", "Dev User").await.unwrap();
    let app = router(AppState::for_dev_identity_tests(db.clone()));

    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
    let challenge = {
        use base64::engine::general_purpose::URL_SAFE_NO_PAD;
        use base64::Engine;
        URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
    };
    assert!(verify_s256(verifier, &challenge));

    let client_state = "client-state-1";
    let redirect_uri = "ksef://auth/callback";
    let authorize_path = format!(
        "/v1/auth/authorize?redirect_uri={}&code_challenge={}&code_challenge_method=S256&state={}&platform=macos",
        urlencoding_query(redirect_uri),
        urlencoding_query(&challenge),
        urlencoding_query(client_state),
    );

    let response = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(&authorize_path)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::TEMPORARY_REDIRECT);
    let location = response
        .headers()
        .get(header::LOCATION)
        .unwrap()
        .to_str()
        .unwrap()
        .to_string();
    assert!(location.contains("/v1/auth/dev/complete?"));

    let complete_path = location
        .strip_prefix("http://127.0.0.1:8080")
        .unwrap_or(&location);
    let response = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(complete_path)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::TEMPORARY_REDIRECT);
    let app_redirect = response
        .headers()
        .get(header::LOCATION)
        .unwrap()
        .to_str()
        .unwrap()
        .to_string();
    assert!(app_redirect.starts_with("ksef://auth/callback?"));
    let code = query_param(&app_redirect, "code").expect("app code");
    let state = query_param(&app_redirect, "state").expect("state");
    assert_eq!(state, client_state);

    let body = post_json(
        &app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "authorization_code",
            "code": code,
            "codeVerifier": verifier,
            "redirectUri": redirect_uri,
            "platform": "macos",
        }),
        None,
    )
    .await;
    let access = body["accessToken"].as_str().unwrap().to_string();
    assert!(!body["refreshToken"].as_str().unwrap().is_empty());

    let (status, sessions) = request(&app, "GET", "/v1/sessions", Some(&access), None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(sessions["sessions"].as_array().unwrap().len(), 1);
    assert_eq!(sessions["sessions"][0]["current"], true);

    let session_id = sessions["sessions"][0]["id"].as_str().unwrap();
    let (status, _) = request(
        &app,
        "DELETE",
        &format!("/v1/sessions/{session_id}"),
        Some(&access),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    let (status, _) = request(&app, "GET", "/v1/sessions", Some(&access), None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    drop(guard);
}

#[tokio::test]
async fn org_export_and_deletion_request_respect_legal_hold() {
    use ksefolio_job_runner::JOB_ORG_EXPORT;
    use rust_decimal::Decimal;

    let world = setup().await;
    let invoice_id = world
        .db
        .upsert_invoice(world.org_a, &sample_invoice(1, PaymentState::Unpaid))
        .await
        .unwrap();

    // Seed one settlement event so the export payload is non-empty.
    let mut tx = world.db.org_tx(world.org_a).await.unwrap();
    sqlx::query(
        "insert into settlement_events
            (organization_id, invoice_id, kind, amount, currency, occurred_at, note, idempotency_key)
         values ($1, $2, 'manual', $3, 'PLN', now(), 'test', 'export-seed-1')",
    )
    .bind(world.org_a)
    .bind(invoice_id)
    .bind(Decimal::new(1000, 2))
    .execute(&mut *tx)
    .await
    .unwrap();
    tx.commit().await.unwrap();

    let path = format!("/v1/organizations/{}/exports", world.org_a);
    let (status, accepted) = request_with_idempotency(
        &world.app,
        "POST",
        &path,
        Some(&world.access_token),
        Some(serde_json::json!({ "format": "json", "includeRaw": false })),
        Some("privacy-export-1"),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{accepted}");
    assert_eq!(accepted["status"], "queued");
    let export_id = accepted["id"].as_str().unwrap().to_string();

    let (status, replayed) = request_with_idempotency(
        &world.app,
        "POST",
        &path,
        Some(&world.access_token),
        Some(serde_json::json!({ "format": "json", "includeRaw": false })),
        Some("privacy-export-1"),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{replayed}");
    assert_eq!(replayed["id"], export_id);

    let claimed = world
        .db
        .claim_next_job("export-w", 30)
        .await
        .unwrap()
        .expect("org.export claim");
    assert_eq!(claimed.kind, JOB_ORG_EXPORT);
    world
        .db
        .handle_job(&claimed.kind, &claimed.payload)
        .await
        .unwrap();
    world
        .db
        .complete_job(claimed.id, "export-w", claimed.attempt)
        .await
        .unwrap();

    let (status, detail) = request(
        &world.app,
        "GET",
        &format!("{path}/{export_id}"),
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{detail}");
    assert_eq!(detail["status"], "completed");
    assert_eq!(detail["invoiceCount"], 1);
    assert_eq!(detail["settlementCount"], 1);
    let download_path = detail["downloadPath"].as_str().expect("downloadPath");
    assert!(download_path.starts_with("/v1/exports/download/"));
    let command_stores_download_path: bool = sqlx::query_scalar(
        "select result_body ? 'downloadPath'
           from data_export_commands
          where organization_id = $1 and export_id = $2",
    )
    .bind(world.org_a)
    .bind(Uuid::parse_str(&export_id).unwrap())
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert!(
        !command_stores_download_path,
        "opaque export download paths must not be retained in durable command JSON"
    );
    let legacy_download_hash_columns: i64 = sqlx::query_scalar(
        "select count(*)
           from information_schema.columns
          where table_schema = 'public'
            and table_name = 'data_exports'
            and column_name = 'download_token_hash'",
    )
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert_eq!(
        legacy_download_hash_columns, 0,
        "the authoritative download hash belongs only in requester-bound grants"
    );

    let (status, me) = request(
        &world.app,
        "GET",
        "/v1/me/export",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{me}");
    assert_eq!(me["id"], export_id);
    let latest_download_path = me["downloadPath"]
        .as_str()
        .expect("latest downloadPath")
        .to_string();
    assert_ne!(
        latest_download_path, download_path,
        "each authenticated requester poll must mint a fresh opaque export token"
    );

    let mut concurrent_polls = tokio::task::JoinSet::new();
    for _ in 0..16 {
        let app = world.app.clone();
        let access_token = world.access_token.clone();
        concurrent_polls.spawn(async move {
            request(&app, "GET", "/v1/me/export", Some(&access_token), None).await
        });
    }
    let mut current_download_path = latest_download_path;
    while let Some(result) = concurrent_polls.join_next().await {
        let (status, polled) = result.expect("concurrent export poll");
        assert_eq!(status, StatusCode::OK, "{polled}");
        current_download_path = polled["downloadPath"]
            .as_str()
            .expect("polled downloadPath")
            .to_string();
    }
    let retained_grants: i64 = sqlx::query_scalar(
        "select count(*) from data_export_download_grants
          where organization_id = $1 and export_id = $2",
    )
    .bind(world.org_a)
    .bind(Uuid::parse_str(&export_id).unwrap())
    .fetch_one(world.db.pool())
    .await
    .unwrap();
    assert!(
        retained_grants <= 8,
        "download grants must remain bounded per export, got {retained_grants}"
    );

    let (status, bytes) = request_bytes(
        &world.app,
        "GET",
        &current_download_path,
        Some(&world.access_token),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let exported: Value = serde_json::from_slice(&bytes).expect("export json");
    assert_eq!(exported["schema"], "ksefolio.orgExport.v1");
    assert_eq!(exported["invoices"].as_array().unwrap().len(), 1);
    assert_eq!(exported["settlements"].as_array().unwrap().len(), 1);
    assert!(exported["invoices"][0].get("rawXmlBase64").is_none());

    // includeRaw without owner capability is denied for a viewer.
    let viewer = world
        .db
        .create_user("viewer-subject", "Viewer")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, viewer, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(viewer).await.unwrap();
    let viewer_tokens = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "ios",
        }),
        None,
    )
    .await;
    let viewer_access = viewer_tokens["accessToken"].as_str().unwrap();
    let (status, viewer_detail) = request(
        &world.app,
        "GET",
        &format!("{path}/{export_id}"),
        Some(viewer_access),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{viewer_detail}");
    assert_eq!(viewer_detail["status"], "completed");
    assert!(
        viewer_detail.get("downloadPath").is_none(),
        "only the requesting user may receive an opaque export download path"
    );

    let (status, denied) = request_with_idempotency(
        &world.app,
        "POST",
        &path,
        Some(viewer_access),
        Some(serde_json::json!({ "format": "zip", "includeRaw": true })),
        Some("privacy-export-raw-denied"),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{denied}");

    // Deletion request clears sessions; org invoices remain.
    let (status, deletion) = request(
        &world.app,
        "POST",
        "/v1/me/deletion-request",
        Some(&world.access_token),
        Some(serde_json::json!({ "acknowledgeLegalHold": true })),
    )
    .await;
    assert_eq!(status, StatusCode::ACCEPTED, "{deletion}");
    assert_eq!(deletion["status"], "operator_review");
    assert_eq!(deletion["operatorProcess"], "self_host_operator_review");
    assert!(deletion["legalHoldNote"]
        .as_str()
        .unwrap()
        .contains("legal-hold"));
    assert!(deletion["sessionsCleared"].as_i64().unwrap() >= 1);

    let (status, _) = request(
        &world.app,
        "GET",
        "/v1/me/export",
        Some(&world.access_token),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let remaining: i64 =
        sqlx::query_scalar("select count(*) from invoices where organization_id = $1")
            .bind(world.org_a)
            .fetch_one(world.db.pool())
            .await
            .unwrap();
    assert_eq!(
        remaining, 1,
        "legal hold: org invoices must survive deletion request"
    );
}

#[tokio::test]
async fn org_export_authorization_does_not_borrow_owner_role_from_active_organization() {
    let world = setup().await;
    let user = world
        .db
        .create_user("multi-org-owner-viewer", "Multi Org Owner Viewer")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, user, Role::Owner)
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_b, user, Role::Viewer)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(user).await.unwrap();
    let tokens = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "macos",
        }),
        None,
    )
    .await;

    let (status, problem) = request_with_organization_and_idempotency(
        &world.app,
        "POST",
        &format!("/v1/organizations/{}/exports", world.org_b),
        tokens["accessToken"].as_str().unwrap(),
        world.org_a,
        serde_json::json!({ "format": "zip", "includeRaw": true }),
        "multi-org-raw-export-denied",
    )
    .await;

    assert_eq!(status, StatusCode::FORBIDDEN, "{problem}");
    assert_eq!(problem["code"], "notAuthorized");
    assert_eq!(problem["detail"], "Capability invoice.export_raw required");
}

#[tokio::test]
async fn org_export_authorization_uses_owner_role_from_path_organization() {
    let world = setup().await;
    let user = world
        .db
        .create_user("multi-org-viewer-owner", "Multi Org Viewer Owner")
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_a, user, Role::Viewer)
        .await
        .unwrap();
    world
        .db
        .add_member(world.org_b, user, Role::Owner)
        .await
        .unwrap();
    let enrollment = world.db.create_enrollment_token(user).await.unwrap();
    let tokens = post_json(
        &world.app,
        "/v1/auth/token",
        &serde_json::json!({
            "grantType": "enrollment_token",
            "enrollmentToken": enrollment,
            "platform": "macos",
        }),
        None,
    )
    .await;

    let (status, accepted) = request_with_organization_and_idempotency(
        &world.app,
        "POST",
        &format!("/v1/organizations/{}/exports", world.org_b),
        tokens["accessToken"].as_str().unwrap(),
        world.org_a,
        serde_json::json!({ "format": "zip", "includeRaw": true }),
        "multi-org-raw-export-allowed",
    )
    .await;

    assert_eq!(status, StatusCode::ACCEPTED, "{accepted}");
    assert_eq!(accepted["status"], "queued");
}

async fn request_with_organization_and_idempotency(
    app: &Router,
    method: &str,
    path: &str,
    token: &str,
    organization_id: Uuid,
    body: Value,
    idempotency_key: &str,
) -> (StatusCode, Value) {
    let request = Request::builder()
        .method(method)
        .uri(path)
        .header(header::AUTHORIZATION, format!("Bearer {token}"))
        .header("x-ksef-organization", organization_id.to_string())
        .header("idempotency-key", idempotency_key)
        .header(header::CONTENT_TYPE, "application/json")
        .body(Body::from(body.to_string()))
        .unwrap();
    let response = app.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap();
    let value = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(Value::Null)
    };
    (status, value)
}

async fn request_with_idempotency(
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
        serde_json::from_slice(&bytes).unwrap_or(Value::Null)
    };
    (status, value)
}

async fn request_bytes(
    app: &Router,
    method: &str,
    path: &str,
    token: Option<&str>,
) -> (StatusCode, Vec<u8>) {
    let mut builder = Request::builder().method(method).uri(path);
    if let Some(token) = token {
        builder = builder.header(header::AUTHORIZATION, format!("Bearer {token}"));
    }
    let request = builder.body(Body::empty()).unwrap();
    let response = app.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap()
        .to_vec();
    (status, bytes)
}

fn urlencoding_query(input: &str) -> String {
    input
        .replace(':', "%3A")
        .replace('/', "%2F")
        .replace('?', "%3F")
        .replace('&', "%26")
        .replace('=', "%3D")
        .replace('+', "%2B")
}

fn query_param(url: &str, key: &str) -> Option<String> {
    let query = url.split_once('?')?.1;
    for pair in query.split('&') {
        let (k, v) = pair.split_once('=')?;
        if k == key {
            return Some(v.to_string());
        }
    }
    None
}

fn urlencode(input: &str) -> String {
    input.replace('|', "%7C")
}
