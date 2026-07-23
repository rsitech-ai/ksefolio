//! HWM / truncation continuation rules.
//!
//! A truncated package continues from `LastPermanentStorageDate`.
//! A complete package continues from `PermanentStorageHwmDate`.
//! Checkpoints advance only after callers confirm durable package processing.

use chrono::{DateTime, Utc};
use thiserror::Error;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackageHwmStatus {
    pub is_truncated: bool,
    pub last_permanent_storage_date: Option<DateTime<Utc>>,
    pub permanent_storage_hwm_date: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, Error, PartialEq, Eq)]
pub enum HwmError {
    #[error("missing continuation date for truncated package")]
    MissingLastStorageDate,
    #[error("missing permanent storage HWM for complete package")]
    MissingPermanentHwm,
}

pub fn next_checkpoint(status: &PackageHwmStatus) -> Result<DateTime<Utc>, HwmError> {
    if status.is_truncated {
        status
            .last_permanent_storage_date
            .ok_or(HwmError::MissingLastStorageDate)
    } else {
        status
            .permanent_storage_hwm_date
            .ok_or(HwmError::MissingPermanentHwm)
    }
}

/// Advance only when the caller asserts durability (package parts + DB).
pub fn advance_checkpoint(
    current: Option<DateTime<Utc>>,
    status: &PackageHwmStatus,
    durable: bool,
) -> Result<Option<DateTime<Utc>>, HwmError> {
    if !durable {
        return Ok(current);
    }
    Ok(Some(next_checkpoint(status)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn instant(s: &str) -> DateTime<Utc> {
        s.parse().unwrap()
    }

    fn package_status(truncated: bool, last: &str, hwm: &str) -> PackageHwmStatus {
        PackageHwmStatus {
            is_truncated: truncated,
            last_permanent_storage_date: Some(instant(last)),
            permanent_storage_hwm_date: Some(instant(hwm)),
        }
    }

    #[test]
    fn truncated_package_continues_from_last_storage_date() {
        let package = package_status(true, "2026-07-20T10:00:00Z", "2026-07-20T10:15:00Z");
        assert_eq!(
            next_checkpoint(&package).unwrap(),
            instant("2026-07-20T10:00:00Z")
        );
    }

    #[test]
    fn complete_package_continues_from_permanent_hwm() {
        let package = package_status(false, "2026-07-20T10:00:00Z", "2026-07-20T10:15:00Z");
        assert_eq!(
            next_checkpoint(&package).unwrap(),
            instant("2026-07-20T10:15:00Z")
        );
    }

    #[test]
    fn non_durable_processing_does_not_advance() {
        let package = package_status(false, "2026-07-20T10:00:00Z", "2026-07-20T10:15:00Z");
        let current = Some(instant("2026-07-19T00:00:00Z"));
        assert_eq!(
            advance_checkpoint(current, &package, false).unwrap(),
            current
        );
        assert_eq!(
            advance_checkpoint(current, &package, true).unwrap(),
            Some(instant("2026-07-20T10:15:00Z"))
        );
    }
}
