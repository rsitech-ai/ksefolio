use async_trait::async_trait;
use chrono::{Duration, Utc};
use ksefolio_domain::Role;
use ksefolio_ksef_client::{HttpRequest, HttpResponse, HttpTransport, KsefEnvironment, KsefError};
use ksefolio_ksef_sync::{
    process_package, LiveExportCycleResult, PackageFormat, PackageHwmStatus, ProcessOutcome,
    SubjectRole,
};
use ksefolio_ksef_xades::{EphemeralRsaSigningProvider, KeyRef};
use ksefolio_persistence::{
    credentials::NewKsefCredential, sync_runs::LiveSyncDeps, sync_runs::LiveSyncOutcome, Db,
};
use rust_decimal::Decimal;
use std::io::{Cursor, Write};
use std::sync::{Arc, Mutex};
use uuid::Uuid;
use zip::write::SimpleFileOptions;
use zip::ZipWriter;

const VALID_INVOICE_XML: &[u8] = include_bytes!("../../../tests/fixtures/fa3/basic.xml");

fn test_database_url() -> String {
    std::env::var("KSEFOLIO_TEST_DATABASE_URL")
        .or_else(|_| std::env::var("KSEFOLIO_DATABASE_URL"))
        .or_else(|_| std::env::var("DATABASE_URL"))
        .expect("set an explicit isolated test database URL")
}
static DB_LOCK: std::sync::OnceLock<tokio::sync::Mutex<()>> = std::sync::OnceLock::new();
async fn fresh_db() -> (Db, tokio::sync::MutexGuard<'static, ()>) {
    let guard = DB_LOCK
        .get_or_init(|| tokio::sync::Mutex::new(()))
        .lock()
        .await;
    std::env::remove_var("KSEFOLIO_S3_ENDPOINT");
    std::env::remove_var("KSEFOLIO_KSEF_ENV");
    let db = Db::connect(&test_database_url())
        .await
        .expect("connect isolated test database");
    let database_name: String = sqlx::query_scalar("select current_database()")
        .fetch_one(db.pool())
        .await
        .unwrap();
    assert!(
        database_name.ends_with("_test"),
        "refusing destructive reset of non-test database {database_name}"
    );
    sqlx::raw_sql("drop schema public cascade; create schema public")
        .execute(db.pool())
        .await
        .unwrap();
    db.migrate().await.unwrap();
    (db, guard)
}
struct MockTransport {
    responses: Arc<Mutex<Vec<HttpResponse>>>,
}
#[async_trait]
impl HttpTransport for MockTransport {
    async fn send(&self, _request: HttpRequest) -> Result<HttpResponse, KsefError> {
        let mut g = self.responses.lock().unwrap();
        if g.is_empty() {
            return Err(KsefError::Internal("network failure".into()));
        }
        Ok(g.remove(0))
    }
}
fn json(status: u16, body: &str) -> HttpResponse {
    HttpResponse {
        status,
        headers: vec![],
        body: body.as_bytes().to_vec(),
    }
}

fn package_with(metadata: &[u8], entries: &[(&str, &[u8])]) -> Vec<u8> {
    let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
    let options = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
    writer.start_file("_metadata.json", options).unwrap();
    writer.write_all(metadata).unwrap();
    for (name, bytes) in entries {
        writer.start_file(*name, options).unwrap();
        writer.write_all(bytes).unwrap();
    }
    writer.finish().unwrap().into_inner()
}

fn valid_package() -> Vec<u8> {
    package_with(
        br#"{"invoices":[{"ksef_number":"5555555555-20260701-18446744073709551615-00","xml_path":"invoice.xml"}]}"#,
        &[("invoice.xml", VALID_INVOICE_XML)],
    )
}

