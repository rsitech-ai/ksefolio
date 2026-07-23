//! Minimal HTTP transport trait used by the KSeF client.

use crate::error::KsefError;
use async_trait::async_trait;

/// Conservative default for response bodies that do not opt into a tighter cap.
///
/// This matches the local 64 MiB compressed export-package limit, with one AES
/// block of headroom for an encrypted package part.
pub const DEFAULT_MAX_RESPONSE_BYTES: usize = 64 * 1024 * 1024 + 16;
/// JSON control-plane responses are metadata, not package payloads.
pub const MAX_JSON_RESPONSE_BYTES: usize = 8 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Get,
    Post,
    Delete,
}

#[derive(Debug, Clone)]
pub struct HttpRequest {
    pub method: Method,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    /// When false, callers must not attach a KSeF bearer token (download URLs).
    pub attach_bearer: bool,
}

#[derive(Debug, Clone)]
pub struct HttpResponse {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn header_value(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }

    pub fn request_id(&self) -> Option<String> {
        self.header_value("x-request-id")
            .or_else(|| self.header_value("x-correlation-id"))
            .map(str::to_string)
    }
}

#[async_trait]
pub trait HttpTransport: Send + Sync {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError>;

    /// Send a request while rejecting a response body larger than `max_bytes`.
    ///
    /// The default preserves compatibility for mock/custom transports and
    /// validates their completed response. Streaming transports should
    /// override this method so the cap is enforced while reading the body.
    async fn send_with_limit(
        &self,
        request: HttpRequest,
        max_bytes: usize,
    ) -> Result<HttpResponse, KsefError> {
        let response = self.send(request).await?;
        reject_oversized_response(response, max_bytes)
    }
}

pub(crate) fn reject_oversized_response(
    response: HttpResponse,
    max_bytes: usize,
) -> Result<HttpResponse, KsefError> {
    if response.body.len() > max_bytes {
        return Err(KsefError::Internal(format!(
            "response body exceeds limit of {max_bytes} bytes"
        )));
    }
    Ok(response)
}
