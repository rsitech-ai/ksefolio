use async_trait::async_trait;
use ksefolio_ksef_client::{
    poll_export_until_ready, verify_part_hash, ExportDownloader, ExportPart,
    HashVerifyingDownloader, HttpRequest, HttpResponse, HttpTransport, InvoiceExportStatusResponse,
    InvoicePackage, InvoiceQuerySubjectType, KsefClient, KsefError, StartExportBody, StatusInfo,
    TransportKsefClient,
};
use sha2::{Digest, Sha256};
use std::sync::{Arc, Mutex};

const FIXTURE_BYTES: &[u8] = include_bytes!("../../../tests/fixtures/ksef/exports/part-0.bin");

struct MockTransport {
    responses: Arc<Mutex<Vec<HttpResponse>>>,
    requests: Arc<Mutex<Vec<HttpRequest>>>,
}

#[async_trait]
impl HttpTransport for MockTransport {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.requests.lock().unwrap().push(request);
        let mut responses = self.responses.lock().unwrap();
        if responses.is_empty() {
            return Err(KsefError::Internal("no canned response".into()));
        }
        Ok(responses.remove(0))
    }
}

fn export_part(bytes: &[u8]) -> ExportPart {
    let hash = {
        use base64::{engine::general_purpose::STANDARD as B64, Engine};
        B64.encode(Sha256::digest(bytes))
    };
    ExportPart {
        encrypted_part_hash: hash.clone(),
        encrypted_part_size: bytes.len() as u64,
        expiration_date: "2026-07-21T13:00:00Z".into(),
        method: "GET".into(),
        ordinal_number: 1,
        part_hash: hash,
        part_name: "part-0.zip.aes".into(),
        part_size: bytes.len() as u64,
        url: "https://download.example/part-0.bin".into(),
    }
}

fn ready_status(bytes: &[u8]) -> InvoiceExportStatusResponse {
    InvoiceExportStatusResponse {
        completed_date: Some("2026-07-21T12:01:00Z".into()),
        package: Some(InvoicePackage {
            invoice_count: 1,
            is_truncated: false,
            last_invoicing_date: None,
            last_issue_date: None,
            last_permanent_storage_date: None,
            parts: vec![export_part(bytes)],
            permanent_storage_hwm_date: Some("2026-07-21T10:15:00Z".into()),
            size: bytes.len() as u64,
        }),
        package_expiration_date: Some("2026-07-28T12:01:00Z".into()),
        status: StatusInfo {
            code: 200,
            description: "Eksport faktur zakończony sukcesem".into(),
            details: None,
        },
    }
}

#[tokio::test]
async fn request_serializes_required_subject_type_and_official_shape() {
    let body = StartExportBody::permanent_storage_hwm_for_subject(
        "2026-07-01T00:00:00Z",
        InvoiceQuerySubjectType::Subject2,
        "QIoAK/Yc3s27Z4t3SZY4Mhp8JNLH7Vl4N3lNlJAEig8=",
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        "AQIDBAUGBwgJCgsMDQ4PEA==",
    );
    let transport = MockTransport {
        responses: Arc::new(Mutex::new(vec![HttpResponse {
            status: 201,
            headers: vec![],
            body: br#"{"referenceNumber":"exp-1"}"#.to_vec(),
        }])),
        requests: Arc::new(Mutex::new(Vec::new())),
    };
    let requests = Arc::clone(&transport.requests);
    let client = TransportKsefClient::new(transport, "https://api-test.ksef.mf.gov.pl/v2");

    assert_eq!(
        client
            .start_invoice_export(&body)
            .await
            .unwrap()
            .reference_number,
        "exp-1"
    );
    let json: serde_json::Value =
        serde_json::from_slice(requests.lock().unwrap()[0].body.as_ref().unwrap()).unwrap();
    assert_eq!(json["filters"]["subjectType"], "Subject2");
    assert_eq!(json["filters"]["dateRange"]["dateType"], "PermanentStorage");
    assert_eq!(
        json["filters"]["dateRange"]["restrictToPermanentStorageHwmDate"],
        true
    );
    assert!(
        json.get("body").is_none(),
        "request must not contain a wrapper"
    );
}

#[tokio::test]
async fn poll_uses_numeric_status_and_honors_retry_after_and_pending_delay() {
    let started = tokio::time::Instant::now();
    let ready = ready_status(FIXTURE_BYTES);
    let poll = MockTransport {
        responses: Arc::new(Mutex::new(vec![
            HttpResponse {
                status: 429,
                headers: vec![("Retry-After".into(), "1".into())],
                body: vec![],
            },
            HttpResponse {
                status: 200,
                headers: vec![],
                body: br#"{"status":{"code":100,"description":"Eksport faktur w toku"}}"#.to_vec(),
            },
            HttpResponse {
                status: 200,
                headers: vec![],
                body: serde_json::to_vec(&ready).unwrap(),
            },
        ])),
        requests: Arc::new(Mutex::new(Vec::new())),
    };

    let status = poll_export_until_ready(&poll, "https://api-test.ksef.mf.gov.pl/v2", "exp-1", 4)
        .await
        .unwrap();

    assert_eq!(status.status.code, 200);
    assert_eq!(status.package.unwrap().parts.len(), 1);
    assert!(
        tokio::time::Instant::now().duration_since(started) >= std::time::Duration::from_secs(2)
    );
}

#[tokio::test]
async fn download_verifies_encrypted_bytes_without_bearer() {
    let part = export_part(FIXTURE_BYTES);
    let transport = MockTransport {
        responses: Arc::new(Mutex::new(vec![HttpResponse {
            status: 200,
            headers: vec![],
            body: FIXTURE_BYTES.to_vec(),
        }])),
        requests: Arc::new(Mutex::new(Vec::new())),
    };
    let requests = Arc::clone(&transport.requests);

    let downloaded = HashVerifyingDownloader::new(transport)
        .download_part(&part)
        .await
        .unwrap();

    assert_eq!(downloaded.bytes, FIXTURE_BYTES);
    assert!(!requests.lock().unwrap()[0].attach_bearer);
}

#[test]
fn fixture_hash_helper_rejects_unverified_bytes() {
    let part = export_part(FIXTURE_BYTES);
    assert!(verify_part_hash(&part, b"tampered").is_err());
}

#[test]
fn encrypted_part_hash_rejects_non_contract_hex_encoding() {
    let mut part = export_part(FIXTURE_BYTES);
    part.encrypted_part_hash = hex::encode(Sha256::digest(FIXTURE_BYTES));
    assert!(verify_part_hash(&part, FIXTURE_BYTES).is_err());
}

#[test]
fn encrypted_part_hash_rejects_declared_size_mismatch() {
    let mut part = export_part(FIXTURE_BYTES);
    part.encrypted_part_size += 1;
    assert!(verify_part_hash(&part, FIXTURE_BYTES).is_err());
}