fn processed_cycle(package: &[u8]) -> LiveExportCycleResult {
    let status = PackageHwmStatus {
        is_truncated: false,
        last_permanent_storage_date: None,
        permanent_storage_hwm_date: Some("2026-07-21T10:15:00Z".parse().unwrap()),
    };
    let ProcessOutcome::Processed(package) = process_package(package, PackageFormat::Zip, &status)
    else {
        panic!("fixture package must pass archive validation");
    };
    LiveExportCycleResult {
        export_reference: "exp-db-1".into(),
        next_hwm: package.next_hwm,
        package,
        package_format: PackageFormat::Zip,
    }
}
async fn seed_org(db: &Db) -> Uuid {
    let org = db
        .create_organization("Sync Org", Some("5260250274"))
        .await
        .unwrap();
    let owner = db.create_user("sync-owner", "Owner").await.unwrap();
    db.add_member(org, owner, Role::Owner).await.unwrap();
    org
}

#[tokio::test]
async fn no_credentials_or_env_skips_honestly() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let outcome = ksefolio_persistence::sync_runs::try_execute_live_ksef_sync(&db, org)
        .await
        .unwrap();
    assert_eq!(
        outcome,
        LiveSyncOutcome::Skipped {
            reason: ksefolio_persistence::sync_runs::skip_reason::NO_CREDENTIALS
        }
    );
}

#[tokio::test]
async fn processed_cycle_upserts_invoice_and_advances_checkpoint() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let package = valid_package();
    let outcome = db
        .persist_live_export_cycle(org, SubjectRole::Buyer, &processed_cycle(&package))
        .await
        .unwrap();
    match outcome {
        LiveSyncOutcome::Completed {
            hwm_after,
            error_quarantine_count,
        } => {
            assert_eq!(error_quarantine_count, 0);
            assert_eq!(hwm_after.unwrap().to_rfc3339(), "2026-07-21T10:15:00+00:00");
        }
        other => panic!("unexpected {other:?}"),
    }
    assert_eq!(
        db.load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
            .await
            .unwrap()
            .unwrap()
            .to_rfc3339(),
        "2026-07-21T10:15:00+00:00"
    );
    let page = db.list_invoices(org, None, 10, None).await.unwrap();
    assert_eq!(page.invoices.len(), 1);
    assert_eq!(page.invoices[0]["invoiceNumber"], "FV/SYNTHETIC/0001");
    assert_eq!(page.invoices[0]["counterpartyNIP"], "1111111111");
}

#[tokio::test]
async fn mock_failure_does_not_advance_hwm() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = KeyRef(provider.key_ref().0.clone());
    let transport = Arc::new(MockTransport {
        responses: Arc::new(Mutex::new(vec![])),
    });
    let outcome = db
        .execute_live_ksef_sync_with(
            org,
            LiveSyncDeps {
                transport,
                signing: Arc::new(provider),
                key_ref,
                nip: "5260250274".into(),
                env: KsefEnvironment::Test,
                subject_role: SubjectRole::Buyer,
            },
        )
        .await
        .unwrap();
    assert!(matches!(outcome, LiveSyncOutcome::Failed { .. }));
    assert!(db
        .load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
        .await
        .unwrap()
        .is_none());
    assert!(db
        .list_invoices(org, None, 10, None)
        .await
        .unwrap()
        .invoices
        .is_empty());
}

#[tokio::test]
async fn resync_preserves_settlement_derived_open_amount_and_payment_state() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;

    for attempt in 0..2 {
        let package = valid_package();
        let outcome = db
            .persist_live_export_cycle(org, SubjectRole::Buyer, &processed_cycle(&package))
            .await
            .unwrap();
        assert!(matches!(outcome, LiveSyncOutcome::Completed { .. }));

        if attempt == 0 {
            let mut tx = db.org_tx(org).await.unwrap();
            sqlx::query(
                "update invoices
                    set open_amount = 40.00, payment_state = 'partiallyPaid'
                  where organization_id = $1",
            )
            .bind(org)
            .execute(&mut *tx)
            .await
            .unwrap();
            tx.commit().await.unwrap();
        }
    }

    let mut tx = db.org_tx(org).await.unwrap();
    let (open_amount, payment_state): (Decimal, String) = sqlx::query_as(
        "select open_amount, payment_state
           from invoices
          where organization_id = $1",
    )
    .bind(org)
    .fetch_one(&mut *tx)
    .await
    .unwrap();
    tx.commit().await.unwrap();
    assert_eq!(open_amount, Decimal::new(4000, 2));
    assert_eq!(payment_state, "partiallyPaid");
}

