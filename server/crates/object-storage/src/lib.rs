//! Content-addressed immutable object storage for raw KSeF / bank source bytes.
//!
//! Adapters: local filesystem (default) or S3-compatible (`KSEFOLIO_S3_ENDPOINT`).

#![forbid(unsafe_code)]

mod reconcile;

pub use reconcile::{reconcile_keys, reconcile_store, ObjectStoreReconcileReport};

use async_trait::async_trait;
use futures::TryStreamExt;
use object_store::aws::AmazonS3Builder;
use object_store::path::Path as ObjectPath;
use object_store::{ObjectStore, ObjectStoreExt, PutPayload};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use thiserror::Error;
use tokio::fs;

#[derive(Debug, Error)]
pub enum ObjectStoreError {
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
    #[error("object not found: {0}")]
    NotFound(String),
    #[error("checksum mismatch after write")]
    ChecksumMismatch,
    #[error("s3: {0}")]
    S3(String),
    #[error("config: {0}")]
    Config(String),
}

pub type Result<T> = std::result::Result<T, ObjectStoreError>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ObjectRef {
    pub sha256: String,
    pub key: String,
    pub byte_length: u64,
    pub content_type: String,
}

#[async_trait]
pub trait ImmutableObjectStore: Send + Sync {
    async fn put_bytes(&self, content_type: &str, bytes: &[u8]) -> Result<ObjectRef>;
    async fn get_bytes(&self, key: &str) -> Result<Vec<u8>>;
    async fn exists(&self, key: &str) -> Result<bool>;
    /// Content-addressed keys under `sha256/` (excludes `tmp/` upload scratch).
    async fn list_content_keys(&self) -> Result<Vec<String>>;
}

fn content_key(digest: &str) -> String {
    format!("sha256/{}/{}", &digest[..2], digest)
}

fn digest_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

/// Local filesystem store. Layout: `{root}/sha256/<aa>/<digest>`.
#[derive(Debug, Clone)]
pub struct LocalFilesystemStore {
    root: PathBuf,
}

impl LocalFilesystemStore {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        Self { root: root.into() }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    fn final_path(root: &Path, digest: &str) -> PathBuf {
        let prefix = &digest[..2];
        root.join("sha256").join(prefix).join(digest)
    }
}

#[async_trait]
impl ImmutableObjectStore for LocalFilesystemStore {
    async fn put_bytes(&self, content_type: &str, bytes: &[u8]) -> Result<ObjectRef> {
        let digest = digest_hex(bytes);
        let key = content_key(&digest);
        let final_path = Self::final_path(&self.root, &digest);
        if final_path.exists() {
            let existing = fs::read(&final_path).await?;
            if existing.len() != bytes.len() || digest_hex(&existing) != digest {
                return Err(ObjectStoreError::ChecksumMismatch);
            }
            return Ok(ObjectRef {
                sha256: digest,
                key,
                byte_length: bytes.len() as u64,
                content_type: content_type.into(),
            });
        }

        // Upload-before-reference: write temp, verify, rename into final key.
        let tmp_dir = self.root.join("tmp");
        fs::create_dir_all(&tmp_dir).await?;
        let tmp_path = tmp_dir.join(format!("{digest}.partial"));
        fs::write(&tmp_path, bytes).await?;
        let written = fs::read(&tmp_path).await?;
        if written.len() != bytes.len() || digest_hex(&written) != digest {
            let _ = fs::remove_file(&tmp_path).await;
            return Err(ObjectStoreError::ChecksumMismatch);
        }
        if let Some(parent) = final_path.parent() {
            fs::create_dir_all(parent).await?;
        }
        fs::rename(&tmp_path, &final_path).await?;
        Ok(ObjectRef {
            sha256: digest,
            key,
            byte_length: bytes.len() as u64,
            content_type: content_type.into(),
        })
    }

    async fn get_bytes(&self, key: &str) -> Result<Vec<u8>> {
        let path = self.root.join(key);
        match fs::read(&path).await {
            Ok(bytes) => Ok(bytes),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                Err(ObjectStoreError::NotFound(key.into()))
            }
            Err(e) => Err(e.into()),
        }
    }

    async fn exists(&self, key: &str) -> Result<bool> {
        Ok(self.root.join(key).exists())
    }

    async fn list_content_keys(&self) -> Result<Vec<String>> {
        let sha_root = self.root.join("sha256");
        if !sha_root.exists() {
            return Ok(Vec::new());
        }
        let mut keys = Vec::new();
        let mut prefixes = fs::read_dir(&sha_root).await?;
        while let Some(prefix_entry) = prefixes.next_entry().await? {
            if !prefix_entry.file_type().await?.is_dir() {
                continue;
            }
            let prefix_name = prefix_entry.file_name();
            let prefix_name = prefix_name.to_string_lossy();
            let mut files = fs::read_dir(prefix_entry.path()).await?;
            while let Some(file_entry) = files.next_entry().await? {
                if !file_entry.file_type().await?.is_file() {
                    continue;
                }
                let name = file_entry.file_name();
                keys.push(format!("sha256/{prefix_name}/{}", name.to_string_lossy()));
            }
        }
        Ok(keys)
    }
}

