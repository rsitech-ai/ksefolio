//! Concrete `reqwest` adapter for live MF calls.

use crate::error::KsefError;
use crate::http::{HttpRequest, HttpResponse, HttpTransport, Method, DEFAULT_MAX_RESPONSE_BYTES};
use async_trait::async_trait;

#[derive(Clone)]
pub struct ReqwestTransport {
    client: reqwest::Client,
}

impl ReqwestTransport {
    pub fn new() -> Result<Self, KsefError> {
        let client = reqwest::Client::builder()
            .user_agent(concat!("ksefolio/", env!("CARGO_PKG_VERSION")))
            .build()
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        Ok(Self { client })
    }
}

#[async_trait]
impl HttpTransport for ReqwestTransport {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.send_with_limit(request, DEFAULT_MAX_RESPONSE_BYTES)
            .await
    }

    async fn send_with_limit(
        &self,
        request: HttpRequest,
        max_bytes: usize,
    ) -> Result<HttpResponse, KsefError> {
        let method = match request.method {
            Method::Get => reqwest::Method::GET,
            Method::Post => reqwest::Method::POST,
            Method::Delete => reqwest::Method::DELETE,
        };
        let mut builder = self.client.request(method, &request.url);
        for (name, value) in &request.headers {
            builder = builder.header(name, value);
        }
        if let Some(body) = request.body {
            builder = builder.body(body);
        }
        let mut response = builder
            .send()
            .await
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        if response
            .content_length()
            .is_some_and(|length| length > max_bytes as u64)
        {
            return Err(KsefError::Internal(format!(
                "response body exceeds limit of {max_bytes} bytes"
            )));
        }
        let status = response.status().as_u16();
        let headers = response
            .headers()
            .iter()
            .map(|(k, v)| {
                (
                    k.as_str().to_string(),
                    v.to_str().unwrap_or_default().to_string(),
                )
            })
            .collect();
        let mut body = Vec::with_capacity(
            response
                .content_length()
                .and_then(|length| usize::try_from(length).ok())
                .unwrap_or(0),
        );
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|e| KsefError::Internal(e.to_string()))?
        {
            let new_len = body.len().checked_add(chunk.len()).ok_or_else(|| {
                KsefError::Internal(format!("response body exceeds limit of {max_bytes} bytes"))
            })?;
            if new_len > max_bytes {
                return Err(KsefError::Internal(format!(
                    "response body exceeds limit of {max_bytes} bytes"
                )));
            }
            body.extend_from_slice(&chunk);
        }
        Ok(HttpResponse {
            status,
            headers,
            body,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    async fn chunked_server(chunks: &[&[u8]]) -> (String, tokio::task::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let chunks = chunks
            .iter()
            .map(|chunk| chunk.to_vec())
            .collect::<Vec<_>>();
        let handle = tokio::spawn(async move {
            let (mut stream, _) = listener.accept().await.unwrap();
            let mut request = vec![0_u8; 1024];
            let _ = stream.read(&mut request).await.unwrap();
            stream
                .write_all(
                    b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n",
                )
                .await
                .unwrap();
            for chunk in chunks {
                let header = format!("{:X}\r\n", chunk.len());
                stream.write_all(header.as_bytes()).await.unwrap();
                stream.write_all(&chunk).await.unwrap();
                stream.write_all(b"\r\n").await.unwrap();
            }
            let _ = stream.write_all(b"0\r\n\r\n").await;
        });
        (format!("http://{address}"), handle)
    }

    fn get(url: String) -> HttpRequest {
        HttpRequest {
            method: Method::Get,
            url,
            headers: Vec::new(),
            body: None,
            attach_bearer: false,
        }
    }

    #[tokio::test]
    async fn rejects_chunked_response_as_soon_as_streamed_bytes_exceed_limit() {
        let (url, server) = chunked_server(&[b"1234", b"56789"]).await;
        let transport = ReqwestTransport::new().unwrap();

        let error = transport.send_with_limit(get(url), 8).await.unwrap_err();

        assert!(error
            .to_string()
            .contains("response body exceeds limit of 8 bytes"));
        server.await.unwrap();
    }

    #[tokio::test]
    async fn accepts_response_exactly_at_streaming_limit() {
        let (url, server) = chunked_server(&[b"1234", b"5678"]).await;
        let transport = Arc::new(ReqwestTransport::new().unwrap());

        let response = transport.send_with_limit(get(url), 8).await.unwrap();

        assert_eq!(response.body, b"12345678");
        server.await.unwrap();
    }
}
