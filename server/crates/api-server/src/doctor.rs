//! Shared dependency diagnostics for `ksefolio-server doctor` and `/health/ready`.
//!
//! Reports never include secrets, credentials, endpoints, or exception strings.
//!
//! Status values:
//! - `ready` — dependencies up, no cert warnings
//! - `degraded` — dependencies up, but active credentials expire within
//!   [`CERT_WARNING_DAYS`]
//! - `notReady` — database or object store unavailable (HTTP 503)

use ksefolio_object_storage::probe_from_env;
use ksefolio_persistence::credentials::CERT_WARNING_DAYS;
use ksefolio_persistence::Db;
use serde::Serialize;
use serde_json::{json, Value};

use crate::identity_config::IdentityConfig;
use crate::oidc::{OidcClient, CLOCK_SKEW_SECONDS};

/// Stable keys present in doctor / readiness JSON (camelCase).
pub const DOCTOR_JSON_KEYS: &[&str] = &[
    "status",
    "database",
    "migrationsPending",
    "objectStore",
    "oidc",
    "clockSkew",
    "certificateExpiryWarnings",
    "certificateWarningHorizonDays",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DoctorReport {
    pub status: &'static str,
    pub database: DatabaseStatus,
    pub migrations_pending: i64,
    pub object_store: ObjectStoreStatus,
    pub oidc: OidcStatus,
    pub clock_skew: ClockSkewNote,
    pub certificate_expiry_warnings: i64,
    /// Active credentials with `valid_until` within this many days (inclusive) count as warnings.
    pub certificate_warning_horizon_days: i64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DatabaseStatus {
    pub ok: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ObjectStoreStatus {
    pub kind: String,
    pub reachable: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OidcStatus {
    /// `ok` | `error` | `dev-identity` | `unconfigured`
    pub status: String,
    pub reachable: Option<bool>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClockSkewNote {
    pub allowed_skew_seconds: i64,
    pub database_skew_seconds: i64,
    pub note: String,
}

impl DoctorReport {
    /// Traffic may be accepted (database + object store up).
    pub fn is_ready(&self) -> bool {
        self.database.ok && self.object_store.reachable
    }

    /// Ready for traffic but cert expiry within the warning horizon.
    pub fn is_degraded(&self) -> bool {
        self.is_ready() && self.certificate_expiry_warnings > 0
    }

    fn compute_status(ready: bool, certificate_expiry_warnings: i64) -> &'static str {
        if !ready {
            "notReady"
        } else if certificate_expiry_warnings > 0 {
            "degraded"
        } else {
            "ready"
        }
    }

    pub fn to_json(&self) -> Value {
        serde_json::to_value(self).unwrap_or_else(|_| json!({ "status": "notReady" }))
    }
}

/// Default PagerDuty Events API v2 enqueue URL.
pub const PAGERDUTY_EVENTS_URL: &str = "https://events.pagerduty.com/v2/enqueue";

/// Dedup key for cert-expiry triggers (stable across doctor cron runs).
pub const CERT_EXPIRY_DEDUP_KEY: &str = "ksefolio/certificate_expiry";

/// Optional fan-out targets for [`emit_cert_expiry_alert`]. Unset = log/metric only.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CertExpiryAlertTargets {
    /// Generic JSON POST (`KSEFOLIO_ALERT_WEBHOOK`).
    pub webhook_url: Option<String>,
    /// PagerDuty Events API v2 routing key (`KSEFOLIO_PAGERDUTY_ROUTING_KEY`).
    pub pagerduty_routing_key: Option<String>,
    /// Override PD enqueue URL (tests / private proxy). Default [`PAGERDUTY_EVENTS_URL`].
    pub pagerduty_events_url: Option<String>,
}

impl CertExpiryAlertTargets {
    /// Read optional ops env. Empty strings are treated as unset.
    pub fn from_env() -> Self {
        Self {
            webhook_url: non_empty_env("KSEFOLIO_ALERT_WEBHOOK"),
            pagerduty_routing_key: non_empty_env("KSEFOLIO_PAGERDUTY_ROUTING_KEY"),
            pagerduty_events_url: non_empty_env("KSEFOLIO_PAGERDUTY_EVENTS_URL"),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.webhook_url.is_none() && self.pagerduty_routing_key.is_none()
    }
}

fn non_empty_env(key: &str) -> Option<String> {
    std::env::var(key)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

/// Generic webhook body (any receiver: Slack-compatible bridge, custom, etc.).
pub fn cert_expiry_webhook_body(warnings: i64) -> Value {
    json!({
        "source": "ksefolio",
        "alert": "certificate_expiry",
        "severity": "warning",
        "certificateExpiryWarnings": warnings,
        "warningHorizonDays": CERT_WARNING_DAYS,
        "message": "certificate expiry within warning horizon",
    })
}

/// PagerDuty Events API v2 trigger payload (routing key never logged).
pub fn pagerduty_cert_expiry_body(warnings: i64, routing_key: &str) -> Value {
    json!({
        "routing_key": routing_key,
        "event_action": "trigger",
        "dedup_key": CERT_EXPIRY_DEDUP_KEY,
        "payload": {
            "summary": format!(
                "KSeFolio: {warnings} certificate(s) expire within {CERT_WARNING_DAYS} days"
            ),
            "severity": "warning",
            "source": "ksefolio-doctor",
            "component": "ksef_credentials",
            "group": "certificate_expiry",
            "class": "ops",
            "custom_details": {
                "certificateExpiryWarnings": warnings,
                "warningHorizonDays": CERT_WARNING_DAYS,
            }
        }
    })
}

/// Ops alert hook for certificate expiry (log + optional OTEL gauge + optional webhook/PD).
///
/// Community default (env unset): log + metric only. When `KSEFOLIO_ALERT_WEBHOOK`
/// and/or `KSEFOLIO_PAGERDUTY_ROUTING_KEY` are set, POSTs on `warnings > 0`.
/// Delivery failures are logged and do not change doctor exit semantics.
///
/// ponytail: fire-and-forget HTTP, no retry/dedupe store/auto-resolve. Ceiling:
/// not a full on-call stack. Upgrade: durable alert outbox + change_key resolve
/// when warnings return to zero.
pub async fn emit_cert_expiry_alert(warnings: i64) {
    emit_cert_expiry_alert_with(warnings, &CertExpiryAlertTargets::from_env()).await;
}

/// Testable entry: same as [`emit_cert_expiry_alert`] with explicit targets.
pub async fn emit_cert_expiry_alert_with(warnings: i64, targets: &CertExpiryAlertTargets) {
    let warnings_u64 = warnings.max(0) as u64;
    ksefolio_telemetry::record_certificate_expiry_warnings(warnings_u64);
    if warnings <= 0 {
        return;
    }
    tracing::warn!(
        certificate_expiry_warnings = warnings,
        warning_horizon_days = CERT_WARNING_DAYS,
        webhook_configured = targets.webhook_url.is_some(),
        pagerduty_configured = targets.pagerduty_routing_key.is_some(),
        "certificate expiry within warning horizon"
    );
    if targets.is_empty() {
        return;
    }
    if let Some(url) = targets.webhook_url.as_deref() {
        post_alert_json(url, &cert_expiry_webhook_body(warnings), "alert_webhook").await;
    }
    if let Some(key) = targets.pagerduty_routing_key.as_deref() {
        let url = targets
            .pagerduty_events_url
            .as_deref()
            .unwrap_or(PAGERDUTY_EVENTS_URL);
        post_alert_json(url, &pagerduty_cert_expiry_body(warnings, key), "pagerduty").await;
    }
}

async fn post_alert_json(url: &str, body: &Value, channel: &'static str) {
    let client = match reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(std::time::Duration::from_secs(10))
        .build()
    {
        Ok(c) => c,
        Err(err) => {
            tracing::warn!(channel, error = %err, "cert expiry alert http client failed");
            return;
        }
    };
    match client.post(url).json(body).send().await {
        Ok(resp) if resp.status().is_success() => {
            tracing::info!(channel, status = %resp.status(), "cert expiry alert delivered");
        }
        Ok(resp) => {
            tracing::warn!(
                channel,
                status = %resp.status(),
                "cert expiry alert delivery rejected"
            );
        }
        Err(err) => {
            tracing::warn!(channel, error = %err, "cert expiry alert delivery failed");
        }
    }
}

/// Collect readiness diagnostics without secrets.
pub async fn collect_report(db: &Db, identity: &IdentityConfig, oidc: &OidcClient) -> DoctorReport {
    let database_ok = sqlx::query("select 1").execute(db.pool()).await.is_ok();

    let migrations_pending = if database_ok {
        db.pending_migration_count().await.unwrap_or(-1)
    } else {
        -1
    };

    let probe = probe_from_env().await;
    let object_store = ObjectStoreStatus {
        kind: probe.kind.into(),
        reachable: probe.reachable,
    };

    let oidc_status = match &identity.oidc {
        Some(cfg) => match oidc.discover(&cfg.issuer).await {
            Ok(_) => OidcStatus {
                status: "ok".into(),
                reachable: Some(true),
            },
            Err(_) => OidcStatus {
                status: "error".into(),
                reachable: Some(false),
            },
        },
        None if identity.dev_identity => OidcStatus {
            status: "dev-identity".into(),
            reachable: None,
        },
        None => OidcStatus {
            status: "unconfigured".into(),
            reachable: None,
        },
    };

    let database_skew_seconds = if database_ok {
        db.database_clock_skew_seconds().await.unwrap_or(0)
    } else {
        0
    };
    let clock_skew = ClockSkewNote {
        allowed_skew_seconds: CLOCK_SKEW_SECONDS,
        database_skew_seconds,
        note: format!(
            "JWT exp tolerance is {CLOCK_SKEW_SECONDS}s; |db_now - local_utc| = {database_skew_seconds}s"
        ),
    };

    let certificate_expiry_warnings = if database_ok {
        db.certificate_expiry_warning_count().await.unwrap_or(0)
    } else {
        0
    };

    // Gauge only here — warn log is reserved for doctor CLI / explicit alert hook
    // so frequent `/health/ready` probes do not spam logs.
    ksefolio_telemetry::record_certificate_expiry_warnings(
        certificate_expiry_warnings.max(0) as u64
    );

    let ready = database_ok && object_store.reachable;
    DoctorReport {
        status: DoctorReport::compute_status(ready, certificate_expiry_warnings),
        database: DatabaseStatus { ok: database_ok },
        migrations_pending,
        object_store,
        oidc: oidc_status,
        clock_skew,
        certificate_expiry_warnings,
        certificate_warning_horizon_days: CERT_WARNING_DAYS,
    }
}

/// Human-readable doctor CLI output (no secrets).
pub fn format_text(report: &DoctorReport) -> String {
    let oidc = match report.oidc.reachable {
        Some(true) => format!("{} reachable", report.oidc.status),
        Some(false) => format!("{} unreachable", report.oidc.status),
        None => report.oidc.status.clone(),
    };
    format!(
        "database:   {}\n\
         migrations: {} pending\n\
         objects:    {} {}\n\
         oidc:       {oidc}\n\
         clock:      allowedSkewSeconds={} databaseSkewSeconds={}\n\
         certs:      {} expiry warnings (horizon {}d)\n\
         status:     {}\n",
        if report.database.ok { "ok" } else { "error" },
        report.migrations_pending,
        report.object_store.kind,
        if report.object_store.reachable {
            "reachable"
        } else {
            "unreachable"
        },
        report.clock_skew.allowed_skew_seconds,
        report.clock_skew.database_skew_seconds,
        report.certificate_expiry_warnings,
        report.certificate_warning_horizon_days,
        report.status,
    )
}

/// Assert doctor JSON has the expected shape (used by tests and as documentation).
pub fn assert_doctor_json_shape(value: &Value) -> Result<(), String> {
    let obj = value
        .as_object()
        .ok_or_else(|| "doctor report must be a JSON object".to_string())?;
    for key in DOCTOR_JSON_KEYS {
        if !obj.contains_key(*key) {
            return Err(format!("missing key {key}"));
        }
    }
    let status = obj
        .get("status")
        .and_then(|v| v.as_str())
        .ok_or_else(|| "status must be a string".to_string())?;
    if !matches!(status, "ready" | "degraded" | "notReady") {
        return Err(format!("unexpected status {status}"));
    }
    let db = obj
        .get("database")
        .and_then(|v| v.as_object())
        .ok_or_else(|| "database must be an object".to_string())?;
    if !db.contains_key("ok") {
        return Err("database.ok missing".into());
    }
    let store = obj
        .get("objectStore")
        .and_then(|v| v.as_object())
        .ok_or_else(|| "objectStore must be an object".to_string())?;
    for key in ["kind", "reachable"] {
        if !store.contains_key(key) {
            return Err(format!("objectStore.{key} missing"));
        }
    }
    let oidc = obj
        .get("oidc")
        .and_then(|v| v.as_object())
        .ok_or_else(|| "oidc must be an object".to_string())?;
    if !oidc.contains_key("status") {
        return Err("oidc.status missing".into());
    }
    let clock = obj
        .get("clockSkew")
        .and_then(|v| v.as_object())
        .ok_or_else(|| "clockSkew must be an object".to_string())?;
    for key in ["allowedSkewSeconds", "databaseSkewSeconds", "note"] {
        if !clock.contains_key(key) {
            return Err(format!("clockSkew.{key} missing"));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_report(status_inputs: (bool, bool, i64)) -> DoctorReport {
        let (db_ok, store_ok, warnings) = status_inputs;
        let ready = db_ok && store_ok;
        DoctorReport {
            status: DoctorReport::compute_status(ready, warnings),
            database: DatabaseStatus { ok: db_ok },
            migrations_pending: 0,
            object_store: ObjectStoreStatus {
                kind: "filesystem".into(),
                reachable: store_ok,
            },
            oidc: OidcStatus {
                status: "unconfigured".into(),
                reachable: None,
            },
            clock_skew: ClockSkewNote {
                allowed_skew_seconds: CLOCK_SKEW_SECONDS,
                database_skew_seconds: 0,
                note: "JWT exp tolerance is 60s; |db_now - local_utc| = 0s".into(),
            },
            certificate_expiry_warnings: warnings,
            certificate_warning_horizon_days: CERT_WARNING_DAYS,
        }
    }

    #[test]
    fn doctor_json_shape_keys_are_stable() {
        let report = sample_report((true, true, 0));
        let value = report.to_json();
        assert_doctor_json_shape(&value).expect("shape");
        assert_eq!(value["status"], "ready");
        assert_eq!(value["migrationsPending"], 0);
        assert_eq!(value["objectStore"]["kind"], "filesystem");
        assert_eq!(value["clockSkew"]["allowedSkewSeconds"], 60);
        assert_eq!(value["certificateExpiryWarnings"], 0);
        assert_eq!(value["certificateWarningHorizonDays"], CERT_WARNING_DAYS);
    }

    #[test]
    fn cert_warnings_surface_as_degraded_not_not_ready() {
        let report = sample_report((true, true, 2));
        assert!(report.is_ready());
        assert!(report.is_degraded());
        assert_eq!(report.status, "degraded");

        let not_ready = sample_report((false, true, 5));
        assert!(!not_ready.is_ready());
        assert!(!not_ready.is_degraded());
        assert_eq!(not_ready.status, "notReady");
    }

    #[test]
    fn doctor_text_output_contains_required_labels() {
        let report = DoctorReport {
            status: "degraded",
            database: DatabaseStatus { ok: true },
            migrations_pending: 2,
            object_store: ObjectStoreStatus {
                kind: "s3".into(),
                reachable: true,
            },
            oidc: OidcStatus {
                status: "ok".into(),
                reachable: Some(true),
            },
            clock_skew: ClockSkewNote {
                allowed_skew_seconds: CLOCK_SKEW_SECONDS,
                database_skew_seconds: 1,
                note: "n".into(),
            },
            certificate_expiry_warnings: 3,
            certificate_warning_horizon_days: CERT_WARNING_DAYS,
        };
        let text = format_text(&report);
        for needle in [
            "database:   ok",
            "migrations: 2 pending",
            "objects:    s3 reachable",
            "oidc:       ok reachable",
            "clock:      allowedSkewSeconds=60 databaseSkewSeconds=1",
            &format!("certs:      3 expiry warnings (horizon {CERT_WARNING_DAYS}d)"),
            "status:     degraded",
        ] {
            assert!(text.contains(needle), "missing {needle:?} in:\n{text}");
        }
    }

    #[tokio::test]
    async fn emit_cert_expiry_alert_is_noop_when_targets_unset() {
        // Must not panic; OTEL default off; no webhook/PD env in unit tests.
        emit_cert_expiry_alert_with(0, &CertExpiryAlertTargets::default()).await;
        emit_cert_expiry_alert_with(4, &CertExpiryAlertTargets::default()).await;
    }

    #[test]
    fn cert_expiry_webhook_body_shape() {
        let body = cert_expiry_webhook_body(3);
        assert_eq!(body["source"], "ksefolio");
        assert_eq!(body["alert"], "certificate_expiry");
        assert_eq!(body["severity"], "warning");
        assert_eq!(body["certificateExpiryWarnings"], 3);
        assert_eq!(body["warningHorizonDays"], CERT_WARNING_DAYS);
    }

    #[test]
    fn pagerduty_body_uses_dedup_and_omits_nothing_critical() {
        let body = pagerduty_cert_expiry_body(2, "routing-key-test");
        assert_eq!(body["routing_key"], "routing-key-test");
        assert_eq!(body["event_action"], "trigger");
        assert_eq!(body["dedup_key"], CERT_EXPIRY_DEDUP_KEY);
        assert_eq!(body["payload"]["severity"], "warning");
        assert_eq!(
            body["payload"]["custom_details"]["certificateExpiryWarnings"],
            2
        );
        let summary = body["payload"]["summary"].as_str().unwrap_or("");
        assert!(summary.contains("2 certificate"));
        assert!(summary.contains(&CERT_WARNING_DAYS.to_string()));
    }

    #[tokio::test]
    async fn webhook_posts_when_configured() {
        use axum::routing::post;
        use axum::{Json, Router};
        use std::sync::{Arc, Mutex};

        let received: Arc<Mutex<Option<Value>>> = Arc::new(Mutex::new(None));
        let slot = Arc::clone(&received);
        let app = Router::new().route(
            "/hook",
            post(move |Json(v): Json<Value>| {
                let slot = Arc::clone(&slot);
                async move {
                    *slot.lock().expect("lock") = Some(v);
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            axum::serve(listener, app).await.expect("serve");
        });

        let targets = CertExpiryAlertTargets {
            webhook_url: Some(format!("http://{addr}/hook")),
            pagerduty_routing_key: None,
            pagerduty_events_url: None,
        };
        emit_cert_expiry_alert_with(5, &targets).await;

        // Brief poll — local loopback should be near-instant.
        let mut body = None;
        for _ in 0..50 {
            body = received.lock().expect("lock").clone();
            if body.is_some() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        let body = body.expect("webhook body received");
        assert_eq!(body["certificateExpiryWarnings"], 5);
        assert_eq!(body["alert"], "certificate_expiry");
    }

    #[tokio::test]
    async fn zero_warnings_skips_webhook_post() {
        use axum::routing::post;
        use axum::{Json, Router};
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };

        let hits = Arc::new(AtomicUsize::new(0));
        let counter = Arc::clone(&hits);
        let app = Router::new().route(
            "/hook",
            post(move |Json(_v): Json<Value>| {
                let counter = Arc::clone(&counter);
                async move {
                    counter.fetch_add(1, Ordering::SeqCst);
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            axum::serve(listener, app).await.expect("serve");
        });

        let targets = CertExpiryAlertTargets {
            webhook_url: Some(format!("http://{addr}/hook")),
            ..CertExpiryAlertTargets::default()
        };
        emit_cert_expiry_alert_with(0, &targets).await;
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        assert_eq!(hits.load(Ordering::SeqCst), 0);
    }
}