/// S3-compatible store (MinIO, AWS, …) via the `object_store` crate.
#[derive(Debug, Clone)]
pub struct S3ObjectStore {
    inner: Arc<dyn ObjectStore>,
}

impl S3ObjectStore {
    pub fn from_env(endpoint: &str) -> Result<Self> {
        let bucket = std::env::var("KSEFOLIO_S3_BUCKET").unwrap_or_else(|_| "ksefolio".into());
        let access_key = std::env::var("KSEFOLIO_S3_ACCESS_KEY").map_err(|_| {
            ObjectStoreError::Config(
                "KSEFOLIO_S3_ACCESS_KEY is required when S3 endpoint is set".into(),
            )
        })?;
        let secret_key = std::env::var("KSEFOLIO_S3_SECRET_KEY").map_err(|_| {
            ObjectStoreError::Config(
                "KSEFOLIO_S3_SECRET_KEY is required when S3 endpoint is set".into(),
            )
        })?;
        let region = std::env::var("KSEFOLIO_S3_REGION").unwrap_or_else(|_| "us-east-1".into());
        let path_style = std::env::var("KSEFOLIO_S3_PATH_STYLE")
            .map(|v| matches!(v.to_ascii_lowercase().as_str(), "1" | "true" | "yes"))
            .unwrap_or(true);
        let allow_http = endpoint.starts_with("http://");

        let store = AmazonS3Builder::new()
            .with_endpoint(endpoint)
            .with_bucket_name(bucket)
            .with_access_key_id(access_key)
            .with_secret_access_key(secret_key)
            .with_region(region)
            .with_virtual_hosted_style_request(!path_style)
            .with_allow_http(allow_http)
            .build()
            .map_err(|e| ObjectStoreError::S3(e.to_string()))?;

        Ok(Self {
            inner: Arc::new(store),
        })
    }
}

#[async_trait]
impl ImmutableObjectStore for S3ObjectStore {
    async fn put_bytes(&self, content_type: &str, bytes: &[u8]) -> Result<ObjectRef> {
        let digest = digest_hex(bytes);
        let key = content_key(&digest);
        let location = ObjectPath::from(key.as_str());

        match self.inner.head(&location).await {
            Ok(meta) => {
                if meta.size != bytes.len() as u64 {
                    return Err(ObjectStoreError::ChecksumMismatch);
                }
                let existing = self
                    .inner
                    .get(&location)
                    .await
                    .map_err(|e| ObjectStoreError::S3(e.to_string()))?
                    .bytes()
                    .await
                    .map_err(|e| ObjectStoreError::S3(e.to_string()))?;
                if digest_hex(&existing) != digest {
                    return Err(ObjectStoreError::ChecksumMismatch);
                }
                return Ok(ObjectRef {
                    sha256: digest,
                    key,
                    byte_length: bytes.len() as u64,
                    content_type: content_type.into(),
                });
            }
            Err(object_store::Error::NotFound { .. }) => {}
            Err(e) => return Err(ObjectStoreError::S3(e.to_string())),
        }

        self.inner
            .put(&location, PutPayload::from(bytes.to_vec()))
            .await
            .map_err(|e| ObjectStoreError::S3(e.to_string()))?;

        let written = self
            .inner
            .get(&location)
            .await
            .map_err(|e| ObjectStoreError::S3(e.to_string()))?
            .bytes()
            .await
            .map_err(|e| ObjectStoreError::S3(e.to_string()))?;
        if written.len() != bytes.len() || digest_hex(&written) != digest {
            return Err(ObjectStoreError::ChecksumMismatch);
        }

        Ok(ObjectRef {
            sha256: digest,
            key,
            byte_length: bytes.len() as u64,
            content_type: content_type.into(),
        })
    }

    async fn get_bytes(&self, key: &str) -> Result<Vec<u8>> {
        let location = ObjectPath::from(key);
        match self.inner.get(&location).await {
            Ok(r) => Ok(r
                .bytes()
                .await
                .map_err(|e| ObjectStoreError::S3(e.to_string()))?
                .to_vec()),
            Err(object_store::Error::NotFound { .. }) => {
                Err(ObjectStoreError::NotFound(key.into()))
            }
            Err(e) => Err(ObjectStoreError::S3(e.to_string())),
        }
    }

    async fn exists(&self, key: &str) -> Result<bool> {
        let location = ObjectPath::from(key);
        match self.inner.head(&location).await {
            Ok(_) => Ok(true),
            Err(object_store::Error::NotFound { .. }) => Ok(false),
            Err(e) => Err(ObjectStoreError::S3(e.to_string())),
        }
    }

