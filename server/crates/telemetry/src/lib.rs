//! Optional OpenTelemetry for KSeFolio.
//!
//! Telemetry is **off** unless `KSEFOLIO_OTEL_ENDPOINT` is set to a non-empty
//! OTLP HTTP base URL (for example `http://otel-collector:4318`).
//!
//! When enabled:
//! - API: aggregate-safe HTTP signals (matched route, method, status, latency)
//! - Worker: job claim / handle / complete spans (`job.kind`, `job.status`,
//!   `job.attempt` only — never org financial payloads)
//! - Metrics: KSeF sync run counts/duration, job terminal counters by kind/status,
//!   reconciliation confirm/reject counters, object-store orphan/missing gauges,
//!   certificate-expiry warning gauge (see [`METRIC_NAMES`])
//!
//! Invoice, bank, and identity content must never be attached — use
//! [`redact_attributes`] before any custom attributes.

use axum::extract::{MatchedPath, Request};
use axum::middleware::Next;
use axum::response::Response;
use opentelemetry::global;
use opentelemetry::global::BoxedSpan;
use opentelemetry::metrics::{Counter, Gauge, Histogram};
use opentelemetry::trace::{Span, Status, Tracer};
use opentelemetry::{KeyValue, Value};
use opentelemetry_otlp::{MetricExporter, Protocol, SpanExporter, WithExportConfig};
use opentelemetry_sdk::metrics::SdkMeterProvider;
use opentelemetry_sdk::trace::SdkTracerProvider;
use opentelemetry_sdk::Resource;
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::OnceLock;
use std::time::Instant;
use thiserror::Error;

/// Exported metric instrument names (allowlist for tests / docs).
pub const METRIC_HTTP_SERVER_DURATION: &str = "http.server.request.duration";
pub const METRIC_KSEF_SYNC_RUNS: &str = "ksefolio.ksef_sync.runs";
pub const METRIC_KSEF_SYNC_DURATION: &str = "ksefolio.ksef_sync.duration";
pub const METRIC_JOB_TERMINAL: &str = "ksefolio.job.terminal";
pub const METRIC_RECONCILIATION_DECISIONS: &str = "ksefolio.reconciliation.decisions";
pub const METRIC_OBJECT_STORE_ORPHANS: &str = "ksefolio.object_store.orphans";
pub const METRIC_OBJECT_STORE_MISSING: &str = "ksefolio.object_store.missing";
pub const METRIC_CERTIFICATE_EXPIRY_WARNINGS: &str = "ksefolio.certificate_expiry.warnings";

/// All metric names this crate may export. Keep in sync with builders below.
pub const METRIC_NAMES: &[&str] = &[
    METRIC_HTTP_SERVER_DURATION,
    METRIC_KSEF_SYNC_RUNS,
    METRIC_KSEF_SYNC_DURATION,
    METRIC_JOB_TERMINAL,
    METRIC_RECONCILIATION_DECISIONS,
    METRIC_OBJECT_STORE_ORPHANS,
    METRIC_OBJECT_STORE_MISSING,
    METRIC_CERTIFICATE_EXPIRY_WARNINGS,
];

/// Env var that enables OTLP export when set to a non-empty base URL.
pub const ENV_OTEL_ENDPOINT: &str = "KSEFOLIO_OTEL_ENDPOINT";

static ENABLED: AtomicBool = AtomicBool::new(false);

/// Keys that must never leave the process on span/metric attributes.
const SENSITIVE_KEYS: &[&str] = &[
    "nip",
    "pesel",
    "iban",
    "account",
    "bankaccount",
    "bank_account",
    "invoice",
    "invoiceid",
    "invoice_id",
    "ksefnumber",
    "ksef_number",
    "ksefreference",
    "ksef_reference",
    "organizationid",
    "organization_id",
    "userid",
    "user_id",
    "subject",
    "email",
    "phone",
    "password",
    "secret",
    "token",
    "authorization",
    "cookie",
    "rawxml",
    "raw_xml",
    "xml",
    "amount",
    "counterpart",
    "counterparty",
    "buyer",
    "seller",
    "payload",
    "jobpayload",
    "job_payload",
];