#[tokio::test]
async fn mixed_valid_and_invalid_entries_retain_checkpoint_for_retry() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let package = package_with(
        br#"{"invoices":[{"ksef_number":"K-VALID","xml_path":"valid.xml"},{"ksef_number":"K-INVALID","xml_path":"invalid.xml"}]}"#,
        &[
            ("valid.xml", VALID_INVOICE_XML),
            ("invalid.xml", b"<not-an-fa3-invoice/>"),
        ],
    );
    let outcome = db
        .persist_live_export_cycle(org, SubjectRole::Buyer, &processed_cycle(&package))
        .await
        .unwrap();

    assert!(matches!(
        outcome,
        LiveSyncOutcome::Failed {
            error_quarantine_count: 1,
            ..
        }
    ));
    assert!(db
        .load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
        .await
        .unwrap()
        .is_none());
    assert_eq!(
        db.list_invoices(org, None, 10, None)
            .await
            .unwrap()
            .invoices
            .len(),
        1
    );
}

#[tokio::test]
async fn disabled_live_export_fails_without_advancing_checkpoint() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = provider.key_ref().clone();
    let transport = Arc::new(MockTransport {
        responses: Arc::new(Mutex::new(vec![])),
    });

    let outcome = db
        .execute_live_ksef_sync_with(
            org,
            LiveSyncDeps {
                transport,
                signing: Arc::new(provider),
                key_ref,
                nip: "5260250274".into(),
                env: KsefEnvironment::Test,
                subject_role: SubjectRole::Buyer,
            },
        )
        .await
        .unwrap();

    assert!(matches!(
        outcome,
        LiveSyncOutcome::Failed {
            error_quarantine_count: 0,
            ..
        }
    ));
    assert!(db
        .load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
        .await
        .unwrap()
        .is_none());
}

#[tokio::test]
async fn failed_live_sync_remains_retryable_by_the_durable_job() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = provider.key_ref().clone();
    let fp = hex::encode(provider.certificate_digest_sha256());
    db.create_ksef_credential(
        org,
        NewKsefCredential {
            certificate_serial: "SER-RETRY".into(),
            certificate_fingerprint: fp,
            subject: "CN=Retry".into(),
            valid_from: Utc::now() - Duration::days(1),
            valid_until: Utc::now() + Duration::days(365),
            provider_kind: "memory_test".into(),
            provider_key_reference: key_ref.0,
        },
    )
    .await
    .unwrap();
    std::env::set_var("KSEFOLIO_KSEF_ENV", "test");

    let (_, body) = db
        .enqueue_sync_run(org, "retryable-live-sync", None)
        .await
        .unwrap();
    let payload = serde_json::json!({
        "organizationId": org.to_string(),
        "syncRunId": body["id"].as_str().unwrap(),
    });

    let first = db.handle_ksef_sync(&payload).await;
    let second = db.handle_ksef_sync(&payload).await;
    std::env::remove_var("KSEFOLIO_KSEF_ENV");

    assert!(first.is_err(), "failed outcome must fail the durable job");
    assert!(
        second.is_err(),
        "the same durable job must be able to retry"
    );
    let run = db
        .get_sync_run(org, Uuid::parse_str(body["id"].as_str().unwrap()).unwrap())
        .await
        .unwrap();
    assert_eq!(run["status"], "failed");
}

