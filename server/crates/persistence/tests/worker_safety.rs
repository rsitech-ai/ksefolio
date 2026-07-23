use ksefolio_domain::Role;
use ksefolio_job_runner::{JobState, JOB_RECONCILE_ORG};
use ksefolio_persistence::{
    jobs::max_attempts_for_job_kind,
    notifications::{self, NotificationDeliveryStatus, NOTIFICATION_OUTBOX_MAX_ATTEMPTS},
    Db, PersistenceError,
};
use serde_json::json;
use sqlx::postgres::PgConnectOptions;
use std::str::FromStr;
use uuid::Uuid;

fn test_database_url() -> String {
    let url = std::env::var("KSEFOLIO_TEST_DATABASE_URL")
        .expect("set KSEFOLIO_TEST_DATABASE_URL to the dedicated worker-safety database");
    validate_test_database_url(&url);
    url
}

fn validate_test_database_url(url: &str) {
    let options = PgConnectOptions::from_str(url)
        .expect("KSEFOLIO_TEST_DATABASE_URL must be a valid PostgreSQL URL");
    assert!(
        options.get_database() == Some("ksefolio_jobs_test"),
        "refusing destructive reset outside the dedicated worker-safety database"
    );
}

static DB_LOCK: std::sync::OnceLock<tokio::sync::Mutex<()>> = std::sync::OnceLock::new();

#[test]
fn database_guard_accepts_dedicated_name_on_any_postgres_port() {
    let portable_url = "postgres://ksefolio:password@localhost:6432/ksefolio_jobs_test";
    validate_test_database_url(portable_url);
}

async fn fresh_db() -> (Db, tokio::sync::MutexGuard<'static, ()>) {
    let guard = DB_LOCK
        .get_or_init(|| tokio::sync::Mutex::new(()))
        .lock()
        .await;
    let db = Db::connect(&test_database_url())
        .await
        .expect("connect dedicated worker-safety database");
    let database_name: String = sqlx::query_scalar("select current_database()")
        .fetch_one(db.pool())
        .await
        .expect("read current database");
    assert_eq!(database_name, "ksefolio_jobs_test");
    sqlx::raw_sql("drop schema public cascade; create schema public")
        .execute(db.pool())
        .await
        .expect("reset dedicated worker-safety schema");
    db.migrate().await.expect("migrate worker-safety database");
    (db, guard)
}

async fn seed_org(db: &Db) -> Uuid {
    db.create_organization("Worker Safety Org", Some("5260250274"))
        .await
        .expect("create organization")
}

async fn expire_job_lease(db: &Db, job_id: Uuid) {
    let mut tx = db.worker_tx().await.expect("worker transaction");
    sqlx::query(
        "update jobs
            set lease_expires_at = now() - interval '1 second'
          where id = $1",
    )
    .bind(job_id)
    .execute(&mut *tx)
    .await
    .expect("expire job lease");
    tx.commit().await.expect("commit expired lease");
}

async fn job_state(db: &Db, job_id: Uuid) -> (String, Option<String>, i32) {
    let mut tx = db.worker_tx().await.expect("worker transaction");
    let row = sqlx::query_as::<_, (String, Option<String>, i32)>(
        "select state, lease_owner, attempt from jobs where id = $1",
    )
    .bind(job_id)
    .fetch_one(&mut *tx)
    .await
    .expect("load job state");
    tx.commit().await.expect("commit state read");
    row
}

async fn enqueue_reconcile_job(db: &Db, organization_id: Uuid, key: &str) -> Uuid {
    db.enqueue_job(
        organization_id,
        JOB_RECONCILE_ORG,
        json!({ "organizationId": organization_id.to_string() }),
        key,
    )
    .await
    .expect("enqueue job")
}

