//! Live KSeF sync wiring: credentials + transport + export cycle + upsert/HWM.

use chrono::{DateTime, NaiveDate, Utc};
use ksefolio_domain::{Direction, PaymentState};
use ksefolio_invoice_parser::{parse_fa3, ParseLimits};
use ksefolio_ksef_client::{HttpTransport, KsefEnvironment, KsefError, ReqwestTransport};
use ksefolio_ksef_sync::{execute_export_cycle, LiveExportCycleResult, LiveSyncError, SubjectRole};
use ksefolio_ksef_xades::{
    AuthRequestBuilder, ContextIdentifier, KeyRef, LocalEncryptedKeyProvider, SigningProvider,
    XadesBesSigner, XadesSigner,
};
use serde_json::{json, Value};
use sqlx::{Postgres, Transaction};
use std::sync::Arc;
use uuid::Uuid;

use crate::invoices::NewInvoice;
use crate::sync_runs::{skip_reason, LiveSyncDeps, LiveSyncOutcome};
use crate::{Db, PersistenceError, Result};

const LIVE_SYNC_LOCK_NAMESPACE: i64 = 0x4b53_4546_4c49_5645;

pub struct LiveSyncExclusion<'a> {
    transaction: Transaction<'a, Postgres>,
}

impl LiveSyncExclusion<'_> {
    pub async fn release(self) -> Result<()> {
        self.transaction.rollback().await?;
        Ok(())
    }
}

fn live_sync_lock_key(organization_id: Uuid) -> i64 {
    let bytes = organization_id.as_bytes();
    let high = i64::from_be_bytes(bytes[..8].try_into().expect("UUID high half"));
    let low = i64::from_be_bytes(bytes[8..].try_into().expect("UUID low half"));
    high ^ low ^ LIVE_SYNC_LOCK_NAMESPACE
}

fn valid_nip(value: String) -> Option<String> {
    (value.len() == 10 && value.chars().all(|c| c.is_ascii_digit())).then_some(value)
}

fn select_context_nip(
    env: KsefEnvironment,
    organization_nip: Option<String>,
    test_override: Option<String>,
) -> Option<String> {
    match (env, test_override) {
        (KsefEnvironment::Test, Some(override_nip)) => valid_nip(override_nip),
        (KsefEnvironment::Test, None) => organization_nip.and_then(valid_nip),
        (KsefEnvironment::Demo | KsefEnvironment::Production, _) => {
            organization_nip.and_then(valid_nip)
        }
    }
}

pub async fn try_execute_live_ksef_sync(db: &Db, organization_id: Uuid) -> Result<LiveSyncOutcome> {
    let Some(env) = KsefEnvironment::from_env() else {
        return Ok(LiveSyncOutcome::Skipped {
            reason: skip_reason::NO_CREDENTIALS,
        });
    };
    if !db.has_active_ksef_credentials(organization_id).await? {
        return Ok(LiveSyncOutcome::Skipped {
            reason: skip_reason::NO_CREDENTIALS,
        });
    }
    let cred = db
        .active_ksef_credential(organization_id)
        .await?
        .ok_or(PersistenceError::NotFound)?;
    let organization_nip = db.organization_nip(organization_id).await?;
    let test_override = std::env::var("KSEFOLIO_KSEF_TEST_NIP").ok();
    let nip = select_context_nip(env, organization_nip, test_override);
    let Some(nip) = nip else {
        return Ok(LiveSyncOutcome::Failed {
            error_safe: "organization NIP missing or invalid".into(),
            error_quarantine_count: 0,
        });
    };

    let provider_kind = cred
        .get("providerKind")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let key_ref = KeyRef(
        cred.get("providerKeyReference")
            .and_then(|v| v.as_str())
            .unwrap_or("local-encrypted")
            .to_string(),
    );

    match provider_kind {
        "local_encrypted" => {
            let provider = match LocalEncryptedKeyProvider::from_env() {
                Ok(p) => Arc::new(p) as Arc<dyn SigningProvider>,
                Err(e) => {
                    return Ok(LiveSyncOutcome::Failed {
                        error_safe: format!("signing provider unavailable: {e}"),
                        error_quarantine_count: 0,
                    });
                }
            };
            let transport = match ReqwestTransport::new() {
                Ok(t) => Arc::new(t) as Arc<dyn HttpTransport>,
                Err(e) => {
                    return Ok(LiveSyncOutcome::Failed {
                        error_safe: format!("http transport unavailable: {e}"),
                        error_quarantine_count: 0,
                    });
                }
            };
            db.execute_live_ksef_sync_with(
                organization_id,
                LiveSyncDeps {
                    transport,
                    signing: provider,
                    key_ref,
                    nip,
                    env,
                    subject_role: SubjectRole::Buyer,
                },
            )
            .await
        }
        other => Ok(LiveSyncOutcome::Failed {
            error_safe: format!("unsupported providerKind for live sync: {other}"),
            error_quarantine_count: 0,
        }),
    }
}

