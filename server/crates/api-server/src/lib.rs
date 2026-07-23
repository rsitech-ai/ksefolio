//! Public HTTP API for native clients.

pub mod context;
pub mod doctor;
pub mod identity_config;
pub mod oidc;
pub mod problem;
pub mod routes;
mod settlements;

use axum::extract::{DefaultBodyLimit, MatchedPath, Request, State};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::Router;
use ksefolio_persistence::Db;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{watch, Semaphore};
use tower_http::trace::TraceLayer;

use crate::identity_config::IdentityConfig;
use crate::oidc::OidcClient;
use crate::problem::Problem;

pub const DEFAULT_REQUEST_BODY_LIMIT_BYTES: usize = 1024 * 1024;
pub const BANK_IMPORT_BODY_LIMIT_BYTES: usize = 16 * 1024 * 1024;

#[derive(Debug, Clone, Copy)]
pub struct BoundaryLimits {
    pub request_timeout: Duration,
    pub transfer_timeout: Duration,
    pub max_body_bytes: usize,
    pub max_in_flight: usize,
}

impl Default for BoundaryLimits {
    fn default() -> Self {
        Self {
            request_timeout: Duration::from_secs(30),
            transfer_timeout: Duration::from_secs(120),
            max_body_bytes: DEFAULT_REQUEST_BODY_LIMIT_BYTES,
            max_in_flight: 64,
        }
    }
}

#[derive(Clone)]
struct BoundaryState {
    request_timeout: Duration,
    transfer_timeout: Duration,
    permits: Arc<Semaphore>,
}

struct ShutdownState {
    requested: watch::Sender<bool>,
}

impl Default for ShutdownState {
    fn default() -> Self {
        let (requested, _) = watch::channel(false);
        Self { requested }
    }
}

#[derive(Clone, Default)]
pub struct ShutdownToken {
    state: Arc<ShutdownState>,
}

#[derive(Clone)]
pub struct ShutdownTrigger {
    state: Arc<ShutdownState>,
}

pub fn shutdown_channel() -> (ShutdownTrigger, ShutdownToken) {
    let state = Arc::new(ShutdownState::default());
    (
        ShutdownTrigger {
            state: Arc::clone(&state),
        },
        ShutdownToken { state },
    )
}

impl ShutdownTrigger {
    pub fn shutdown(&self) {
        self.state.requested.send_replace(true);
    }
}

impl ShutdownToken {
    pub async fn cancelled(&self) {
        let mut requested = self.state.requested.subscribe();
        loop {
            if *requested.borrow() {
                return;
            }
            if requested.changed().await.is_err() {
                return;
            }
        }
    }
}

#[derive(Clone)]
pub struct AppState {
    pub db: Db,
    /// SHA-256 of the committed OpenAPI contract, reported to clients for the
    /// compatibility matrix.
    pub openapi_hash: String,
    pub identity: Arc<IdentityConfig>,
    pub oidc: OidcClient,
    pub shutdown: ShutdownToken,
}

impl AppState {
    pub fn new(db: Db, openapi_hash: impl Into<String>, identity: IdentityConfig) -> Self {
        Self {
            db,
            openapi_hash: openapi_hash.into(),
            identity: Arc::new(identity),
            oidc: OidcClient::new(),
            shutdown: ShutdownToken::default(),
        }
    }

    pub fn with_shutdown(mut self, shutdown: ShutdownToken) -> Self {
        self.shutdown = shutdown;
        self
    }

    /// Enrollment-only test helper (no OIDC / dev identity).
    pub fn for_tests(db: Db) -> Self {
        Self::new(db, "test", IdentityConfig::disabled())
    }

    /// Dev-identity test helper.
    pub fn for_dev_identity_tests(db: Db) -> Self {
        Self::new(db, "test", IdentityConfig::for_dev_tests())
    }
}