#[derive(Debug, Error)]
pub enum TelemetryError {
    #[error("OpenTelemetry exporter build failed: {0}")]
    Exporter(String),
}

/// RAII guard: flushes and shuts down providers on drop.
pub struct TelemetryGuard {
    tracer_provider: Option<SdkTracerProvider>,
    meter_provider: Option<SdkMeterProvider>,
}

impl TelemetryGuard {
    fn disabled() -> Self {
        Self {
            tracer_provider: None,
            meter_provider: None,
        }
    }

    pub fn enabled(&self) -> bool {
        self.tracer_provider.is_some()
    }
}

impl Drop for TelemetryGuard {
    fn drop(&mut self) {
        if let Some(provider) = self.tracer_provider.take() {
            if let Err(err) = provider.shutdown() {
                tracing::warn!(error = %err, "otel tracer shutdown failed");
            }
        }
        if let Some(provider) = self.meter_provider.take() {
            if let Err(err) = provider.shutdown() {
                tracing::warn!(error = %err, "otel meter shutdown failed");
            }
        }
        ENABLED.store(false, Ordering::SeqCst);
    }
}

/// True when a non-empty endpoint string would enable export.
pub fn endpoint_configured(raw: Option<&str>) -> bool {
    raw.map(|s| !s.trim().is_empty()).unwrap_or(false)
}

/// Process-wide flag set by [`init_from_env`].
pub fn is_enabled() -> bool {
    ENABLED.load(Ordering::SeqCst)
}

/// Initialize OTLP HTTP exporters when `KSEFOLIO_OTEL_ENDPOINT` is set.
///
/// Service name defaults to `ksefolio-server`. Prefer
/// [`init_from_env_named`] for the worker (`ksefolio-worker`).
///
/// When unset/empty: returns a disabled guard and installs nothing (zero export).
pub fn init_from_env() -> Result<TelemetryGuard, TelemetryError> {
    init_from_env_named("ksefolio-server")
}

/// Same as [`init_from_env`] with an explicit OTEL service name.
pub fn init_from_env_named(service_name: &str) -> Result<TelemetryGuard, TelemetryError> {
    let raw = std::env::var(ENV_OTEL_ENDPOINT).ok();
    if !endpoint_configured(raw.as_deref()) {
        ENABLED.store(false, Ordering::SeqCst);
        tracing::info!("OpenTelemetry disabled (KSEFOLIO_OTEL_ENDPOINT unset)");
        return Ok(TelemetryGuard::disabled());
    }
    let endpoint = raw.unwrap();
    init_otlp(endpoint.trim(), service_name)
}

fn init_otlp(endpoint: &str, service_name: &str) -> Result<TelemetryGuard, TelemetryError> {
    let resource = Resource::builder()
        .with_service_name(service_name.to_owned())
        .build();

    let span_exporter = SpanExporter::builder()
        .with_http()
        .with_protocol(Protocol::HttpBinary)
        .with_endpoint(endpoint)
        .build()
        .map_err(|e| TelemetryError::Exporter(e.to_string()))?;

    let tracer_provider = SdkTracerProvider::builder()
        .with_resource(resource.clone())
        .with_batch_exporter(span_exporter)
        .build();
    global::set_tracer_provider(tracer_provider.clone());

    let metric_exporter = MetricExporter::builder()
        .with_http()
        .with_protocol(Protocol::HttpBinary)
        .with_endpoint(endpoint)
        .build()
        .map_err(|e| TelemetryError::Exporter(e.to_string()))?;

    let meter_provider = SdkMeterProvider::builder()
        .with_resource(resource)
        .with_periodic_exporter(metric_exporter)
        .build();
    global::set_meter_provider(meter_provider.clone());

    ENABLED.store(true, Ordering::SeqCst);
    tracing::info!(%endpoint, "OpenTelemetry OTLP export enabled");
    Ok(TelemetryGuard {
        tracer_provider: Some(tracer_provider),
        meter_provider: Some(meter_provider),
    })
}

