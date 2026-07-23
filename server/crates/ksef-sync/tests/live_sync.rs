use aes::cipher::{block_padding::Pkcs7, BlockEncryptMut, KeyIvInit};
use async_trait::async_trait;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use chrono::{TimeZone, Utc};
use ksefolio_ksef_client::{
    wrap_aes_key_oaep_sha256, ExportEncryptionMaterial, ExportPart, HttpRequest, HttpResponse,
    HttpTransport, KeyPurpose, KsefEnvironment, KsefError, KsefPublicKey,
};
use ksefolio_ksef_sync::live_sync::{
    decrypt_and_verify_export_part, execute_export_cycle_with_rng, validate_and_order_export_parts,
};
use rand::{rngs::StdRng, SeedableRng};
use sha2::{Digest, Sha256};
use std::io::{Cursor, Write};
use std::sync::{Arc, Mutex};
use zip::{write::SimpleFileOptions, ZipWriter};

const RSA_CERTIFICATE_DER_BASE64: &str = "MIIDhzCCAm+gAwIBAgIUdTk475+p23liLjTqre2T8+zw/yIwDQYJKoZIhvcNAQELBQAwUzEsMCoGA1UEAwwjS1NlRm9saW8gZGV0ZXJtaW5pc3RpYyB0ZXN0IGZpeHR1cmUxFjAUBgNVBAoMDVJTSSBUZXN0IE9ubHkxCzAJBgNVBAYTAlBMMB4XDTI2MDcyMzA2MzM1OVoXDTM2MDcyMDA2MzM1OVowUzEsMCoGA1UEAwwjS1NlRm9saW8gZGV0ZXJtaW5pc3RpYyB0ZXN0IGZpeHR1cmUxFjAUBgNVBAoMDVJTSSBUZXN0IE9ubHkxCzAJBgNVBAYTAlBMMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEApQueThqXdaR1N3X7Tt+y0dhhVh7gTDc+SxmEB/8teCtfZwWUjI4prSBvk+3aAq+rHbvLZOxerCqhsPOZW1douIbt/PGdF++8uVePBgdwrhD/RHXK4OA57Wwi4k9Ar0vlyn6GrMq/cYUbBR6sYOpCu2IZf+2O6Y8thumTbGvWvb02m9DSe33BCaKY0ZUcvHLjnpC8YYuU7HZgPy448uYEKUInNUd8iZJqcs74nxpOMfsd53gAGnIfxBkTTiTKiZKVhP9pLzKX4PxSyr99mi8lew7MCxOxv8Y9VMqk9EEQXP6sttVC5HD0In6i/K+fy3CQyR7DVfA9DRMJgVPJsG46HQIDAQABo1MwUTAdBgNVHQ4EFgQUSUYwL4rbBfjd0YAfdmScOQHnjtYwHwYDVR0jBBgwFoAUSUYwL4rbBfjd0YAfdmScOQHnjtYwDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEANXACp5Azdv57EHtQYfTlcY6LaROnktMukgfRu+EQRLy5eDl6durVdsUMaOdQUB3k53yipM9sr+I3yBigETYUDn9XUMN0NXYsOkMRpcqkI9eclNp/k5g6FRXYfVhot6aCq74fhb9FZJH2MXuiR9NwFQyK3JPJ8MM7BvPtad/Yh0AObYQXz+CMrFJnIUpOqAk9xS83iElVETSn6iFr1OuNWlBznp5sGxt2oPJqcMcwYydLFu86oiMxRg/XDnl+FYQ5pnYDn1vOhtbkpid3xbNnGqmO8WfvwTiUthl81ZkYfob04kgrlVhccwnGwTZqab7AETpH2mZKyJKA+jyfRcv8Wg==";

type Aes256CbcEnc = cbc::Encryptor<aes::Aes256>;

#[derive(Clone)]
struct FixtureTransport {
    state: Arc<FixtureState>,
}

struct FixtureState {
    requests: Mutex<Vec<HttpRequest>>,
    status_body: Vec<u8>,
    part_1: Vec<u8>,
    part_2: Vec<u8>,
}

