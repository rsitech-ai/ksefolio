//! Per-subject-role high-water-mark checkpoints.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SubjectRole {
    Seller,
    Buyer,
    ThirdSubject,
    AuthorizedSubject,
}

impl SubjectRole {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Seller => "seller",
            Self::Buyer => "buyer",
            Self::ThirdSubject => "third_subject",
            Self::AuthorizedSubject => "authorized_subject",
        }
    }

    pub fn all() -> [Self; 4] {
        [
            Self::Seller,
            Self::Buyer,
            Self::ThirdSubject,
            Self::AuthorizedSubject,
        ]
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Checkpoint {
    pub organization_id: Uuid,
    pub ksef_context_id: Uuid,
    pub subject_role: SubjectRole,
    pub permanent_storage_hwm: Option<DateTime<Utc>>,
    pub last_export_reference: Option<String>,
}

impl Checkpoint {
    pub fn uniqueness_key(&self) -> (Uuid, Uuid, SubjectRole) {
        (
            self.organization_id,
            self.ksef_context_id,
            self.subject_role,
        )
    }
}