/// Drop attribute entries whose keys look like invoice/bank/identity content.
pub fn redact_attributes(attrs: &mut HashMap<String, String>) {
    attrs.retain(|key, _| !is_sensitive_attribute_key(key));
}

/// Returns true when `key` must not be exported.
pub fn is_sensitive_attribute_key(key: &str) -> bool {
    let normalized = key
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_')
        .flat_map(|c| c.to_lowercase())
        .collect::<String>();
    SENSITIVE_KEYS
        .iter()
        .any(|sensitive| normalized == *sensitive || normalized.contains(sensitive))
}

/// Convert a map through [`redact_attributes`] into OTEL [`KeyValue`]s.
pub fn safe_attributes(attrs: HashMap<String, String>) -> Vec<KeyValue> {
    let mut attrs = attrs;
    redact_attributes(&mut attrs);
    attrs
        .into_iter()
        .map(|(k, v)| KeyValue::new(k, Value::from(v)))
        .collect()
}

/// Worker job phase span names (claim / handle / complete).
pub const JOB_PHASE_CLAIM: &str = "claim";
pub const JOB_PHASE_HANDLE: &str = "handle";
pub const JOB_PHASE_COMPLETE: &str = "complete";

/// In-flight worker job span. No-op when OTEL is disabled (zero export).
///
/// Allowed attributes only: `job.phase`, `job.kind`, `job.attempt`, `job.status`.
/// Never attach payloads, org IDs, amounts, or other financial content.
pub struct JobPhaseSpan {
    inner: Option<BoxedSpan>,
}

impl JobPhaseSpan {
    /// Start `job.{phase}` when enabled. `kind` / `attempt` optional (claim may omit).
    pub fn start(phase: &str, kind: Option<&str>, attempt: Option<i32>) -> Self {
        if !is_enabled() {
            return Self { inner: None };
        }

        let tracer = global::tracer("ksefolio");
        let mut span = tracer.start(format!("job.{phase}"));
        let mut attrs = HashMap::from([("job.phase".into(), phase.to_owned())]);
        if let Some(kind) = kind {
            attrs.insert("job.kind".into(), kind.to_owned());
        }
        if let Some(attempt) = attempt {
            attrs.insert("job.attempt".into(), attempt.to_string());
        }
        for kv in safe_attributes(attrs) {
            span.set_attribute(kv);
        }
        Self { inner: Some(span) }
    }

    /// Attach kind/attempt after a successful claim (still redacted).
    pub fn set_job(&mut self, kind: &str, attempt: i32) {
        let Some(span) = self.inner.as_mut() else {
            return;
        };
        for kv in safe_attributes(HashMap::from([
            ("job.kind".into(), kind.to_owned()),
            ("job.attempt".into(), attempt.to_string()),
        ])) {
            span.set_attribute(kv);
        }
    }

    /// Finish with aggregate-safe `job.status` (`claimed`, `empty`, `ok`, `failed`, …).
    pub fn end(mut self, status: &str) {
        if let Some(mut span) = self.inner.take() {
            for kv in safe_attributes(HashMap::from([("job.status".into(), status.to_owned())])) {
                span.set_attribute(kv);
            }
            if matches!(status, "error" | "failed" | "dead_lettered") {
                span.set_status(Status::error(status.to_owned()));
            } else {
                span.set_status(Status::Ok);
            }
            span.end();
        }
    }
}

impl Drop for JobPhaseSpan {
    fn drop(&mut self) {
        if let Some(mut span) = self.inner.take() {
            span.set_status(Status::error("dropped"));
            span.end();
        }
    }
}

struct HttpInstruments {
    duration: Histogram<f64>,
}

fn http_instruments() -> &'static HttpInstruments {
    static INSTRUMENTS: OnceLock<HttpInstruments> = OnceLock::new();
    INSTRUMENTS.get_or_init(|| {
        let meter = global::meter("ksefolio");
        HttpInstruments {
            duration: meter
                .f64_histogram(METRIC_HTTP_SERVER_DURATION)
                .with_description("HTTP request latency (aggregate-safe labels only)")
                .with_unit("s")
                .build(),
        }
    })
}

