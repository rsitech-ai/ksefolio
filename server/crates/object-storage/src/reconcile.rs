//! Cross-check content-addressed store keys against `raw_documents` references.
//!
//! Report-only: never deletes objects (especially never deletes referenced ones).

use std::collections::HashSet;

use serde::Serialize;

use crate::{ImmutableObjectStore, Result};

/// Counts from comparing object-store keys to DB references.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ObjectStoreReconcileReport {
    /// Keys present in the store but not referenced by any `raw_documents` row.
    pub orphans: u64,
    /// `raw_documents.object_key` values with no matching store object.
    pub missing: u64,
    /// Total content keys listed from the store (`sha256/...`, excluding `tmp/`).
    pub store_objects: u64,
    /// Distinct object keys referenced by `raw_documents`.
    pub referenced_objects: u64,
}

/// Diff store inventory against referenced keys. Pure; no I/O and no deletes.
pub fn reconcile_keys(
    store_keys: impl IntoIterator<Item = impl AsRef<str>>,
    referenced_keys: impl IntoIterator<Item = impl AsRef<str>>,
) -> ObjectStoreReconcileReport {
    let store: HashSet<String> = store_keys
        .into_iter()
        .map(|k| k.as_ref().to_owned())
        .collect();
    let referenced: HashSet<String> = referenced_keys
        .into_iter()
        .map(|k| k.as_ref().to_owned())
        .collect();
    let orphans = store.difference(&referenced).count() as u64;
    let missing = referenced.difference(&store).count() as u64;
    ObjectStoreReconcileReport {
        orphans,
        missing,
        store_objects: store.len() as u64,
        referenced_objects: referenced.len() as u64,
    }
}

/// List store content keys and diff against `referenced_keys`.
///
/// ponytail: full inventory scan. Ceiling: large buckets; upgrade: prefix
/// pagination + incremental watermark.
pub async fn reconcile_store(
    store: &dyn ImmutableObjectStore,
    referenced_keys: &[String],
) -> Result<ObjectStoreReconcileReport> {
    let store_keys = store.list_content_keys().await?;
    Ok(reconcile_keys(store_keys, referenced_keys))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::LocalFilesystemStore;
    use tokio::fs;

    #[test]
    fn reconcile_keys_counts_orphans_and_missing() {
        let report = reconcile_keys(
            ["sha256/aa/aaa", "sha256/bb/bbb", "sha256/cc/ccc"],
            ["sha256/aa/aaa", "sha256/dd/ddd"],
        );
        assert_eq!(report.store_objects, 3);
        assert_eq!(report.referenced_objects, 2);
        assert_eq!(report.orphans, 2);
        assert_eq!(report.missing, 1);
    }

    #[tokio::test]
    async fn fs_store_reconcile_detects_orphan_and_missing() {
        let dir = std::env::temp_dir().join(format!("ksef-reconcile-{}", uuid::Uuid::new_v4()));
        let store = LocalFilesystemStore::new(&dir);

        let kept = store
            .put_bytes("text/plain", b"referenced-bytes")
            .await
            .unwrap();
        let orphan = store
            .put_bytes("text/plain", b"orphan-bytes")
            .await
            .unwrap();

        let missing_key =
            "sha256/ff/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff";
        let report = reconcile_store(&store, &[kept.key.clone(), missing_key.to_string()])
            .await
            .unwrap();

        assert_eq!(report.store_objects, 2);
        assert_eq!(report.referenced_objects, 2);
        assert_eq!(report.orphans, 1);
        assert_eq!(report.missing, 1);
        assert!(store.exists(&orphan.key).await.unwrap());

        let _ = fs::remove_dir_all(&dir).await;
    }
}
