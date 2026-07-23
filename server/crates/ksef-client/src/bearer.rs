//! Transport wrapper that attaches a KSeF access token when `attach_bearer` is set.

use crate::error::KsefError;
use crate::http::{HttpRequest, HttpResponse, HttpTransport, DEFAULT_MAX_RESPONSE_BYTES};
use async_trait::async_trait;
use std::sync::{Arc, Mutex};

pub struct BearerTransport<T: HttpTransport> {
    inner: T,
    token: Mutex<Option<String>>,
}

impl<T: HttpTransport> BearerTransport<T> {
    pub fn new(inner: T) -> Self {
        Self {
            inner,
            token: Mutex::new(None),
        }
    }

    pub fn set_access_token(&self, token: impl Into<String>) {
        *self.token.lock().expect("bearer token lock") = Some(token.into());
    }
}

#[async_trait]
impl<T: HttpTransport> HttpTransport for BearerTransport<T> {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        self.send_with_limit(request, DEFAULT_MAX_RESPONSE_BYTES)
            .await
    }

    async fn send_with_limit(
        &self,
        mut request: HttpRequest,
        max_bytes: usize,
    ) -> Result<HttpResponse, KsefError> {
        if request.attach_bearer {
            if let Some(token) = self.token.lock().expect("bearer token lock").as_ref() {
                request
                    .headers
                    .push(("Authorization".into(), format!("Bearer {token}")));
            }
        }
        self.inner.send_with_limit(request, max_bytes).await
    }
}

#[async_trait]
impl<T: HttpTransport + ?Sized> HttpTransport for Arc<T> {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        (**self).send(request).await
    }

    async fn send_with_limit(
        &self,
        request: HttpRequest,
        max_bytes: usize,
    ) -> Result<HttpResponse, KsefError> {
        (**self).send_with_limit(request, max_bytes).await
    }
}