struct DomainInstruments {
    ksef_sync_runs: Counter<u64>,
    ksef_sync_duration: Histogram<f64>,
    job_terminal: Counter<u64>,
    reconciliation_decisions: Counter<u64>,
    object_store_orphans: Gauge<u64>,
    object_store_missing: Gauge<u64>,
    certificate_expiry_warnings: Gauge<u64>,
}

fn domain_instruments() -> &'static DomainInstruments {
    static INSTRUMENTS: OnceLock<DomainInstruments> = OnceLock::new();
    INSTRUMENTS.get_or_init(|| {
        let meter = global::meter("ksefolio");
        DomainInstruments {
            ksef_sync_runs: meter
                .u64_counter(METRIC_KSEF_SYNC_RUNS)
                .with_description("KSeF sync runs by terminal status (no invoice content)")
                .build(),
            ksef_sync_duration: meter
                .f64_histogram(METRIC_KSEF_SYNC_DURATION)
                .with_description("KSeF sync run duration by terminal status")
                .with_unit("s")
                .build(),
            job_terminal: meter
                .u64_counter(METRIC_JOB_TERMINAL)
                .with_description("Job queue terminals by kind and status")
                .build(),
            reconciliation_decisions: meter
                .u64_counter(METRIC_RECONCILIATION_DECISIONS)
                .with_description("Reconciliation confirm/reject decisions")
                .build(),
            object_store_orphans: meter
                .u64_gauge(METRIC_OBJECT_STORE_ORPHANS)
                .with_description(
                    "Unreferenced object-store keys (report-only; never auto-deleted)",
                )
                .build(),
            object_store_missing: meter
                .u64_gauge(METRIC_OBJECT_STORE_MISSING)
                .with_description("raw_documents keys missing from object store")
                .build(),
            certificate_expiry_warnings: meter
                .u64_gauge(METRIC_CERTIFICATE_EXPIRY_WARNINGS)
                .with_description(
                    "Active KSeF credentials within the certificate warning horizon (all orgs)",
                )
                .build(),
        }
    })
}

/// Record a finished KSeF sync run. No-op when OTEL is off.
///
/// `status` must be aggregate-safe: `skipped` / `completed` / `failed` only.
pub fn record_ksef_sync_run(status: &str, duration_secs: f64) {
    if !is_enabled() {
        return;
    }
    let attrs = [KeyValue::new("ksef.sync.status", status.to_owned())];
    let instruments = domain_instruments();
    instruments.ksef_sync_runs.add(1, &attrs);
    instruments.ksef_sync_duration.record(duration_secs, &attrs);
}

/// Record a job reaching a terminal worker outcome. No-op when OTEL is off.
///
/// Labels: `job.kind`, `job.status` only (never payloads or org IDs).
pub fn record_job_terminal(kind: &str, status: &str) {
    if !is_enabled() {
        return;
    }
    let attrs = [
        KeyValue::new("job.kind", kind.to_owned()),
        KeyValue::new("job.status", status.to_owned()),
    ];
    domain_instruments().job_terminal.add(1, &attrs);
}

/// Record a reconciliation confirm or reject. No-op when OTEL is off.
///
/// `action` must be `confirm` or `reject`. Call only for non-replay mutations.
pub fn record_reconciliation_decision(action: &str) {
    if !is_enabled() {
        return;
    }
    let attrs = [KeyValue::new("reconciliation.action", action.to_owned())];
    domain_instruments().reconciliation_decisions.add(1, &attrs);
}

/// Record latest object-store reconcile counts. No-op when OTEL is off.
///
/// Absolute gauges only — never org IDs or object keys.
pub fn record_object_store_reconcile(orphans: u64, missing: u64) {
    if !is_enabled() {
        return;
    }
    let instruments = domain_instruments();
    instruments.object_store_orphans.record(orphans, &[]);
    instruments.object_store_missing.record(missing, &[]);
}

/// Record active credentials within the certificate warning horizon. No-op when OTEL is off.
///
/// Aggregate count only — never org IDs, subjects, or fingerprints.
pub fn record_certificate_expiry_warnings(warnings: u64) {
    if !is_enabled() {
        return;
    }
    domain_instruments()
        .certificate_expiry_warnings
        .record(warnings, &[]);
}

