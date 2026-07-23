//! Export part download with SHA-256 verification.

use crate::error::KsefError;
use crate::exports::{DownloadedPart, ExportDownloader, ExportPart};
use crate::http::{
    HttpRequest, HttpResponse, HttpTransport, Method, DEFAULT_MAX_RESPONSE_BYTES,
    MAX_JSON_RESPONSE_BYTES,
};
use crate::rate_limit::RetryDirective;
use async_trait::async_trait;
use sha2::{Digest, Sha256};

pub struct HashVerifyingDownloader<T: HttpTransport> {
    transport: T,
}

impl<T: HttpTransport> HashVerifyingDownloader<T> {
    pub fn new(transport: T) -> Self {
        Self { transport }
    }
}

#[async_trait]
impl<T: HttpTransport> ExportDownloader for HashVerifyingDownloader<T> {
    async fn download_part(&self, part: &ExportPart) -> Result<DownloadedPart, KsefError> {
        if !part.method.eq_ignore_ascii_case("GET") {
            return Err(KsefError::Internal(format!(
                "unsupported export download method {}",
                part.method
            )));
        }
        let request = HttpRequest {
            method: Method::Get,
            url: part.url.clone(),
            headers: vec![("Accept".into(), "application/octet-stream".into())],
            body: None,
            attach_bearer: false,
        };
        let declared_size = usize::try_from(part.encrypted_part_size).map_err(|_| {
            KsefError::Internal(format!(
                "export part {} encrypted size exceeds local response limit",
                part.ordinal_number
            ))
        })?;
        if declared_size > DEFAULT_MAX_RESPONSE_BYTES {
            return Err(KsefError::Internal(format!(
                "export part {} encrypted size exceeds local response limit",
                part.ordinal_number
            )));
        }
        let response = self
            .transport
            .send_with_limit(request, declared_size)
            .await?;
        if !(200..300).contains(&response.status) {
            return Err(KsefError::Internal(format!(
                "download HTTP {}",
                response.status
            )));
        }
        verify_part_hash(part, &response.body)
    }
}

pub fn verify_part_hash(part: &ExportPart, bytes: &[u8]) -> Result<DownloadedPart, KsefError> {
    if bytes.len() as u64 != part.encrypted_part_size {
        return Err(KsefError::Internal(format!(
            "export part {} encrypted size mismatch (declared {}, received {})",
            part.ordinal_number,
            part.encrypted_part_size,
            bytes.len()
        )));
    }
    let digest = Sha256::digest(bytes);
    let hex = hex::encode(digest);
    let b64 = {
        use base64::{engine::general_purpose::STANDARD as B64, Engine};
        B64.encode(digest)
    };
    let declared = part.encrypted_part_hash.trim();
    if declared == b64 {
        return Ok(DownloadedPart {
            ordinal_number: part.ordinal_number,
            bytes: bytes.to_vec(),
            sha256_hex: hex,
        });
    }
    Err(KsefError::Internal(format!(
        "export part {} hash mismatch (declared {})",
        part.ordinal_number, declared
    )))
}

pub async fn poll_export_until_ready<T: HttpTransport>(
    transport: &T,
    base_url: &str,
    reference_number: &str,
    max_polls: usize,
) -> Result<crate::exports::ExportStatus, KsefError> {
    let base = base_url.trim_end_matches('/');
    for _ in 0..max_polls {
        let request = HttpRequest {
            method: Method::Get,
            url: format!("{base}/invoices/exports/{reference_number}"),
            headers: vec![
                ("X-Error-Format".into(), "problem-details".into()),
                ("Accept".into(), "application/json".into()),
            ],
            body: None,
            attach_bearer: true,
        };
        let response: HttpResponse = transport
            .send_with_limit(request, MAX_JSON_RESPONSE_BYTES)
            .await?;
        if response.status == 429 {
            let delay = RetryDirective::from_headers(&response.headers)
                .after
                .unwrap_or_else(|| std::time::Duration::from_secs(1));
            tokio::time::sleep(delay).await;
            continue;
        }
        if !(200..300).contains(&response.status) {
            return Err(KsefError::Internal(format!(
                "export poll HTTP {}",
                response.status
            )));
        }
        let status: crate::exports::ExportStatus = serde_json::from_slice(&response.body)
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        match status.status.code {
            100 => {
                tokio::time::sleep(std::time::Duration::from_secs(1)).await;
            }
            200 if status.package.is_some() => return Ok(status),
            200 => {
                return Err(KsefError::Internal(
                    "export status 200 did not include a package".into(),
                ));
            }
            code if code >= 400 || code == 210 => {
                return Err(KsefError::Internal(format!(
                    "export terminal status {} ({})",
                    status.status.code, status.status.description
                )));
            }
            code => {
                return Err(KsefError::Internal(format!(
                    "unexpected export status {code}"
                )));
            }
        }
    }
    Err(KsefError::Internal("export poll exhausted".into()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use async_trait::async_trait;

    #[test]
    fn verifies_fixture_bytes_base64() {
        let bytes = b"ksef-export-fixture-v0";
        let digest = Sha256::digest(bytes);
        let digest_b64 = {
            use base64::{engine::general_purpose::STANDARD as B64, Engine};
            B64.encode(digest)
        };
        let part = ExportPart {
            encrypted_part_hash: digest_b64.clone(),
            encrypted_part_size: bytes.len() as u64,
            expiration_date: "2026-07-21T13:00:00Z".into(),
            method: "GET".into(),
            ordinal_number: 1,
            url: "https://download.example/part-1".into(),
            part_hash: digest_b64,
            part_name: "part-1.zip.aes".into(),
            part_size: bytes.len() as u64,
        };
        assert_eq!(verify_part_hash(&part, bytes).unwrap().bytes, bytes);
    }

    struct OversizedMetadataTransport;

    #[async_trait]
    impl HttpTransport for OversizedMetadataTransport {
        async fn send(&self, _request: HttpRequest) -> Result<HttpResponse, KsefError> {
            Ok(HttpResponse {
                status: 200,
                headers: Vec::new(),
                body: vec![b' '; crate::http::MAX_JSON_RESPONSE_BYTES + 1],
            })
        }
    }

    #[tokio::test]
    async fn export_poll_rejects_oversized_metadata_response() {
        let error = poll_export_until_ready(
            &OversizedMetadataTransport,
            "https://example.test/v2",
            "export-1",
            1,
        )
        .await
        .unwrap_err();

        assert!(error.to_string().contains("response body exceeds limit"));
    }
}