impl FixtureTransport {
    fn new(archive: &[u8], material: &ExportEncryptionMaterial) -> Self {
        Self::with_declared_size(archive, material, archive.len() as u64)
    }

    fn with_declared_size(
        archive: &[u8],
        material: &ExportEncryptionMaterial,
        declared_size: u64,
    ) -> Self {
        let split = archive.len() / 2;
        let plain_1 = &archive[..split];
        let plain_2 = &archive[split..];
        let part_1 = encrypt_part(plain_1, material);
        let part_2 = encrypt_part(plain_2, material);
        let status_body = serde_json::to_vec(&serde_json::json!({
            "status": {"code": 200, "description": "done"},
            "package": {
                "invoiceCount": 1,
                "isTruncated": false,
                "parts": [
                    part_json(2, plain_2, &part_2),
                    part_json(1, plain_1, &part_1)
                ],
                "permanentStorageHwmDate": "2026-07-21T10:15:00Z",
                "size": declared_size
            }
        }))
        .unwrap();
        Self {
            state: Arc::new(FixtureState {
                requests: Mutex::new(Vec::new()),
                status_body,
                part_1,
                part_2,
            }),
        }
    }

    fn with_package_field(
        archive: &[u8],
        material: &ExportEncryptionMaterial,
        field: &str,
        value: serde_json::Value,
    ) -> Self {
        let mut transport = Self::new(archive, material);
        let state = Arc::get_mut(&mut transport.state).unwrap();
        let mut status: serde_json::Value = serde_json::from_slice(&state.status_body).unwrap();
        status["package"][field] = value;
        state.status_body = serde_json::to_vec(&status).unwrap();
        transport
    }

    fn requests(&self) -> Vec<HttpRequest> {
        self.state.requests.lock().unwrap().clone()
    }
}

