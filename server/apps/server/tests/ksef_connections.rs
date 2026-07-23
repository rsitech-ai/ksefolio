//! KSeF credential metadata API (design §13). No private keys / no P12 fixtures.

mod common;

use axum::body::Body;
use axum::http::{header, Request, StatusCode};
use axum::Router;
use chrono::{Duration, Utc};
use ksefolio_api_server::{router, AppState};
use ksefolio_domain::Role;
use ksefolio_persistence::Db;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tower::ServiceExt;
use uuid::Uuid;

use common::destructive_test_database_url;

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
        .unwrap();
    db.migrate().await.unwrap();
    (db, guard)
}

async fn enroll(app: &Router, enrollment: &str) -> String {
    let req = Request::builder()
        .method("POST")
        .uri("/v1/auth/token")
        .header(header::CONTENT_TYPE, "application/json")
        .body(Body::from(
            json!({
                "grantType": "enrollment_token",
                "enrollmentToken": enrollment,
                "platform": "macos",
            })
            .to_string(),
        ))
        .unwrap();
    let resp = app.clone().oneshot(req).await.unwrap();
    let bytes = axum::body::to_bytes(resp.into_body(), 1 << 20)
        .await
        .unwrap();
    serde_json::from_slice::<Value>(&bytes).unwrap()["accessToken"]
        .as_str()
        .unwrap()
        .to_string()
}

async fn call(
    app: &Router,
    method: &str,
    path: &str,
    token: &str,
    org: Uuid,
    body: Option<Value>,
) -> (StatusCode, Value) {
    let b = Request::builder()
        .method(method)
        .uri(path)
        .header(header::AUTHORIZATION, format!("Bearer {token}"))
        .header("x-ksef-organization", org.to_string());
    let req = match body {
        Some(v) => b
            .header(header::CONTENT_TYPE, "application/json")
            .body(Body::from(v.to_string()))
            .unwrap(),
        None => b.body(Body::empty()).unwrap(),
    };
    let resp = app.clone().oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = axum::body::to_bytes(resp.into_body(), 1 << 20)
        .await
        .unwrap();
    let value = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(Value::Null)
    };
    (status, value)
}

fn meta(suffix: &str, days: i64) -> Value {
    let fp = hex::encode(Sha256::digest(format!("ephemeral-{suffix}").as_bytes()));
    json!({
        "certificateSerial": format!("SER-{suffix}"),
        "certificateFingerprint": fp,
        "subject": format!("CN=Ephemeral {suffix}"),
        "validFrom": (Utc::now() - Duration::days(30)).to_rfc3339(),
        "validUntil": (Utc::now() + Duration::days(days)).to_rfc3339(),
        "providerKind": "memory_test",
        "providerKeyReference": format!("memory://{suffix}"),
    })
}

fn assert_no_key(v: &Value) {
    let s = v.to_string().to_ascii_lowercase();
    assert!(!s.contains("private key") && !s.contains("begin private"));
}

#[tokio::test]
async fn credential_metadata_crud_and_dashboard_alert() {
    let (db, _g) = fresh_db().await;
    let org = db
        .create_organization("Org", Some("5260250274"))
        .await
        .unwrap();
    let owner = db.create_user("c-owner", "Owner").await.unwrap();
    db.add_member(org, owner, Role::Owner).await.unwrap();
    let viewer = db.create_user("c-viewer", "Viewer").await.unwrap();
    db.add_member(org, viewer, Role::Viewer).await.unwrap();
    let app = router(AppState::for_tests(db.clone()));
    let owner_tok = enroll(&app, &db.create_enrollment_token(owner).await.unwrap()).await;
    let viewer_tok = enroll(&app, &db.create_enrollment_token(viewer).await.unwrap()).await;

    let (st, created) = call(
        &app,
        "POST",
        "/v1/ksef-connections",
        &owner_tok,
        org,
        Some(meta("A", 10)),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED, "{created}");
    assert_eq!(created["status"], "active");
    assert_no_key(&created);
    let id = created["id"].as_str().unwrap().to_string();

    let (st, listed) = call(&app, "GET", "/v1/ksef-connections", &viewer_tok, org, None).await;
    assert_eq!(st, StatusCode::OK);
    assert_eq!(listed["connections"].as_array().unwrap().len(), 1);

    let (st, denied) = call(
        &app,
        "POST",
        "/v1/ksef-connections",
        &viewer_tok,
        org,
        Some(meta("X", 30)),
    )
    .await;
    assert_eq!(st, StatusCode::FORBIDDEN, "{denied}");

    let (st, dash) = call(&app, "GET", "/v1/dashboard", &owner_tok, org, None).await;
    assert_eq!(st, StatusCode::OK, "{dash}");
    assert!(dash["certificateAlerts"]
        .as_array()
        .unwrap()
        .iter()
        .any(|a| a["credentialID"] == id));
    assert_no_key(&dash);

    let (st, rotated) = call(
        &app,
        "POST",
        &format!("/v1/ksef-connections/{id}/rotate"),
        &owner_tok,
        org,
        Some(meta("B", 400)),
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{rotated}");
    let new_id = rotated["id"].as_str().unwrap().to_string();

    let (st, revoked) = call(
        &app,
        "POST",
        &format!("/v1/ksef-connections/{new_id}/revoke"),
        &owner_tok,
        org,
        None,
    )
    .await;
    assert_eq!(st, StatusCode::OK, "{revoked}");
    assert_eq!(revoked["status"], "revoked");
    assert_no_key(&revoked);
}

#[tokio::test]
async fn health_ready_degrades_when_cert_expires_within_horizon() {
    let (db, _g) = fresh_db().await;
    let org = db
        .create_organization("Org", Some("5260250274"))
        .await
        .unwrap();
    let owner = db.create_user("c-ready", "Owner").await.unwrap();
    db.add_member(org, owner, Role::Owner).await.unwrap();
    let app = router(AppState::for_tests(db.clone()));
    let owner_tok = enroll(&app, &db.create_enrollment_token(owner).await.unwrap()).await;

    let (st, ready) = call(&app, "GET", "/health/ready", &owner_tok, org, None).await;
    assert_eq!(st, StatusCode::OK, "{ready}");
    assert_eq!(ready["status"], "ready");
    assert_eq!(ready["certificateExpiryWarnings"], 0);

    let (st, created) = call(
        &app,
        "POST",
        "/v1/ksef-connections",
        &owner_tok,
        org,
        Some(meta("soon", 10)),
    )
    .await;
    assert_eq!(st, StatusCode::CREATED, "{created}");

    let (st, degraded) = call(&app, "GET", "/health/ready", &owner_tok, org, None).await;
    assert_eq!(st, StatusCode::OK, "{degraded}");
    ksefolio_api_server::doctor::assert_doctor_json_shape(&degraded).expect("doctor shape");
    assert_eq!(degraded["status"], "degraded");
    assert!(degraded["certificateExpiryWarnings"].as_i64().unwrap() >= 1);
    assert_eq!(
        degraded["certificateWarningHorizonDays"].as_i64().unwrap(),
        ksefolio_persistence::credentials::CERT_WARNING_DAYS
    );
}
