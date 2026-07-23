//! Deterministic reconciliation engine. Scores are advisory until confirmed.

#![forbid(unsafe_code)]

mod scoring;

pub use scoring::{
    Candidate, FeatureContribution, InvoiceCandidate, ReconciliationEngine, ReconciliationInput,
    ReconciliationResult, ReviewAction, ReviewMutation, ENGINE_VERSION, FEATURE_FX_MISMATCH,
};