#[async_trait]
impl HttpTransport for FixtureTransport {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.state.requests.lock().unwrap().push(request.clone());
        let (status, body) = if request.url.ends_with("/auth/challenge") {
            (
                200,
                br#"{"challenge":"20260721-CR-0000000000-0000000000-00"}"#.to_vec(),
            )
        } else if request.url.ends_with("/auth/xades-signature") {
            (
                202,
                br#"{"referenceNumber":"auth-1","authenticationToken":{"token":"operation-token"}}"#
                    .to_vec(),
            )
        } else if request.url.ends_with("/auth/auth-1") {
            (200, br#"{"status":{"code":200}}"#.to_vec())
        } else if request.url.ends_with("/auth/token/redeem") {
            (
                200,
                br#"{"accessToken":{"token":"access-token"},"refreshToken":{"token":"refresh-token"}}"#
                    .to_vec(),
            )
        } else if request.url.ends_with("/security/public-key-certificates") {
            (
                200,
                serde_json::to_vec(&serde_json::json!([{
                    "certificate": RSA_CERTIFICATE_DER_BASE64,
                    "certificateId": "cert-1",
                    "publicKeyId": "tmtCidSRzR4fvNpLU5hMOM6FzamxJf0BBR8IkXIAwsY=",
                    "usage": ["SymmetricKeyEncryption"],
                    "validFrom": "2026-01-01T00:00:00Z",
                    "validTo": "2030-01-01T00:00:00Z"
                }]))
                .unwrap(),
            )
        } else if request.url.ends_with("/invoices/exports")
            && request.method == ksefolio_ksef_client::Method::Post
        {
            (201, br#"{"referenceNumber":"export-1"}"#.to_vec())
        } else if request.url.ends_with("/invoices/exports/export-1") {
            (200, self.state.status_body.clone())
        } else if request.url == "https://download.example/part-1" {
            (200, self.state.part_1.clone())
        } else if request.url == "https://download.example/part-2" {
            (200, self.state.part_2.clone())
        } else {
            return Err(KsefError::Internal(format!(
                "unexpected fixture request {}",
                request.url
            )));
        };
        Ok(HttpResponse {
            status,
            headers: vec![],
            body,
        })
    }
}

fn encrypt_part(plaintext: &[u8], material: &ExportEncryptionMaterial) -> Vec<u8> {
    Aes256CbcEnc::new(&material.aes_key.into(), &material.iv.into())
        .encrypt_padded_vec_mut::<Pkcs7>(plaintext)
}

fn part_json(ordinal: u32, plaintext: &[u8], ciphertext: &[u8]) -> serde_json::Value {
    serde_json::json!({
        "encryptedPartHash": B64.encode(Sha256::digest(ciphertext)),
        "encryptedPartSize": ciphertext.len(),
        "expirationDate": "2026-07-28T12:00:00Z",
        "method": "GET",
        "ordinalNumber": ordinal,
        "partHash": B64.encode(Sha256::digest(plaintext)),
        "partName": format!("part-{ordinal}.zip.aes"),
        "partSize": plaintext.len(),
        "url": format!("https://download.example/part-{ordinal}")
    })
}

fn fixture_zip() -> Vec<u8> {
    let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
    let options = SimpleFileOptions::default();
    writer.start_file("invoice.xml", options).unwrap();
    writer.write_all(b"<Invoice>fixture</Invoice>").unwrap();
    writer.start_file("_metadata.json", options).unwrap();
    writer
        .write_all(
            br#"{"invoices":[{"ksef_number":"1234567890-20260721-000000000000-00","xml_path":"invoice.xml"}]}"#,
        )
        .unwrap();
    writer.finish().unwrap().into_inner()
}

#[tokio::test]
async fn live_export_uses_wrapped_random_material_and_reassembles_parts_in_ordinal_order() {
    let archive = fixture_zip();
    let mut fixture_rng = StdRng::seed_from_u64(7);
    let material = ExportEncryptionMaterial::generate(&mut fixture_rng);
    let transport = FixtureTransport::new(&archive, &material);
    let mut execution_rng = StdRng::seed_from_u64(7);
    let now = Utc.with_ymd_and_hms(2026, 7, 23, 8, 0, 0).unwrap();

    let result = execute_export_cycle_with_rng(
        transport.clone(),
        KsefEnvironment::Test,
        "2026-07-01T00:00:00Z".parse().unwrap(),
        |_| async { Ok(b"<signed/>".to_vec()) },
        &mut execution_rng,
        now,
    )
    .await
    .unwrap();

    assert_eq!(result.export_reference, "export-1");
    assert_eq!(result.package.entries.len(), 2);
    assert_eq!(
        result.next_hwm,
        "2026-07-21T10:15:00Z"
            .parse::<chrono::DateTime<Utc>>()
            .unwrap()
    );

    let requests = transport.requests();
    let start_request = requests
        .iter()
        .find(|request| {
            request.url.ends_with("/invoices/exports")
                && request.method == ksefolio_ksef_client::Method::Post
        })
        .unwrap();
    let body: serde_json::Value =
        serde_json::from_slice(start_request.body.as_ref().unwrap()).unwrap();
    assert_eq!(body["compressionType"], "Zip");
    assert_eq!(
        body["encryption"]["initializationVector"],
        B64.encode(material.iv)
    );
    let wrapped = B64
        .decode(
            body["encryption"]["encryptedSymmetricKey"]
                .as_str()
                .unwrap(),
        )
        .unwrap();
    let fixture_certificate = KsefPublicKey {
        certificate: RSA_CERTIFICATE_DER_BASE64.into(),
        certificate_id: "cert-1".into(),
        public_key_id: "tmtCidSRzR4fvNpLU5hMOM6FzamxJf0BBR8IkXIAwsY=".into(),
        usage: vec![KeyPurpose::SymmetricKeyEncryption],
        valid_from: "2026-01-01T00:00:00Z".parse().unwrap(),
        valid_to: "2030-01-01T00:00:00Z".parse().unwrap(),
    };
    let mut expected_rng = StdRng::seed_from_u64(7);
    let expected_material = ExportEncryptionMaterial::generate(&mut expected_rng);
    let expected_wrapped = wrap_aes_key_oaep_sha256(
        &fixture_certificate.rsa_public_key().unwrap(),
        &expected_material.aes_key,
        &mut expected_rng,
    )
    .unwrap();
    assert_eq!(wrapped, expected_wrapped);

    let downloads: Vec<_> = requests
        .iter()
        .filter(|request| request.url.starts_with("https://download.example/"))
        .collect();
    assert_eq!(downloads[0].url, "https://download.example/part-1");
    assert_eq!(downloads[1].url, "https://download.example/part-2");
    assert!(downloads.iter().all(|request| {
        !request.attach_bearer
            && request
                .headers
                .iter()
                .all(|(name, _)| !name.eq_ignore_ascii_case("authorization"))
    }));
    let public_key_request = requests
        .iter()
        .find(|request| request.url.ends_with("/security/public-key-certificates"))
        .unwrap();
    assert!(!public_key_request.attach_bearer);
}

#[tokio::test]
async fn reassembled_plaintext_must_match_declared_package_size() {
    let archive = fixture_zip();
    let mut fixture_rng = StdRng::seed_from_u64(11);
    let material = ExportEncryptionMaterial::generate(&mut fixture_rng);
    let transport =
        FixtureTransport::with_declared_size(&archive, &material, archive.len() as u64 + 1);
    let transport_for_assertion = transport.clone();
    let mut execution_rng = StdRng::seed_from_u64(11);

    let error = execute_export_cycle_with_rng(
        transport,
        KsefEnvironment::Test,
        "2026-07-01T00:00:00Z".parse().unwrap(),
        |_| async { Ok(b"<signed/>".to_vec()) },
        &mut execution_rng,
        Utc.with_ymd_and_hms(2026, 7, 23, 8, 0, 0).unwrap(),
    )
    .await
    .unwrap_err();

    assert!(error
        .to_string()
        .contains("part plaintext sizes do not match package size"));
    assert!(transport_for_assertion
        .requests()
        .iter()
        .all(|request| !request.url.starts_with("https://download.example/")));
}

#[tokio::test]
async fn invoice_count_above_official_limit_fails_before_download() {
    let archive = fixture_zip();
    let mut fixture_rng = StdRng::seed_from_u64(12);
    let material = ExportEncryptionMaterial::generate(&mut fixture_rng);
    let transport = FixtureTransport::with_package_field(
        &archive,
        &material,
        "invoiceCount",
        serde_json::json!(10_001),
    );
    let transport_for_assertion = transport.clone();
    let mut execution_rng = StdRng::seed_from_u64(12);

    let error = execute_export_cycle_with_rng(
        transport,
        KsefEnvironment::Test,
        "2026-07-01T00:00:00Z".parse().unwrap(),
        |_| async { Ok(b"<signed/>".to_vec()) },
        &mut execution_rng,
        Utc.with_ymd_and_hms(2026, 7, 23, 8, 0, 0).unwrap(),
    )
    .await
    .unwrap_err();

    assert!(error
        .to_string()
        .contains("invoice count exceeds KSeF limit of 10000"));
    assert!(transport_for_assertion
        .requests()
        .iter()
        .all(|request| !request.url.starts_with("https://download.example/")));
}

#[tokio::test]
async fn package_above_local_archive_limit_fails_before_download() {
    let archive = fixture_zip();
    let mut fixture_rng = StdRng::seed_from_u64(13);
    let material = ExportEncryptionMaterial::generate(&mut fixture_rng);
    let transport = FixtureTransport::with_package_field(
        &archive,
        &material,
        "size",
        serde_json::json!(ksefolio_ksef_sync::archive::MAX_ARCHIVE_BYTES + 1),
    );
    let transport_for_assertion = transport.clone();
    let mut execution_rng = StdRng::seed_from_u64(13);

    let error = execute_export_cycle_with_rng(
        transport,
        KsefEnvironment::Test,
        "2026-07-01T00:00:00Z".parse().unwrap(),
        |_| async { Ok(b"<signed/>".to_vec()) },
        &mut execution_rng,
        Utc.with_ymd_and_hms(2026, 7, 23, 8, 0, 0).unwrap(),
    )
    .await
    .unwrap_err();

    assert!(error
        .to_string()
        .contains("package size exceeds local limit"));
    assert!(transport_for_assertion
        .requests()
        .iter()
        .all(|request| !request.url.starts_with("https://download.example/")));
}

#[tokio::test]
async fn excessive_part_count_fails_before_download() {
    let archive = fixture_zip();
    let mut fixture_rng = StdRng::seed_from_u64(14);
    let material = ExportEncryptionMaterial::generate(&mut fixture_rng);
    let part_count = ksefolio_ksef_sync::archive::MAX_ENTRY_COUNT + 1;
    let parts = (1..=part_count)
        .map(|ordinal| {
            let mut part = part_json(1, b"x", &[0; 16]);
            part["ordinalNumber"] = serde_json::json!(ordinal);
            part
        })
        .collect();
    let transport = FixtureTransport::with_package_field(
        &archive,
        &material,
        "parts",
        serde_json::Value::Array(parts),
    );
    let transport_for_assertion = transport.clone();
    let mut execution_rng = StdRng::seed_from_u64(14);

    let error = execute_export_cycle_with_rng(
        transport,
        KsefEnvironment::Test,
        "2026-07-01T00:00:00Z".parse().unwrap(),
        |_| async { Ok(b"<signed/>".to_vec()) },
        &mut execution_rng,
        Utc.with_ymd_and_hms(2026, 7, 23, 8, 0, 0).unwrap(),
    )
    .await
    .unwrap_err();

    assert!(error
        .to_string()
        .contains("export part count exceeds local limit"));
    assert!(transport_for_assertion
        .requests()
        .iter()
        .all(|request| !request.url.starts_with("https://download.example/")));
}

#[test]
fn malformed_padding_and_plaintext_tamper_fail_without_secret_diagnostics() {
    let material = ExportEncryptionMaterial {
        aes_key: [0xA5; 32],
        iv: [0x5A; 16],
    };
    let plaintext = b"part plaintext";
    let mut ciphertext = encrypt_part(plaintext, &material);
    *ciphertext.last_mut().unwrap() ^= 0xFF;
    let padding_part: ExportPart =
        serde_json::from_value(part_json(1, plaintext, &ciphertext)).unwrap();

    let padding_error =
        decrypt_and_verify_export_part(&padding_part, &ciphertext, &material).unwrap_err();
    let padding_diagnostic = format!("{padding_error:?} {padding_error}");
    assert!(padding_diagnostic.contains("PKCS#7"));
    assert!(!padding_diagnostic.contains(&B64.encode(material.aes_key)));
    assert!(!padding_diagnostic.contains(&B64.encode(material.iv)));
    assert!(!padding_diagnostic.contains("part plaintext"));

    let wrong_plaintext = b"different plaintext";
    let valid_ciphertext = encrypt_part(wrong_plaintext, &material);
    let mut tamper_part: ExportPart =
        serde_json::from_value(part_json(2, plaintext, &valid_ciphertext)).unwrap();
    tamper_part.part_size = wrong_plaintext.len() as u64;
    let tamper_error =
        decrypt_and_verify_export_part(&tamper_part, &valid_ciphertext, &material).unwrap_err();
    assert!(tamper_error.to_string().contains("plaintext hash mismatch"));
}

#[test]
fn duplicate_or_gapped_ordinals_fail_closed() {
    let material = ExportEncryptionMaterial {
        aes_key: [1; 32],
        iv: [2; 16],
    };
    let ciphertext = encrypt_part(b"fixture", &material);
    let part_1: ExportPart = serde_json::from_value(part_json(1, b"fixture", &ciphertext)).unwrap();
    let mut part_3 = part_1.clone();
    part_3.ordinal_number = 3;

    let error = validate_and_order_export_parts(&[part_3, part_1]).unwrap_err();

    assert!(error.to_string().contains("expected ordinal 2"));
}