/// Axum middleware: records route, method, status, and latency when OTEL is on.
pub async fn http_trace_middleware(req: Request, next: Next) -> Response {
    if !is_enabled() {
        return next.run(req).await;
    }

    let method = req.method().as_str().to_owned();
    let route = req
        .extensions()
        .get::<MatchedPath>()
        .map(|m| m.as_str().to_owned())
        .unwrap_or_else(|| "unmatched".into());

    let tracer = global::tracer("ksefolio");
    let mut span = tracer.start("http.server.request");
    span.set_attribute(KeyValue::new("http.route", route.clone()));
    span.set_attribute(KeyValue::new("http.request.method", method.clone()));

    let started = Instant::now();
    let response = next.run(req).await;
    let status = response.status().as_u16();
    let elapsed = started.elapsed().as_secs_f64();

    span.set_attribute(KeyValue::new(
        "http.response.status_code",
        i64::from(status),
    ));
    if status >= 500 {
        span.set_status(Status::error("server_error"));
    } else {
        span.set_status(Status::Ok);
    }
    span.end();

    let attrs = [
        KeyValue::new("http.route", route),
        KeyValue::new("http.request.method", method),
        KeyValue::new("http.response.status_code", i64::from(status)),
    ];
    http_instruments().duration.record(elapsed, &attrs);

    response
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unset_endpoint_means_no_telemetry() {
        assert!(!endpoint_configured(None));
        assert!(!endpoint_configured(Some("")));
        assert!(!endpoint_configured(Some("   ")));
        assert!(endpoint_configured(Some("http://127.0.0.1:4318")));
    }

    #[test]
    fn redaction_helper_strips_sensitive_keys() {
        let mut attrs = HashMap::from([
            ("http.route".into(), "/v1/invoices/{invoice_id}".into()),
            ("http.response.status_code".into(), "200".into()),
            ("http.request.method".into(), "GET".into()),
            ("nip".into(), "5250000000".into()),
            ("iban".into(), "PL61109010140000071219812874".into()),
            ("invoiceId".into(), "inv-1".into()),
            ("organization_id".into(), "org-1".into()),
            ("bankAccount".into(), "secret".into()),
            ("Authorization".into(), "Bearer x".into()),
            ("counterparty".into(), "ACME".into()),
        ]);
        redact_attributes(&mut attrs);
        assert_eq!(
            attrs.len(),
            3,
            "expected only aggregate-safe keys, got {attrs:?}"
        );
        assert_eq!(
            attrs.get("http.route").map(String::as_str),
            Some("/v1/invoices/{invoice_id}")
        );
        assert_eq!(
            attrs.get("http.response.status_code").map(String::as_str),
            Some("200")
        );
        assert_eq!(
            attrs.get("http.request.method").map(String::as_str),
            Some("GET")
        );
        for banned in [
            "nip",
            "iban",
            "invoiceId",
            "organization_id",
            "bankAccount",
            "Authorization",
            "counterparty",
        ] {
            assert!(
                !attrs.contains_key(banned),
                "sensitive key {banned} must be stripped"
            );
        }
    }

    #[test]
    fn init_from_env_stays_disabled_without_endpoint() {
        // Isolate from a parent process that might export the var.
        let previous = std::env::var(ENV_OTEL_ENDPOINT).ok();
        std::env::remove_var(ENV_OTEL_ENDPOINT);
        let guard = init_from_env().expect("disabled init");
        assert!(!guard.enabled());
        assert!(!is_enabled());
        drop(guard);
        match previous {
            Some(value) => std::env::set_var(ENV_OTEL_ENDPOINT, value),
            None => std::env::remove_var(ENV_OTEL_ENDPOINT),
        }
    }

    #[test]
    fn job_phase_span_is_noop_when_disabled() {
        let previous = std::env::var(ENV_OTEL_ENDPOINT).ok();
        std::env::remove_var(ENV_OTEL_ENDPOINT);
        let _guard = init_from_env().expect("disabled");
        assert!(!is_enabled());
        // Must not panic / must not export when endpoint unset.
        let mut claim = JobPhaseSpan::start(JOB_PHASE_CLAIM, None, None);
        claim.set_job("ksef.sync", 1);
        claim.end("claimed");
        JobPhaseSpan::start(JOB_PHASE_HANDLE, Some("ksef.sync"), Some(1)).end("ok");
        JobPhaseSpan::start(JOB_PHASE_COMPLETE, Some("ksef.sync"), Some(1)).end("completed");
        match previous {
            Some(value) => std::env::set_var(ENV_OTEL_ENDPOINT, value),
            None => std::env::remove_var(ENV_OTEL_ENDPOINT),
        }
    }

    #[test]
    fn job_safe_attrs_keep_kind_status_attempt_only() {
        let kvs = safe_attributes(HashMap::from([
            ("job.kind".into(), "bank.import.parse".into()),
            ("job.status".into(), "completed".into()),
            ("job.attempt".into(), "2".into()),
            ("job.phase".into(), "complete".into()),
            ("organization_id".into(), "org-1".into()),
            ("amount".into(), "199.99".into()),
            ("payload".into(), "{\"nip\":\"5250000000\"}".into()),
            ("iban".into(), "PL61109010140000071219812874".into()),
        ]));
        let keys: Vec<&str> = kvs.iter().map(|kv| kv.key.as_str()).collect();
        assert!(keys.contains(&"job.kind"));
        assert!(keys.contains(&"job.status"));
        assert!(keys.contains(&"job.attempt"));
        assert!(keys.contains(&"job.phase"));
        assert_eq!(
            keys.len(),
            4,
            "financial/org keys must be stripped: {keys:?}"
        );
    }

    #[test]
    fn metric_name_allowlist_is_stable_and_aggregate_safe() {
        assert_eq!(
            METRIC_NAMES,
            &[
                METRIC_HTTP_SERVER_DURATION,
                METRIC_KSEF_SYNC_RUNS,
                METRIC_KSEF_SYNC_DURATION,
                METRIC_JOB_TERMINAL,
                METRIC_RECONCILIATION_DECISIONS,
                METRIC_OBJECT_STORE_ORPHANS,
                METRIC_OBJECT_STORE_MISSING,
                METRIC_CERTIFICATE_EXPIRY_WARNINGS,
            ]
        );
        for name in METRIC_NAMES {
            assert!(!name.is_empty(), "empty metric name");
            assert!(
                !name.contains("invoice")
                    && !name.contains("nip")
                    && !name.contains("iban")
                    && !name.contains("amount"),
                "metric name must stay aggregate-safe: {name}"
            );
            // Stable dotted identifiers only (OTLP / Prometheus friendly).
            assert!(
                name.chars()
                    .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '.' || c == '_'),
                "unexpected chars in metric name: {name}"
            );
        }
        let mut sorted = METRIC_NAMES.to_vec();
        sorted.sort_unstable();
        sorted.dedup();
        assert_eq!(sorted.len(), METRIC_NAMES.len(), "duplicate metric names");
    }

    #[test]
    fn domain_metric_helpers_are_noop_when_disabled() {
        let previous = std::env::var(ENV_OTEL_ENDPOINT).ok();
        std::env::remove_var(ENV_OTEL_ENDPOINT);
        let _guard = init_from_env().expect("disabled");
        assert!(!is_enabled());
        // Must not panic when endpoint unset.
        record_ksef_sync_run("skipped", 0.01);
        record_ksef_sync_run("completed", 1.5);
        record_ksef_sync_run("failed", 0.2);
        record_job_terminal("ksef.sync", "completed");
        record_job_terminal("reconcile_org", "failed");
        record_reconciliation_decision("confirm");
        record_reconciliation_decision("reject");
        record_object_store_reconcile(0, 0);
        record_certificate_expiry_warnings(0);
        record_certificate_expiry_warnings(3);
        match previous {
            Some(value) => std::env::set_var(ENV_OTEL_ENDPOINT, value),
            None => std::env::remove_var(ENV_OTEL_ENDPOINT),
        }
    }
}