pub fn router(state: AppState) -> Router {
    let routes = Router::new()
        .route("/v1/auth/token", post(routes::token))
        .route("/v1/auth/authorize", get(routes::auth_authorize))
        .route("/v1/auth/callback", get(routes::auth_callback))
        .route("/v1/auth/dev/complete", get(routes::auth_dev_complete))
        .route("/v1/sessions", get(routes::list_sessions))
        .route("/v1/sessions/{session_id}", delete(routes::revoke_session))
        .route("/v1/client/bootstrap", get(routes::bootstrap))
        .route("/v1/client/changes", get(routes::changes))
        .route("/v1/client/events", get(routes::events))
        .route(
            "/v1/client-policy",
            get(routes::client_policy)
                .patch(routes::update_client_policy)
                .put(routes::update_client_policy),
        )
        .route("/v1/devices", post(routes::register_device))
        .route(
            "/v1/devices/{device_id}",
            axum::routing::patch(routes::update_device).delete(routes::revoke_device),
        )
        .route("/v1/invoices", get(routes::list_invoices))
        .route("/v1/invoices/{invoice_id}", get(routes::invoice_detail))
        .route(
            "/v1/invoices/{invoice_id}/source",
            get(routes::invoice_source),
        )
        .route(
            "/v1/bank-imports",
            post(routes::create_bank_import)
                .layer(DefaultBodyLimit::max(BANK_IMPORT_BODY_LIMIT_BYTES)),
        )
        .route(
            "/v1/bank-imports/{import_id}/reverse",
            post(routes::reverse_bank_import),
        )
        .route("/v1/bank-transactions", get(routes::list_bank_transactions))
        .route(
            "/v1/bank-transactions/{bank_transaction_id}",
            get(routes::bank_transaction_detail),
        )
        .route(
            "/v1/bank-transactions/{bank_transaction_id}/classify",
            post(routes::classify_bank_transaction),
        )
        .route(
            "/v1/settlements/manual",
            post(settlements::create_manual_settlement),
        )
        .route(
            "/v1/settlements/allocations",
            post(settlements::create_split_allocations),
        )
        .route(
            "/v1/settlements/allocations/combine",
            post(settlements::create_combine_allocations),
        )
        .route(
            "/v1/settlements/{settlement_id}/reverse",
            post(settlements::reverse_settlement),
        )
        .route(
            "/v1/reconciliation/inbox",
            get(routes::reconciliation_inbox),
        )
        .route(
            "/v1/reconciliation/suggestions/{suggestion_id}/confirm",
            post(routes::confirm_suggestion),
        )
        .route(
            "/v1/reconciliation/suggestions/{suggestion_id}/reject",
            post(routes::reject_suggestion),
        )
        // Overview: authoritative org projections (see persistence::dashboard).
        .route("/v1/dashboard", get(routes::dashboard))
        .route("/v1/reports/aging", get(routes::aging_report))
        .route("/v1/reports/cash-flow", get(routes::cash_flow_report))
        .route(
            "/v1/organizations/{organization_id}/members",
            get(routes::list_organization_members),
        )
        .route(
            "/v1/organizations/{organization_id}/members/{user_id}",
            axum::routing::put(routes::update_organization_member_role),
        )
        .route(
            "/v1/sync-runs",
            get(routes::list_sync_runs).post(routes::enqueue_sync_run),
        )
        .route("/v1/sync-runs/{sync_run_id}", get(routes::get_sync_run))
        .route(
            "/v1/ksef-connections",
            get(routes::list_ksef_connections).post(routes::create_ksef_connection),
        )
        .route(
            "/v1/ksef-connections/{credential_id}/rotate",
            post(routes::rotate_ksef_connection),
        )
        .route(
            "/v1/ksef-connections/{credential_id}/revoke",
            post(routes::revoke_ksef_connection),
        )
        .route("/v1/jobs/dead-letters", get(routes::list_dead_letters))
        .route("/v1/jobs/{job_id}/requeue", post(routes::requeue_job))
        .route("/v1/audit-events", get(routes::list_audit_events))
        .route(
            "/v1/ops/object-store/reconcile",
            post(routes::reconcile_object_store),
        )
        .route(
            "/v1/notification-events/{event_id}",
            get(routes::get_notification_event),
        )
        .route(
            "/v1/organizations/{organization_id}/exports",
            post(routes::create_org_export),
        )
        .route(
            "/v1/organizations/{organization_id}/exports/{export_id}",
            get(routes::get_org_export),
        )
        .route("/v1/me/export", get(routes::get_me_export))
        .route(
            "/v1/exports/download/{download_token}",
            get(routes::download_export),
        )
        .route(
            "/v1/me/deletion-request",
            post(routes::create_deletion_request),
        )
        .route("/health/live", get(routes::health_live))
        .route("/health/ready", get(routes::health_ready))
        // Inner layer sees MatchedPath; only emits when KSEFOLIO_OTEL_ENDPOINT is set.
        .layer(axum::middleware::from_fn(
            ksefolio_telemetry::http_trace_middleware,
        ))
        .with_state(state);

    with_boundary_limits(routes, BoundaryLimits::default()).layer(TraceLayer::new_for_http())
}

/// Apply uniform request limits to an already-constructed router.
///
/// The transfer endpoints are identified from Axum's matched route rather than
/// raw paths, so dynamic download tokens cannot bypass or fragment policy.
pub fn with_boundary_limits(router: Router, limits: BoundaryLimits) -> Router {
    let boundary_state = BoundaryState {
        request_timeout: limits.request_timeout,
        transfer_timeout: limits.transfer_timeout,
        permits: Arc::new(Semaphore::new(limits.max_in_flight.max(1))),
    };
    router
        .layer(DefaultBodyLimit::max(limits.max_body_bytes.max(1)))
        .layer(axum::middleware::from_fn_with_state(
            boundary_state,
            enforce_boundaries,
        ))
}

async fn enforce_boundaries(
    State(state): State<BoundaryState>,
    request: Request,
    next: Next,
) -> Response {
    let matched_path = request
        .extensions()
        .get::<MatchedPath>()
        .map(MatchedPath::as_str);
    let timeout = match matched_path {
        Some("/v1/bank-imports" | "/v1/exports/download/{download_token}") => {
            state.transfer_timeout
        }
        _ => state.request_timeout,
    };

    let Ok(_permit) = Arc::clone(&state.permits).try_acquire_owned() else {
        return Problem::new(
            axum::http::StatusCode::SERVICE_UNAVAILABLE,
            "serverBusy",
            "Server concurrency limit reached; retry later",
        )
        .into_response();
    };

    match tokio::time::timeout(timeout, next.run(request)).await {
        Ok(response) => response,
        Err(_) => Problem::new(
            axum::http::StatusCode::GATEWAY_TIMEOUT,
            "requestTimeout",
            "Request exceeded the server processing deadline",
        )
        .into_response(),
    }
}