    async fn list_content_keys(&self) -> Result<Vec<String>> {
        let prefix = ObjectPath::from("sha256");
        let mut stream = self.inner.list(Some(&prefix));
        let mut keys = Vec::new();
        while let Some(meta) = stream
            .try_next()
            .await
            .map_err(|e| ObjectStoreError::S3(e.to_string()))?
        {
            let key = meta.location.to_string();
            if key.starts_with("sha256/") && !key.contains(".partial") {
                keys.push(key);
            }
        }
        Ok(keys)
    }
}

/// Local FS root when S3 is not configured.
pub fn filesystem_root_from_env() -> PathBuf {
    std::env::var("KSEFOLIO_OBJECT_STORE")
        .map(PathBuf::from)
        .unwrap_or_else(|_| std::env::temp_dir().join("ksefolio-objects"))
}

/// Pick S3 when `KSEFOLIO_S3_ENDPOINT` is set; otherwise local FS (`KSEFOLIO_OBJECT_STORE`).
pub fn open_from_env() -> Result<Arc<dyn ImmutableObjectStore>> {
    match std::env::var("KSEFOLIO_S3_ENDPOINT") {
        Ok(endpoint) if !endpoint.trim().is_empty() => {
            Ok(Arc::new(S3ObjectStore::from_env(endpoint.trim())?))
        }
        _ => Ok(Arc::new(LocalFilesystemStore::new(
            filesystem_root_from_env(),
        ))),
    }
}

/// Reachability probe for doctor / readiness. Never returns endpoints, keys, or paths.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ObjectStoreProbe {
    /// `"filesystem"` or `"s3"`.
    pub kind: &'static str,
    pub reachable: bool,
}

/// Probe the configured object store without exposing secrets or URLs.
pub async fn probe_from_env() -> ObjectStoreProbe {
    match std::env::var("KSEFOLIO_S3_ENDPOINT") {
        Ok(endpoint) if !endpoint.trim().is_empty() => {
            match S3ObjectStore::from_env(endpoint.trim()) {
                Ok(store) => {
                    // Missing key is fine; network/auth errors mean unreachable.
                    let reachable = store
                        .exists("sha256/00/ksefolio-health-probe")
                        .await
                        .is_ok();
                    ObjectStoreProbe {
                        kind: "s3",
                        reachable,
                    }
                }
                Err(_) => ObjectStoreProbe {
                    kind: "s3",
                    reachable: false,
                },
            }
        }
        _ => {
            let root = filesystem_root_from_env();
            let reachable = fs::create_dir_all(&root).await.is_ok();
            ObjectStoreProbe {
                kind: "filesystem",
                reachable,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn the_same_bytes_produce_the_same_immutable_reference() {
        let dir = std::env::temp_dir().join(format!("ksef-obj-{}", uuid::Uuid::new_v4()));
        let store = LocalFilesystemStore::new(&dir);
        let first = store
            .put_bytes("application/xml", b"<Invoice/>")
            .await
            .unwrap();
        let second = store
            .put_bytes("application/xml", b"<Invoice/>")
            .await
            .unwrap();
        assert_eq!(first.sha256, second.sha256);
        assert_eq!(first.key, second.key);
        assert_eq!(
            first.key,
            format!("sha256/{}/{}", &first.sha256[..2], first.sha256)
        );
        let loaded = store.get_bytes(&first.key).await.unwrap();
        assert_eq!(loaded, b"<Invoice/>");
        assert!(store.exists(&first.key).await.unwrap());
        let _ = fs::remove_dir_all(&dir).await;
    }

    #[tokio::test]
    async fn open_from_env_defaults_to_filesystem() {
        // Ensure S3 is not selected in unit tests.
        std::env::remove_var("KSEFOLIO_S3_ENDPOINT");
        let store = open_from_env().unwrap();
        let put = store.put_bytes("text/plain", b"fs-default").await.unwrap();
        assert_eq!(store.get_bytes(&put.key).await.unwrap(), b"fs-default");
    }

    /// Optional live MinIO/S3 check. Set `KSEFOLIO_S3_*` and run with `--ignored`.
    #[tokio::test]
    #[ignore = "requires live S3-compatible endpoint"]
    async fn s3_put_get_roundtrip_when_configured() {
        let endpoint = std::env::var("KSEFOLIO_S3_ENDPOINT").expect("KSEFOLIO_S3_ENDPOINT");
        let store = S3ObjectStore::from_env(&endpoint).unwrap();
        let put = store
            .put_bytes("application/octet-stream", b"s3-roundtrip")
            .await
            .unwrap();
        assert!(store.exists(&put.key).await.unwrap());
        assert_eq!(store.get_bytes(&put.key).await.unwrap(), b"s3-roundtrip");
        let again = store
            .put_bytes("application/octet-stream", b"s3-roundtrip")
            .await
            .unwrap();
        assert_eq!(put.key, again.key);
    }
}
