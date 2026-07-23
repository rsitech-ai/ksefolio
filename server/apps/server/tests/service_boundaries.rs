use axum::body::{to_bytes, Body};
use axum::extract::{DefaultBodyLimit, Json, State};
use axum::http::{Request, StatusCode};
use axum::routing::{get, post};
use axum::Router;
use ksefolio_api_server::{with_boundary_limits, BoundaryLimits};
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{Barrier, Notify};
use tower::ServiceExt;

async fn slow_response() -> &'static str {
    tokio::time::sleep(Duration::from_millis(50)).await;
    "ok"
}

async fn json_response(Json(value): Json<Value>) -> Json<Value> {
    Json(value)
}

async fn response_json(response: axum::response::Response) -> Value {
    let bytes = to_bytes(response.into_body(), 64 * 1024)
        .await
        .expect("read response body");
    serde_json::from_slice(&bytes).expect("problem response is JSON")
}

#[tokio::test]
async fn request_timeout_returns_structured_gateway_timeout() {
    let app = with_boundary_limits(
        Router::new().route("/slow", get(slow_response)),
        BoundaryLimits {
            request_timeout: Duration::from_millis(10),
            transfer_timeout: Duration::from_millis(200),
            max_body_bytes: 1024,
            max_in_flight: 4,
        },
    );

    let response = app
        .oneshot(Request::get("/slow").body(Body::empty()).unwrap())
        .await
        .expect("timeout response");
    assert_eq!(response.status(), StatusCode::GATEWAY_TIMEOUT);
    let problem = response_json(response).await;
    assert_eq!(problem["code"], "requestTimeout");
}

#[tokio::test]
async fn route_timeout_override_preserves_long_transfer_route() {
    let app = with_boundary_limits(
        Router::new().route("/v1/exports/download/{download_token}", get(slow_response)),
        BoundaryLimits {
            request_timeout: Duration::from_millis(10),
            transfer_timeout: Duration::from_millis(200),
            max_body_bytes: 1024,
            max_in_flight: 4,
        },
    );

    let response = app
        .oneshot(
            Request::get("/v1/exports/download/test-token")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .expect("transfer response");
    assert_eq!(response.status(), StatusCode::OK);
}

#[tokio::test]
async fn default_body_ceiling_rejects_oversize_json_but_route_override_allows_it() {
    let app = with_boundary_limits(
        Router::new().route("/small", post(json_response)).route(
            "/large",
            post(json_response).layer(DefaultBodyLimit::max(4 * 1024)),
        ),
        BoundaryLimits {
            request_timeout: Duration::from_secs(1),
            transfer_timeout: Duration::from_secs(1),
            max_body_bytes: 128,
            max_in_flight: 4,
        },
    );
    let payload = json!({ "value": "x".repeat(1024) }).to_string();

    let rejected = app
        .clone()
        .oneshot(
            Request::post("/small")
                .header("content-type", "application/json")
                .body(Body::from(payload.clone()))
                .unwrap(),
        )
        .await
        .expect("oversize response");
    assert_eq!(rejected.status(), StatusCode::PAYLOAD_TOO_LARGE);

    let accepted = app
        .oneshot(
            Request::post("/large")
                .header("content-type", "application/json")
                .body(Body::from(payload))
                .unwrap(),
        )
        .await
        .expect("large-route response");
    assert_eq!(accepted.status(), StatusCode::OK);
}

struct Gate {
    entered: Barrier,
    release: Notify,
}

async fn gated(State(gate): State<Arc<Gate>>) -> &'static str {
    gate.entered.wait().await;
    gate.release.notified().await;
    "ok"
}

#[tokio::test]
async fn concurrency_ceiling_sheds_excess_request_without_queueing() {
    let gate = Arc::new(Gate {
        entered: Barrier::new(2),
        release: Notify::new(),
    });
    let app = with_boundary_limits(
        Router::new()
            .route("/gated", get(gated))
            .with_state(Arc::clone(&gate)),
        BoundaryLimits {
            request_timeout: Duration::from_secs(1),
            transfer_timeout: Duration::from_secs(1),
            max_body_bytes: 1024,
            max_in_flight: 1,
        },
    );

    let first_app = app.clone();
    let first = tokio::spawn(async move {
        first_app
            .oneshot(Request::get("/gated").body(Body::empty()).unwrap())
            .await
            .expect("first response")
    });
    gate.entered.wait().await;

    let shed = app
        .oneshot(Request::get("/gated").body(Body::empty()).unwrap())
        .await
        .expect("shed response");
    assert_eq!(shed.status(), StatusCode::SERVICE_UNAVAILABLE);
    let problem = response_json(shed).await;
    assert_eq!(problem["code"], "serverBusy");

    gate.release.notify_one();
    assert_eq!(first.await.unwrap().status(), StatusCode::OK);
}
