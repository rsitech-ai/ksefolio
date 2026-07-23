//! DTOs pinned to KSeF OpenAPI 2.6.1 invoice export contracts.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoiceExportRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub compression_type: Option<CompressionType>,
    pub encryption: ExportEncryption,
    pub filters: InvoiceQueryFilters,
    #[serde(default, skip_serializing_if = "is_false")]
    pub only_metadata: bool,
}

impl InvoiceExportRequest {
    pub fn permanent_storage_hwm_for_subject(
        from: &str,
        subject_type: InvoiceQuerySubjectType,
        public_key_id: &str,
        encrypted_symmetric_key_b64: &str,
        initialization_vector_b64: &str,
    ) -> Self {
        Self {
            compression_type: None,
            encryption: ExportEncryption {
                encrypted_symmetric_key: encrypted_symmetric_key_b64.into(),
                initialization_vector: initialization_vector_b64.into(),
                public_key_id: Some(public_key_id.into()),
            },
            filters: InvoiceQueryFilters {
                date_range: InvoiceQueryDateRange {
                    date_type: InvoiceQueryDateType::PermanentStorage,
                    from: from.into(),
                    restrict_to_permanent_storage_hwm_date: Some(true),
                    to: None,
                },
                subject_type,
            },
            only_metadata: false,
        }
    }

    /// Backwards-compatible buyer export constructor.
    ///
    /// The resulting wire DTO still contains the OpenAPI-required `subjectType`.
    pub fn permanent_storage_hwm(
        from: &str,
        public_key_id: &str,
        encrypted_symmetric_key_b64: &str,
        initialization_vector_b64: &str,
    ) -> Self {
        Self::permanent_storage_hwm_for_subject(
            from,
            InvoiceQuerySubjectType::Subject2,
            public_key_id,
            encrypted_symmetric_key_b64,
            initialization_vector_b64,
        )
    }
}

pub type StartExportBody = InvoiceExportRequest;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoiceQueryFilters {
    pub date_range: InvoiceQueryDateRange,
    pub subject_type: InvoiceQuerySubjectType,
}

pub type ExportFilters = InvoiceQueryFilters;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoiceQueryDateRange {
    pub date_type: InvoiceQueryDateType,
    pub from: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub restrict_to_permanent_storage_hwm_date: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub to: Option<String>,
}

pub type ExportDateRange = InvoiceQueryDateRange;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum InvoiceQueryDateType {
    Issue,
    Invoicing,
    PermanentStorage,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum InvoiceQuerySubjectType {
    Subject1,
    Subject2,
    Subject3,
    SubjectAuthorized,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CompressionType {
    Zip,
    TarGz,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportEncryption {
    pub encrypted_symmetric_key: String,
    pub initialization_vector: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub public_key_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoiceExportResponse {
    pub reference_number: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoiceExportStatusResponse {
    #[serde(default)]
    pub completed_date: Option<String>,
    #[serde(default)]
    pub package: Option<InvoicePackage>,
    #[serde(default)]
    pub package_expiration_date: Option<String>,
    pub status: StatusInfo,
}

pub type ExportStatus = InvoiceExportStatusResponse;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StatusInfo {
    pub code: i32,
    pub description: String,
    #[serde(default)]
    pub details: Option<Vec<String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InvoicePackage {
    pub invoice_count: u64,
    pub is_truncated: bool,
    #[serde(default)]
    pub last_invoicing_date: Option<String>,
    #[serde(default)]
    pub last_issue_date: Option<String>,
    #[serde(default)]
    pub last_permanent_storage_date: Option<String>,
    pub parts: Vec<ExportPart>,
    #[serde(default)]
    pub permanent_storage_hwm_date: Option<String>,
    pub size: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportPart {
    pub encrypted_part_hash: String,
    pub encrypted_part_size: u64,
    pub expiration_date: String,
    pub method: String,
    pub ordinal_number: u32,
    pub part_hash: String,
    pub part_name: String,
    pub part_size: u64,
    pub url: String,
}

/// Download interface: never attach KSeF bearer tokens to part URLs.
#[async_trait::async_trait]
pub trait ExportDownloader: Send + Sync {
    async fn download_part(
        &self,
        part: &ExportPart,
    ) -> Result<DownloadedPart, crate::error::KsefError>;
}

#[derive(Debug, Clone)]
pub struct DownloadedPart {
    pub ordinal_number: u32,
    /// Still-encrypted bytes, verified against `encryptedPartHash`.
    pub bytes: Vec<u8>,
    pub sha256_hex: String,
}

const fn is_false(value: &bool) -> bool {
    !*value
}
