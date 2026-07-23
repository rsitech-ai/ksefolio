use chrono::{DateTime, Utc};
use ksefolio_ksef_sync::{
    next_checkpoint, AdvisoryLockKey, Checkpoint, InMemoryAdvisoryLocks, PackageHwmStatus,
    SubjectRole,
};
use uuid::Uuid;

fn instant(s: &str) -> DateTime<Utc> {
    s.parse().unwrap()
}

#[test]
fn truncated_package_continues_from_last_storage_date() {
    let package = PackageHwmStatus {
        is_truncated: true,
        last_permanent_storage_date: Some(instant("2026-07-20T10:00:00Z")),
        permanent_storage_hwm_date: Some(instant("2026-07-20T10:15:00Z")),
    };
    assert_eq!(
        next_checkpoint(&package).unwrap(),
        instant("2026-07-20T10:00:00Z")
    );
}

#[test]
fn complete_package_continues_from_permanent_hwm() {
    let package = PackageHwmStatus {
        is_truncated: false,
        last_permanent_storage_date: Some(instant("2026-07-20T10:00:00Z")),
        permanent_storage_hwm_date: Some(instant("2026-07-20T10:15:00Z")),
    };
    assert_eq!(
        next_checkpoint(&package).unwrap(),
        instant("2026-07-20T10:15:00Z")
    );
}

#[test]
fn four_subject_roles_have_independent_checkpoints() {
    let org = Uuid::from_u128(10);
    let ctx = Uuid::from_u128(20);
    let checkpoints: Vec<_> = SubjectRole::all()
        .into_iter()
        .map(|role| Checkpoint {
            organization_id: org,
            ksef_context_id: ctx,
            subject_role: role,
            permanent_storage_hwm: None,
            last_export_reference: None,
        })
        .collect();
    let keys: Vec<_> = checkpoints.iter().map(|c| c.uniqueness_key()).collect();
    let unique = keys.iter().collect::<std::collections::HashSet<_>>().len();
    assert_eq!(unique, 4);
}

#[test]
fn advisory_lock_workflow_fixture() {
    let locks = InMemoryAdvisoryLocks::default();
    let key = AdvisoryLockKey {
        organization_id: Uuid::from_u128(1),
        ksef_context_id: Uuid::from_u128(2),
        subject_role: SubjectRole::AuthorizedSubject,
    };
    {
        let _guard = locks.try_acquire(key.clone(), "worker-1").unwrap();
        assert!(locks.try_acquire(key.clone(), "worker-2").is_err());
    }
    // Released on drop.
    let _ = locks.try_acquire(key, "worker-2").unwrap();
}