impl Db {
    /// Acquire a transaction-scoped PostgreSQL advisory lock for one
    /// organization's complete live-sync critical section.
    ///
    /// Explicit release rolls back the otherwise empty lock transaction.
    /// Cancellation drops the transaction, which schedules rollback and
    /// releases the advisory lock before the connection can be reused.
    pub async fn try_acquire_live_sync_exclusion(
        &self,
        organization_id: Uuid,
    ) -> Result<Option<LiveSyncExclusion<'_>>> {
        let mut transaction = self.pool().begin().await?;
        let acquired: bool = sqlx::query_scalar("select pg_try_advisory_xact_lock($1)")
            .bind(live_sync_lock_key(organization_id))
            .fetch_one(&mut *transaction)
            .await?;
        if !acquired {
            transaction.rollback().await?;
            return Ok(None);
        }
        Ok(Some(LiveSyncExclusion { transaction }))
    }

    pub async fn active_ksef_credential(&self, organization_id: Uuid) -> Result<Option<Value>> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            r#"
            select id, provider_kind, provider_key_reference, subject
              from ksef_credentials
             where organization_id = $1 and status = 'active'
             order by created_at desc, id desc
             limit 1
            "#,
        )
        .bind(organization_id)
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(row.map(|r| {
            use sqlx::Row;
            json!({
                "id": r.get::<Uuid, _>("id").to_string(),
                "providerKind": r.get::<String, _>("provider_kind"),
                "providerKeyReference": r.get::<String, _>("provider_key_reference"),
                "subject": r.get::<String, _>("subject"),
            })
        }))
    }

    pub async fn organization_nip(&self, organization_id: Uuid) -> Result<Option<String>> {
        let nip: Option<Option<String>> =
            sqlx::query_scalar("select nip from organizations where id = $1")
                .bind(organization_id)
                .fetch_optional(self.pool())
                .await?;
        Ok(nip.flatten())
    }

    pub async fn load_sync_checkpoint_hwm(
        &self,
        organization_id: Uuid,
        subject_role: SubjectRole,
    ) -> Result<Option<DateTime<Utc>>> {
        let mut tx = self.org_tx(organization_id).await?;
        let hwm: Option<Option<DateTime<Utc>>> = sqlx::query_scalar(
            r#"
            select permanent_storage_hwm from ksef_sync_checkpoints
             where organization_id = $1 and ksef_context_id = $1 and subject_role = $2
            "#,
        )
        .bind(organization_id)
        .bind(subject_role.as_str())
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(hwm.flatten())
    }

    pub async fn upsert_sync_checkpoint(
        &self,
        organization_id: Uuid,
        subject_role: SubjectRole,
        hwm: DateTime<Utc>,
        export_reference: &str,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        sqlx::query(
            r#"
            insert into ksef_sync_checkpoints
                (organization_id, ksef_context_id, subject_role,
                 permanent_storage_hwm, last_export_reference, updated_at)
            values ($1, $1, $2, $3, $4, now())
            on conflict (organization_id, ksef_context_id, subject_role) do update set
                permanent_storage_hwm = excluded.permanent_storage_hwm,
                last_export_reference = excluded.last_export_reference,
                updated_at = now()
            "#,
        )
        .bind(organization_id)
        .bind(subject_role.as_str())
        .bind(hwm)
        .bind(export_reference)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    pub async fn execute_live_ksef_sync_with(
        &self,
        organization_id: Uuid,
        deps: LiveSyncDeps,
    ) -> Result<LiveSyncOutcome> {
        let role = deps.subject_role;
        if role != SubjectRole::Buyer {
            return Ok(LiveSyncOutcome::Failed {
                error_safe:
                    "live KSeF sync is buyer-only until subject-role export filters are implemented"
                        .into(),
                error_quarantine_count: 0,
            });
        }
        let Some(exclusion) = self
            .try_acquire_live_sync_exclusion(organization_id)
            .await?
        else {
            return Ok(LiveSyncOutcome::Failed {
                error_safe: "live KSeF sync already in progress for organization".into(),
                error_quarantine_count: 0,
            });
        };

        let outcome = self
            .execute_live_ksef_sync_locked(organization_id, deps)
            .await;
        let release = exclusion.release().await;
        match (outcome, release) {
            (_, Err(release_error)) => Err(release_error),
            (outcome, Ok(())) => outcome,
        }
    }

    async fn execute_live_ksef_sync_locked(
        &self,
        organization_id: Uuid,
        deps: LiveSyncDeps,
    ) -> Result<LiveSyncOutcome> {
        let role = deps.subject_role;
        let hwm_from = self
            .load_sync_checkpoint_hwm(organization_id, role)
            .await?
            .unwrap_or_else(|| {
                DateTime::parse_from_rfc3339("2020-01-01T00:00:00Z")
                    .unwrap()
                    .with_timezone(&Utc)
            });

        let signing = Arc::clone(&deps.signing);
        let key_ref = deps.key_ref.clone();
        let nip = deps.nip.clone();
        let transport = Arc::clone(&deps.transport);

        let cycle = match execute_export_cycle(transport, deps.env, hwm_from, move |challenge| {
            let signing = Arc::clone(&signing);
            let key_ref = key_ref.clone();
            let nip = nip.clone();
            async move {
                let unsigned =
                    AuthRequestBuilder::new(challenge.challenge, ContextIdentifier::Nip(nip))
                        .build()
                        .map_err(|e| KsefError::Internal(e.to_string()))?;
                XadesBesSigner
                    .sign_auth_request(&unsigned, &key_ref, signing.as_ref())
                    .await
                    .map_err(|e| KsefError::Internal(e.to_string()))
            }
        })
        .await
        {
            Ok(cycle) => cycle,
            Err(LiveSyncError::Ksef(e)) => {
                return Ok(LiveSyncOutcome::Failed {
                    error_safe: format!("ksef transport: {e}"),
                    error_quarantine_count: 0,
                });
            }
            Err(LiveSyncError::Quarantined { .. }) => {
                return Ok(LiveSyncOutcome::Failed {
                    error_safe: "export package quarantined".into(),
                    error_quarantine_count: 1,
                });
            }
            Err(LiveSyncError::EmptyParts) => {
                return Ok(LiveSyncOutcome::Failed {
                    error_safe: "export returned no parts".into(),
                    error_quarantine_count: 0,
                });
            }
        };

        self.persist_live_export_cycle(organization_id, role, &cycle)
            .await
    }

    pub async fn persist_live_export_cycle(
        &self,
        organization_id: Uuid,
        subject_role: SubjectRole,
        cycle: &LiveExportCycleResult,
    ) -> Result<LiveSyncOutcome> {
        if subject_role != SubjectRole::Buyer {
            return Ok(LiveSyncOutcome::Failed {
                error_safe:
                    "live KSeF sync is buyer-only until subject-role export filters are implemented"
                        .into(),
                error_quarantine_count: 0,
            });
        }

        let mut quarantine = 0i32;
        for inv_ref in &cycle.package.metadata.invoices {
            let Some(entry) = cycle
                .package
                .entries
                .iter()
                .find(|e| e.name == inv_ref.xml_path)
            else {
                quarantine += 1;
                continue;
            };
            match parse_fa3(&entry.bytes, ParseLimits::production()) {
                Ok(parsed) => {
                    let issue_date = parsed
                        .invoice
                        .issue_date
                        .unwrap_or_else(|| NaiveDate::from_ymd_opt(1970, 1, 1).expect("epoch"));
                    let new_invoice = NewInvoice {
                        direction: Direction::Payable,
                        counterparty_name: parsed
                            .invoice
                            .seller_name
                            .clone()
                            .unwrap_or_else(|| "Unknown".into()),
                        counterparty_nip: Some(parsed.invoice.seller_nip.clone()),
                        invoice_number: parsed.invoice.number.clone(),
                        ksef_number: Some(inv_ref.ksef_number.clone()),
                        issue_date,
                        due_date: None,
                        sale_date: None,
                        currency: parsed.invoice.currency.as_str().to_string(),
                        gross_amount: parsed.invoice.gross.amount(),
                        vat_amount: Some(parsed.invoice.vat.amount()),
                        open_amount: parsed.invoice.gross.amount(),
                        payment_state: PaymentState::Unverified,
                        bank_accounts: vec![],
                    };
                    let invoice_id = self
                        .upsert_synced_invoice(organization_id, &new_invoice)
                        .await?;
                    // Link correction → original when the corrected document is
                    // already in the org. Misses resolve on a later sync.
                    for corrected in &parsed.invoice.corrects {
                        let target = if let Some(ksef) = corrected.ksef_number.as_deref() {
                            self.find_invoice_id_by_ksef_number(organization_id, ksef)
                                .await?
                        } else if let Some(number) = corrected.number.as_deref() {
                            self.find_invoice_id_by_number(organization_id, number)
                                .await?
                        } else {
                            None
                        };
                        if let Some(to_id) = target {
                            if to_id != invoice_id {
                                self.insert_invoice_relation(
                                    organization_id,
                                    invoice_id,
                                    to_id,
                                    "corrects",
                                )
                                .await?;
                            }
                        }
                    }
                }
                Err(_) => quarantine += 1,
            }
        }

        if quarantine > 0 {
            return Ok(LiveSyncOutcome::Failed {
                error_safe:
                    "export contains unresolved invoice entries; checkpoint retained for retry"
                        .into(),
                error_quarantine_count: quarantine,
            });
        }

        self.upsert_sync_checkpoint(
            organization_id,
            subject_role,
            cycle.next_hwm,
            &cycle.export_reference,
        )
        .await?;

        Ok(LiveSyncOutcome::Completed {
            hwm_after: Some(cycle.next_hwm),
            error_quarantine_count: quarantine,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_environment_prefers_explicit_safe_nip_override() {
        assert_eq!(
            select_context_nip(
                KsefEnvironment::Test,
                Some("5260250274".into()),
                Some("1111111111".into()),
            ),
            Some("1111111111".into())
        );
    }

    #[test]
    fn non_test_environment_ignores_test_nip_override() {
        assert_eq!(
            select_context_nip(
                KsefEnvironment::Production,
                Some("5260250274".into()),
                Some("1111111111".into()),
            ),
            Some("5260250274".into())
        );
    }
}