#[tokio::test]
async fn stale_worker_cannot_complete_reclaimed_job() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let job_id = enqueue_reconcile_job(&db, organization_id, "stale-complete").await;

    let first = db
        .claim_next_job("worker-a", 30)
        .await
        .expect("claim")
        .expect("first claim");
    expire_job_lease(&db, job_id).await;
    let second = db
        .claim_next_job("worker-b", 30)
        .await
        .expect("reclaim")
        .expect("second claim");

    assert_eq!(first.attempt, 1);
    assert_eq!(second.attempt, 2);
    assert!(matches!(
        db.complete_job(job_id, "worker-a", first.attempt).await,
        Err(PersistenceError::Conflict)
    ));
    assert_eq!(
        job_state(&db, job_id).await,
        ("running".into(), Some("worker-b".into()), 2)
    );

    db.complete_job(job_id, "worker-b", second.attempt)
        .await
        .expect("current owner completes");
}

#[tokio::test]
async fn stale_worker_cannot_fail_reclaimed_job() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let job_id = enqueue_reconcile_job(&db, organization_id, "stale-fail").await;

    let first = db
        .claim_next_job("worker-a", 30)
        .await
        .expect("claim")
        .expect("first claim");
    expire_job_lease(&db, job_id).await;
    let second = db
        .claim_next_job("worker-b", 30)
        .await
        .expect("reclaim")
        .expect("second claim");

    assert!(matches!(
        db.fail_job_with_max(job_id, "worker-a", first.attempt, "stale", 1)
            .await,
        Err(PersistenceError::Conflict)
    ));
    assert_eq!(
        job_state(&db, job_id).await,
        ("running".into(), Some("worker-b".into()), 2)
    );

    let state = db
        .fail_job_with_max(job_id, "worker-b", second.attempt, "current", 2)
        .await
        .expect("current owner fails");
    assert_eq!(state, JobState::DeadLettered);
}

#[tokio::test]
async fn current_worker_can_renew_its_job_lease() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let job_id = enqueue_reconcile_job(&db, organization_id, "renew-job").await;
    let claim = db
        .claim_next_job("worker-a", 1)
        .await
        .expect("claim")
        .expect("claimed job");

    assert!(db
        .renew_job_lease(job_id, "worker-a", claim.attempt, 30)
        .await
        .expect("renew lease"));
    assert!(
        db.claim_next_job("worker-b", 30)
            .await
            .expect("second claim attempt")
            .is_none(),
        "renewed claim must not be reclaimable"
    );
}

#[tokio::test]
async fn unknown_job_kind_errors_and_can_be_dead_lettered() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let job_id = db
        .enqueue_job(
            organization_id,
            "unknown.kind",
            json!({ "organizationId": organization_id.to_string() }),
            "unknown-kind",
        )
        .await
        .expect("enqueue unknown job");
    let claim = db
        .claim_next_job("worker-a", 30)
        .await
        .expect("claim")
        .expect("claimed unknown job");

    let error = db
        .handle_job(&claim.kind, &claim.payload)
        .await
        .expect_err("unknown kinds must fail closed");
    assert!(error.to_string().contains("unknown job kind"));
    assert_eq!(max_attempts_for_job_kind(&claim.kind), 1);
    assert!(max_attempts_for_job_kind(JOB_RECONCILE_ORG) > 1);
    let state = db
        .fail_job_with_max(
            job_id,
            "worker-a",
            claim.attempt,
            &error.to_string(),
            max_attempts_for_job_kind(&claim.kind),
        )
        .await
        .expect("record unknown-kind failure");
    assert_eq!(state, JobState::DeadLettered);
}

async fn enqueue_notification(db: &Db, organization_id: Uuid) -> Uuid {
    let mut tx = db.org_tx(organization_id).await.expect("organization tx");
    let event_id = notifications::enqueue_in_tx(
        &mut tx,
        organization_id,
        "sync.completed",
        "operations",
        json!({ "safe": true }),
    )
    .await
    .expect("enqueue notification");
    tx.commit().await.expect("commit notification");
    event_id
}