#[tokio::test]
async fn non_buyer_live_sync_fails_closed_before_transport_or_checkpoint_progress() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = provider.key_ref().clone();
    let responses = Arc::new(Mutex::new(vec![json(599, "must remain unused")]));
    let transport = Arc::new(MockTransport {
        responses: Arc::clone(&responses),
    });

    let outcome = db
        .execute_live_ksef_sync_with(
            org,
            LiveSyncDeps {
                transport,
                signing: Arc::new(provider),
                key_ref,
                nip: "5260250274".into(),
                env: KsefEnvironment::Test,
                subject_role: SubjectRole::Seller,
            },
        )
        .await
        .unwrap();

    assert!(matches!(
        outcome,
        LiveSyncOutcome::Failed {
            ref error_safe,
            error_quarantine_count: 0,
        } if error_safe.contains("buyer-only")
    ));
    assert_eq!(
        responses.lock().unwrap().len(),
        1,
        "unsupported roles must fail before external I/O"
    );
    assert!(db
        .load_sync_checkpoint_hwm(org, SubjectRole::Seller)
        .await
        .unwrap()
        .is_none());
    assert!(db
        .load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
        .await
        .unwrap()
        .is_none());
}

#[tokio::test]
async fn different_jobs_for_one_org_cannot_overlap_and_lock_releases_after_failure() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let (_, first_run) = db.enqueue_sync_run(org, "sync-lock-a", None).await.unwrap();
    let (_, second_run) = db.enqueue_sync_run(org, "sync-lock-b", None).await.unwrap();
    assert_ne!(first_run["id"], second_run["id"]);

    let initial_hwm = "2026-07-20T10:15:00Z".parse().unwrap();
    db.upsert_sync_checkpoint(org, SubjectRole::Buyer, initial_hwm, "before-lock")
        .await
        .unwrap();

    let first_guard = db
        .try_acquire_live_sync_exclusion(org)
        .await
        .unwrap()
        .expect("first job acquires organization lock");

    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = provider.key_ref().clone();
    let contender = db
        .execute_live_ksef_sync_with(
            org,
            LiveSyncDeps {
                transport: Arc::new(MockTransport {
                    responses: Arc::new(Mutex::new(vec![json(599, "must remain unused")])),
                }),
                signing: Arc::new(provider),
                key_ref,
                nip: "5260250274".into(),
                env: KsefEnvironment::Test,
                subject_role: SubjectRole::Buyer,
            },
        )
        .await
        .unwrap();
    assert!(matches!(
        contender,
        LiveSyncOutcome::Failed {
            ref error_safe,
            error_quarantine_count: 0,
        } if error_safe.contains("already in progress")
    ));
    assert_eq!(
        db.load_sync_checkpoint_hwm(org, SubjectRole::Buyer)
            .await
            .unwrap(),
        Some(initial_hwm)
    );

    first_guard.release().await.unwrap();

    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let key_ref = provider.key_ref().clone();
    let failed = db
        .execute_live_ksef_sync_with(
            org,
            LiveSyncDeps {
                transport: Arc::new(MockTransport {
                    responses: Arc::new(Mutex::new(vec![])),
                }),
                signing: Arc::new(provider),
                key_ref,
                nip: "5260250274".into(),
                env: KsefEnvironment::Test,
                subject_role: SubjectRole::Buyer,
            },
        )
        .await
        .unwrap();
    assert!(matches!(
        failed,
        LiveSyncOutcome::Failed {
            ref error_safe,
            ..
        } if !error_safe.contains("already in progress")
    ));

    let after_failure = db
        .try_acquire_live_sync_exclusion(org)
        .await
        .unwrap()
        .expect("failed run releases organization lock");
    after_failure.release().await.unwrap();
}

#[tokio::test]
async fn dropped_exclusion_releases_lock_for_cancellation_safety() {
    let (db, _g) = fresh_db().await;
    let org = seed_org(&db).await;
    let cancelled_guard = db
        .try_acquire_live_sync_exclusion(org)
        .await
        .unwrap()
        .expect("initial lock");

    drop(cancelled_guard);

    let reacquired = tokio::time::timeout(std::time::Duration::from_secs(2), async {
        loop {
            if let Some(guard) = db.try_acquire_live_sync_exclusion(org).await.unwrap() {
                break guard;
            }
            tokio::task::yield_now().await;
        }
    })
    .await
    .expect("dropped transaction releases advisory lock");
    reacquired.release().await.unwrap();
}
