use async_trait::async_trait;
use chrono::{TimeZone, Utc};
use ksefolio_ksef_client::{
    is_public_key_rotation_rejection, retry_once_after_public_key_rotation, HttpRequest,
    HttpResponse, HttpTransport, KeyPurpose, KsefClient, KsefError, KsefPublicKey,
    KsefPublicKeyCatalog, StartExportBody, TransportKsefClient,
};
use std::sync::{
    atomic::{AtomicUsize, Ordering},
    Arc, Mutex,
};

const RSA_CERTIFICATE_DER_BASE64: &str = "MIIDhzCCAm+gAwIBAgIUdTk475+p23liLjTqre2T8+zw/yIwDQYJKoZIhvcNAQELBQAwUzEsMCoGA1UEAwwjS1NlRm9saW8gZGV0ZXJtaW5pc3RpYyB0ZXN0IGZpeHR1cmUxFjAUBgNVBAoMDVJTSSBUZXN0IE9ubHkxCzAJBgNVBAYTAlBMMB4XDTI2MDcyMzA2MzM1OVoXDTM2MDcyMDA2MzM1OVowUzEsMCoGA1UEAwwjS1NlRm9saW8gZGV0ZXJtaW5pc3RpYyB0ZXN0IGZpeHR1cmUxFjAUBgNVBAoMDVJTSSBUZXN0IE9ubHkxCzAJBgNVBAYTAlBMMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEApQueThqXdaR1N3X7Tt+y0dhhVh7gTDc+SxmEB/8teCtfZwWUjI4prSBvk+3aAq+rHbvLZOxerCqhsPOZW1douIbt/PGdF++8uVePBgdwrhD/RHXK4OA57Wwi4k9Ar0vlyn6GrMq/cYUbBR6sYOpCu2IZf+2O6Y8thumTbGvWvb02m9DSe33BCaKY0ZUcvHLjnpC8YYuU7HZgPy448uYEKUInNUd8iZJqcs74nxpOMfsd53gAGnIfxBkTTiTKiZKVhP9pLzKX4PxSyr99mi8lew7MCxOxv8Y9VMqk9EEQXP6sttVC5HD0In6i/K+fy3CQyR7DVfA9DRMJgVPJsG46HQIDAQABo1MwUTAdBgNVHQ4EFgQUSUYwL4rbBfjd0YAfdmScOQHnjtYwHwYDVR0jBBgwFoAUSUYwL4rbBfjd0YAfdmScOQHnjtYwDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEANXACp5Azdv57EHtQYfTlcY6LaROnktMukgfRu+EQRLy5eDl6durVdsUMaOdQUB3k53yipM9sr+I3yBigETYUDn9XUMN0NXYsOkMRpcqkI9eclNp/k5g6FRXYfVhot6aCq74fhb9FZJH2MXuiR9NwFQyK3JPJ8MM7BvPtad/Yh0AObYQXz+CMrFJnIUpOqAk9xS83iElVETSn6iFr1OuNWlBznp5sGxt2oPJqcMcwYydLFu86oiMxRg/XDnl+FYQ5pnYDn1vOhtbkpid3xbNnGqmO8WfvwTiUthl81ZkYfob04kgrlVhccwnGwTZqab7AETpH2mZKyJKA+jyfRcv8Wg==";

fn key(id: &str, valid_from: i64) -> KsefPublicKey {
    KsefPublicKey {
        certificate: "MIIB".into(),
        certificate_id: format!("cert-{id}"),
        public_key_id: id.into(),
        usage: vec![KeyPurpose::SymmetricKeyEncryption],
        valid_from: Utc.timestamp_opt(valid_from, 0).unwrap(),
        valid_to: Utc.timestamp_opt(9_999_999_999, 0).unwrap(),
    }
}

#[test]
fn official_public_key_payload_deserializes() {
    let payload = br#"{
      "certificate":"MIIB",
      "certificateId":"cert-1",
      "publicKeyId":"key-1",
      "usage":["SymmetricKeyEncryption"],
      "validFrom":"2026-07-20T10:00:00Z",
      "validTo":"2028-07-20T10:00:00Z"
    }"#;
    let key: KsefPublicKey = serde_json::from_slice(payload).unwrap();
    assert_eq!(key.certificate_id, "cert-1");
    assert_eq!(key.usage, vec![KeyPurpose::SymmetricKeyEncryption]);
}

#[test]
fn official_certificate_field_decodes_to_rsa_public_key() {
    use rsa::traits::PublicKeyParts;

    let mut certificate = key("rsa", 1);
    certificate.certificate = RSA_CERTIFICATE_DER_BASE64.into();

    let public_key = certificate.rsa_public_key().unwrap();

    assert_eq!(public_key.n().bits(), 2048);
}

