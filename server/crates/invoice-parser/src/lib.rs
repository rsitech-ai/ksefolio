//! Bounded parser for the explicitly documented FA(3) subset.
//!
//! DTD/entity expansion is rejected. Size and depth limits apply.

#![forbid(unsafe_code)]

mod error;
mod fa3;
mod limits;

pub use error::ParseError;
pub use fa3::{
    parse_fa3, BuyerIdentifier, CanonicalInvoiceView, CorrectedInvoiceRef, Fa3CoverageEntry,
    Fa3CoverageStatus, Fa3Header, InvoiceParseOutcome, VatBucket, VatBucketKind,
    FA3_FIELD_COVERAGE,
};
pub use limits::ParseLimits;