async fn seed_push_device(db: &Db, organization_id: Uuid, subject: &str, push_token: &str) -> Uuid {
    let user_id = db
        .create_user(subject, subject)
        .await
        .expect("create push user");
    db.add_member(organization_id, user_id, Role::Viewer)
        .await
        .expect("add push user");
    let issued = db
        .issue_session_for_user(user_id, "ios", Some("1.0"), Some("26.0"))
        .await
        .expect("issue push session");
    db.update_device(
        user_id,
        issued.device_session_id,
        Some(push_token),
        None,
        None,
    )
    .await
    .expect("set push token");
    issued.device_session_id
}

async fn expire_outbox_claim(db: &Db, outbox_id: Uuid) {
    let mut tx = db.worker_tx().await.expect("worker transaction");
    sqlx::query(
        "update outbox_events
            set claim_expires_at = now() - interval '1 second'
          where id = $1",
    )
    .bind(outbox_id)
    .execute(&mut *tx)
    .await
    .expect("expire outbox claim");
    tx.commit().await.expect("commit expired outbox claim");
}

#[tokio::test]
async fn outbox_claim_is_exclusive_and_stale_publisher_is_fenced() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let event_id = enqueue_notification(&db, organization_id).await;

    let first = db
        .claim_notification_outbox("worker-a", 30, 10)
        .await
        .expect("claim outbox");
    assert_eq!(first.len(), 1);
    assert_eq!(first[0].event_id, event_id);
    assert!(db
        .renew_notification_outbox_claim(first[0].outbox_id, "worker-a", first[0].attempt, 30)
        .await
        .expect("renew active outbox claim"));
    assert!(
        db.claim_notification_outbox("worker-b", 30, 10)
            .await
            .expect("concurrent claim")
            .is_empty(),
        "active claim must exclude a concurrent worker"
    );

    expire_outbox_claim(&db, first[0].outbox_id).await;
    let second = db
        .claim_notification_outbox("worker-b", 30, 10)
        .await
        .expect("reclaim expired outbox");
    assert_eq!(second.len(), 1);
    assert_eq!(second[0].attempt, first[0].attempt + 1);

    assert!(!db
        .renew_notification_outbox_claim(first[0].outbox_id, "worker-a", first[0].attempt, 30)
        .await
        .expect("stale outbox renewal is rejected"));
    assert!(matches!(
        db.mark_outbox_published(first[0].outbox_id, "worker-a", first[0].attempt)
            .await,
        Err(PersistenceError::Conflict)
    ));
    db.mark_outbox_published(second[0].outbox_id, "worker-b", second[0].attempt)
        .await
        .expect("current outbox owner publishes");
}

#[tokio::test]
async fn successful_delivery_is_idempotent_and_excluded_from_retry() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let event_id = enqueue_notification(&db, organization_id).await;
    let device_id =
        seed_push_device(&db, organization_id, "push-sent-user", "push-sent-token").await;

    assert_eq!(
        db.org_push_devices_for_delivery(organization_id, event_id, "apns")
            .await
            .expect("initial targets"),
        vec![(device_id, "push-sent-token".into())]
    );

    for _ in 0..2 {
        db.record_notification_delivery(
            organization_id,
            event_id,
            device_id,
            "apns",
            NotificationDeliveryStatus::Sent,
            None,
        )
        .await
        .expect("idempotent sent receipt");
    }

    assert!(
        db.org_push_devices_for_delivery(organization_id, event_id, "apns")
            .await
            .expect("retry targets")
            .is_empty(),
        "a successful event/device/provider tuple must never be sent again"
    );
    let mut tx = db.org_tx(organization_id).await.expect("organization tx");
    let row: (i64, i32, String) = sqlx::query_as(
        "select count(*) over (), attempt_count, status
           from notification_deliveries
          where notification_event_id = $1
            and device_session_id = $2
            and provider = 'apns'
            and idempotency_key is not null",
    )
    .bind(event_id)
    .bind(device_id)
    .fetch_one(&mut *tx)
    .await
    .expect("managed delivery row");
    tx.commit().await.expect("commit delivery read");
    assert_eq!(row, (1, 2, "sent".into()));
}