#[test]
fn malformed_certificate_fails_closed_without_echoing_certificate() {
    let mut certificate = key("bad", 1);
    certificate.certificate = "not-secret-certificate-content".into();

    let error = certificate.rsa_public_key().unwrap_err();
    let diagnostic = format!("{error:?} {error}");

    assert!(!diagnostic.contains(&certificate.certificate));
}

#[test]
fn overlapping_rotation_keys_select_latest_valid_from() {
    let now = Utc.timestamp_opt(2_000_000_000, 0).unwrap();
    let catalog = KsefPublicKeyCatalog::new(vec![key("old", 1), key("new", 2)]);

    let selected = catalog
        .select(KeyPurpose::SymmetricKeyEncryption, now)
        .unwrap();

    assert_eq!(selected.public_key_id, "new");
}

#[tokio::test]
async fn key_rejection_refreshes_catalog_and_retries_only_once() {
    let attempts = AtomicUsize::new(0);
    let refreshes = AtomicUsize::new(0);
    let result = retry_once_after_public_key_rotation(
        || async {
            let attempt = attempts.fetch_add(1, Ordering::SeqCst);
            if attempt == 0 {
                Err(KsefError::Http {
                    status: 400,
                    problem: ksefolio_ksef_client::KsefProblem {
                        status: 400,
                        title: Some("Bad Request".into()),
                        detail: None,
                        code: Some("21470".into()),
                    },
                    warnings: vec![],
                    request_id: None,
                })
            } else {
                Ok(HttpResponse {
                    status: 201,
                    headers: vec![],
                    body: vec![],
                })
            }
        },
        || async {
            refreshes.fetch_add(1, Ordering::SeqCst);
            Ok(())
        },
    )
    .await
    .unwrap();

    assert_eq!(result.status, 201);
    assert_eq!(attempts.load(Ordering::SeqCst), 2);
    assert_eq!(refreshes.load(Ordering::SeqCst), 1);
}

struct MockTransport {
    response: Mutex<Option<HttpResponse>>,
    requests: Arc<Mutex<Vec<HttpRequest>>>,
}

#[async_trait]
impl HttpTransport for MockTransport {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.requests.lock().unwrap().push(request);
        self.response
            .lock()
            .unwrap()
            .take()
            .ok_or_else(|| KsefError::Internal("no canned response".into()))
    }
}

#[tokio::test]
async fn public_key_endpoint_decodes_official_array_without_bearer() {
    let requests = Arc::new(Mutex::new(Vec::new()));
    let transport = MockTransport {
        response: Mutex::new(Some(HttpResponse {
            status: 200,
            headers: vec![],
            body: br#"[{
              "certificate":"MIIB",
              "certificateId":"cert-1",
              "publicKeyId":"key-1",
              "usage":["SymmetricKeyEncryption"],
              "validFrom":"2026-07-20T10:00:00Z",
              "validTo":"2028-07-20T10:00:00Z"
            }]"#
            .to_vec(),
        })),
        requests: Arc::clone(&requests),
    };
    let client = TransportKsefClient::new(transport, "https://api-test.ksef.mf.gov.pl/v2");

    let keys = client.get_public_key_certificates().await.unwrap();

    assert_eq!(keys[0].public_key_id, "key-1");
    let requests = requests.lock().unwrap();
    assert!(requests[0]
        .url
        .ends_with("/security/public-key-certificates"));
    assert!(!requests[0].attach_bearer);
}

#[tokio::test]
async fn problem_details_code_21470_is_exposed_to_rotation_seam() {
    let transport = MockTransport {
        response: Mutex::new(Some(HttpResponse {
            status: 400,
            headers: vec![],
            body: br#"{
              "status":400,
              "title":"Bad Request",
              "errors":[
                {"code":21405,"description":"validation failed","details":[]},
                {"code":21470,"description":"unsupported key","details":[]}
              ]
            }"#
            .to_vec(),
        })),
        requests: Arc::new(Mutex::new(Vec::new())),
    };
    let client = TransportKsefClient::new(transport, "https://api-test.ksef.mf.gov.pl/v2");
    let body = StartExportBody::permanent_storage_hwm(
        "2026-07-01T00:00:00Z",
        "QIoAK/Yc3s27Z4t3SZY4Mhp8JNLH7Vl4N3lNlJAEig8=",
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        "AQIDBAUGBwgJCgsMDQ4PEA==",
    );

    let error = client.start_invoice_export(&body).await.unwrap_err();

    assert!(is_public_key_rotation_rejection(&error));
}
