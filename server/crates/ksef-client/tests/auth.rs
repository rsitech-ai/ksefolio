use async_trait::async_trait;
use ksefolio_ksef_client::{
    AuthLifecycleState, AuthStateMachine, HttpRequest, HttpResponse, HttpTransport, KsefError,
};
use std::sync::{Arc, Mutex};

struct MockTransport {
    responses: Arc<Mutex<Vec<HttpResponse>>>,
    requests: Arc<Mutex<Vec<HttpRequest>>>,
}
impl MockTransport {
    fn sequence(responses: Vec<HttpResponse>) -> Self {
        Self {
            responses: Arc::new(Mutex::new(responses)),
            requests: Arc::new(Mutex::new(Vec::new())),
        }
    }
}
#[async_trait]
impl HttpTransport for MockTransport {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.requests.lock().unwrap().push(request);
        let mut g = self.responses.lock().unwrap();
        if g.is_empty() {
            return Err(KsefError::Internal("no canned response".into()));
        }
        Ok(g.remove(0))
    }
}
fn json(status: u16, body: &str) -> HttpResponse {
    HttpResponse {
        status,
        headers: vec![],
        body: body.as_bytes().to_vec(),
    }
}
fn json_h(status: u16, body: &str, headers: Vec<(String, String)>) -> HttpResponse {
    HttpResponse {
        status,
        headers,
        body: body.as_bytes().to_vec(),
    }
}

#[tokio::test]
async fn auth_flow_challenge_sign_submit_poll_token() {
    let started = tokio::time::Instant::now();
    let transport = MockTransport::sequence(vec![
        json(
            200,
            r#"{"challenge":"20260721-CR-0000000000-0000000000-00","timestamp":"2026-07-21T12:00:00Z"}"#,
        ),
        json(
            202,
            r#"{"referenceNumber":"ref-1","authenticationToken":{"token":"op-token","validUntil":"2026-07-21T13:00:00Z"}}"#,
        ),
        json(
            200,
            r#"{"status":{"code":100,"description":"in progress"}}"#,
        ),
        json(200, r#"{"status":{"code":200,"description":"ok"}}"#),
        json(
            200,
            r#"{"accessToken":{"token":"access"},"refreshToken":{"token":"refresh"}}"#,
        ),
    ]);
    let requests = Arc::clone(&transport.requests);
    let mut machine = AuthStateMachine::new(transport, "https://api-test.ksef.mf.gov.pl/v2");
    let result = machine
        .authenticate_with_signer(|c| async move {
            assert_eq!(c.challenge, "20260721-CR-0000000000-0000000000-00");
            Ok(b"<AuthTokenRequest>signed</AuthTokenRequest>".to_vec())
        })
        .await
        .unwrap();
    assert_eq!(result.reference_number, "ref-1");
    assert_eq!(result.access_token, "access");
    assert_eq!(result.state, AuthLifecycleState::Active);
    assert!(
        tokio::time::Instant::now().duration_since(started) >= std::time::Duration::from_secs(1),
        "status 100 must delay the next poll"
    );
    let paths: Vec<_> = requests
        .lock()
        .unwrap()
        .iter()
        .map(|r| r.url.clone())
        .collect();
    assert!(paths[0].ends_with("/auth/challenge"));
    assert!(paths[1].ends_with("/auth/xades-signature"));
    assert!(paths[4].ends_with("/auth/token/redeem"));
    assert_eq!(
        paths
            .iter()
            .filter(|p| p.ends_with("/auth/token/redeem"))
            .count(),
        1
    );
}

#[tokio::test]
async fn auth_flow_retries_once_on_429_retry_after() {
    let started = tokio::time::Instant::now();
    let transport = MockTransport::sequence(vec![
        json(
            200,
            r#"{"challenge":"20260721-CR-0000000000-0000000000-00"}"#,
        ),
        json_h(429, "", vec![("Retry-After".into(), "1".into())]),
        json(
            202,
            r#"{"referenceNumber":"ref-429","authenticationToken":{"token":"op"}}"#,
        ),
        json(200, r#"{"status":{"code":200}}"#),
        json(
            200,
            r#"{"accessToken":{"token":"a"},"refreshToken":{"token":"r"}}"#,
        ),
    ]);
    let mut machine = AuthStateMachine::new(transport, "https://example.test/v2");
    let result = machine
        .authenticate_with_signer(|_| async { Ok(b"<signed/>".to_vec()) })
        .await
        .unwrap();
    assert_eq!(result.reference_number, "ref-429");
    assert!(
        tokio::time::Instant::now().duration_since(started) >= std::time::Duration::from_secs(1),
        "Retry-After must elapse before retrying"
    );
}

#[tokio::test]
async fn auth_flow_allows_extended_certificate_status_verification() {
    let mut responses = vec![
        json(
            200,
            r#"{"challenge":"20260721-CR-0000000000-0000000000-00"}"#,
        ),
        json(
            202,
            r#"{"referenceNumber":"ref-ocsp","authenticationToken":{"token":"op"}}"#,
        ),
    ];
    responses.extend((0..9).map(|_| {
        json(
            200,
            r#"{"status":{"code":100,"description":"in progress"}}"#,
        )
    }));
    responses.push(json(200, r#"{"status":{"code":200}}"#));
    responses.push(json(
        200,
        r#"{"accessToken":{"token":"a"},"refreshToken":{"token":"r"}}"#,
    ));

    let transport = MockTransport::sequence(responses);
    let mut machine = AuthStateMachine::new(transport, "https://example.test/v2")
        .with_poll_interval(std::time::Duration::ZERO);

    let result = machine
        .authenticate_with_signer(|_| async { Ok(b"<signed/>".to_vec()) })
        .await
        .expect("OCSP/CRL verification can legitimately exceed eight polls");

    assert_eq!(result.reference_number, "ref-ocsp");
    assert_eq!(result.state, AuthLifecycleState::Active);
}

#[tokio::test]
async fn auth_flow_fails_terminal_on_status_400() {
    let transport = MockTransport::sequence(vec![
        json(
            200,
            r#"{"challenge":"20260721-CR-0000000000-0000000000-00"}"#,
        ),
        json(
            202,
            r#"{"referenceNumber":"ref-bad","authenticationToken":{"token":"op"}}"#,
        ),
        json(
            200,
            r#"{"status":{"code":400,"description":"certificate chain failed"}}"#,
        ),
    ]);
    let mut machine = AuthStateMachine::new(transport, "https://example.test/v2");
    assert!(machine
        .authenticate_with_signer(|_| async { Ok(b"<signed/>".to_vec()) })
        .await
        .is_err());
    assert_eq!(machine.state, AuthLifecycleState::FailedTerminal);
}