#[tokio::test]
async fn permanent_delivery_is_terminal_for_one_target() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let event_id = enqueue_notification(&db, organization_id).await;
    let device_id = seed_push_device(
        &db,
        organization_id,
        "push-retired-user",
        "push-retired-token",
    )
    .await;

    db.record_notification_delivery(
        organization_id,
        event_id,
        device_id,
        "apns",
        NotificationDeliveryStatus::Permanent,
        Some("apns rejected (410): Unregistered"),
    )
    .await
    .expect("permanent receipt");

    assert!(
        db.org_push_devices_for_delivery(organization_id, event_id, "apns")
            .await
            .expect("retry targets")
            .is_empty(),
        "permanent failures must not poison the event outbox forever"
    );
}

#[tokio::test]
async fn exhausted_notification_claim_is_dead_lettered() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    enqueue_notification(&db, organization_id).await;

    let mut outbox_id = None;
    for expected_attempt in 1..=NOTIFICATION_OUTBOX_MAX_ATTEMPTS {
        let claims = db
            .claim_notification_outbox("worker-a", 30, 10)
            .await
            .expect("claim notification");
        assert_eq!(claims.len(), 1);
        assert_eq!(claims[0].attempt, expected_attempt);
        outbox_id = Some(claims[0].outbox_id);
        expire_outbox_claim(&db, claims[0].outbox_id).await;
    }

    assert!(
        db.claim_notification_outbox("worker-b", 30, 10)
            .await
            .expect("terminalize exhausted notification")
            .is_empty(),
        "an exhausted row must not be claimed again"
    );
    let mut tx = db.worker_tx().await.expect("worker tx");
    let terminal: (bool, Option<String>) = sqlx::query_as(
        "select dead_lettered_at is not null, last_delivery_error
           from outbox_events
          where id = $1",
    )
    .bind(outbox_id.expect("outbox id"))
    .fetch_one(&mut *tx)
    .await
    .expect("dead-letter state");
    tx.commit().await.expect("commit terminal read");
    assert_eq!(
        terminal,
        (
            true,
            Some("notification delivery attempts exhausted".into())
        )
    );
}

#[tokio::test]
async fn malformed_notification_event_id_is_dead_lettered_on_first_claim() {
    let (db, _guard) = fresh_db().await;
    let organization_id = seed_org(&db).await;
    let mut org_tx = db.org_tx(organization_id).await.expect("organization tx");
    let outbox_id: Uuid = sqlx::query_scalar(
        "insert into outbox_events (organization_id, topic, payload)
         values ($1, $2, $3)
         returning id",
    )
    .bind(organization_id)
    .bind(notifications::OUTBOX_TOPIC_NOTIFICATION_DISPATCH)
    .bind(json!({ "eventID": "not-a-uuid" }))
    .fetch_one(&mut *org_tx)
    .await
    .expect("insert malformed notification outbox");
    org_tx.commit().await.expect("commit malformed outbox");

    assert!(db
        .claim_notification_outbox("worker-a", 30, 10)
        .await
        .expect("poison row should terminalize instead of rolling back")
        .is_empty());

    let mut worker_tx = db.worker_tx().await.expect("worker tx");
    let state: (i32, bool, Option<String>, Option<String>) = sqlx::query_as(
        "select delivery_attempt,
                dead_lettered_at is not null,
                claim_owner,
                last_delivery_error
           from outbox_events
          where id = $1",
    )
    .bind(outbox_id)
    .fetch_one(&mut *worker_tx)
    .await
    .expect("load malformed outbox terminal state");
    worker_tx.commit().await.expect("commit outbox read");
    assert_eq!(
        state,
        (
            1,
            true,
            None,
            Some("notification outbox missing valid eventID".into())
        )
    );
}
