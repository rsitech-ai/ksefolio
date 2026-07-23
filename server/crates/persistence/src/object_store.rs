//! Object-store ↔ `raw_documents` consistency (report-only).

use ksefolio_object_storage::{reconcile_store, ObjectStoreReconcileReport};
use uuid::Uuid;

use crate::{Db, Result};

impl Db {
    /// All `raw_documents.object_key` values across organizations.
    ///
    /// ponytail: O(orgs) via per-tenant RLS transactions. Ceiling: large org
    /// counts; upgrade: BYPASSRLS doctor role or security-definer aggregate.
    pub async fn list_raw_document_object_keys(&self) -> Result<Vec<String>> {
        let org_ids: Vec<Uuid> = sqlx::query_scalar("select id from organizations order by id")
            .fetch_all(&self.pool)
            .await?;
        let mut keys = Vec::new();
        for organization_id in org_ids {
            let mut tx = self.org_tx(organization_id).await?;
            let rows: Vec<String> = sqlx::query_scalar(
                "select object_key from raw_documents where organization_id = $1",
            )
            .bind(organization_id)
            .fetch_all(&mut *tx)
            .await?;
            keys.extend(rows);
            tx.commit().await?;
        }
        Ok(keys)
    }

    /// Compare object-store inventory to `raw_documents` references.
    ///
    /// Log/metric only — never deletes store objects (including orphans).
    pub async fn reconcile_object_store(&self) -> Result<ObjectStoreReconcileReport> {
        let store = self.object_store()?;
        let referenced = self.list_raw_document_object_keys().await?;
        let report = reconcile_store(store.as_ref(), &referenced)
            .await
            .map_err(|e| crate::PersistenceError::InvalidRequest(e.to_string()))?;
        tracing::info!(
            orphans = report.orphans,
            missing = report.missing,
            store_objects = report.store_objects,
            referenced_objects = report.referenced_objects,
            "object store reconcile complete"
        );
        if report.missing > 0 {
            tracing::warn!(
                missing = report.missing,
                "raw_documents reference missing object-store keys"
            );
        }
        if report.orphans > 0 {
            tracing::warn!(
                orphans = report.orphans,
                "unreferenced object-store keys (not deleted)"
            );
        }
        Ok(report)
    }
}
