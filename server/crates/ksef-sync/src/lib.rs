//! KSeF synchronization: per-role checkpoints and HWM continuation rules.

#![forbid(unsafe_code)]

pub mod archive;
pub mod checkpoint;
pub mod hwm;
pub mod live_sync;
pub mod lock;
pub mod package;

pub use archive::{
    unpack_tar_gz, unpack_zip, validate_archive_entry_name, ArchiveEntry, ArchiveError,
    UnpackedArchive,
};
pub use checkpoint::{Checkpoint, SubjectRole};
pub use hwm::{advance_checkpoint, next_checkpoint, HwmError, PackageHwmStatus};
pub use live_sync::{execute_export_cycle, LiveExportCycleResult, LiveSyncError};
pub use lock::{AdvisoryLockGuard, AdvisoryLockKey, InMemoryAdvisoryLocks, SyncLockError};
pub use package::{
    process_package, PackageFormat, PackageMetadata, ProcessOutcome, ProcessedPackage,
    QuarantineReason, QuarantinedPackage,
};
