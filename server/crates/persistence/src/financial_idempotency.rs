//! Organization-scoped command binding for financial idempotency keys.
//!
//! The table stores only versioned SHA-256 fingerprints and non-sensitive
//! command/resource identity. Request bodies and secrets are never retained.

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{Postgres, Row, Transaction};
use uuid::Uuid;

use crate::{PersistenceError, Result};

const FINGERPRINT_VERSION: &str = "sha256-v1";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum BindingState {
    New,
    Replay,
}

pub(crate) struct FinancialCommand<'a> {
    pub kind: &'a str,
    pub resource_type: &'a str,
    pub resource_identity: &'a str,
    pub actor_user_id: Option<Uuid>,
    pub payload: Value,
}

pub(crate) fn sha256_hex(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    let mut encoded = String::with_capacity(digest.len() * 2);
    for byte in digest {
        use std::fmt::Write as _;
        write!(&mut encoded, "{byte:02x}").expect("writing to String cannot fail");
    }
    encoded
}

fn command_fingerprint(organization_id: Uuid, command: &FinancialCommand<'_>) -> String {
    let canonical = json!({
        "actorUserID": command.actor_user_id.map(|id| id.to_string()),
        "commandKind": command.kind,
        "organizationID": organization_id.to_string(),
        "payload": command.payload,
        "resourceIdentity": command.resource_identity,
        "resourceType": command.resource_type,
    });
    sha256_hex(canonical.to_string().as_bytes())
}

/// Reserve a new key or verify that an existing key represents the exact same
/// organization-scoped command. A mismatch is deliberately opaque.
pub(crate) async fn bind_in_tx(
    tx: &mut Transaction<'_, Postgres>,
    organization_id: Uuid,
    idempotency_key: &str,
    command: &FinancialCommand<'_>,
) -> Result<BindingState> {
    let fingerprint = command_fingerprint(organization_id, command);
    let inserted = sqlx::query_scalar::<_, bool>(
        "insert into financial_idempotency_commands
            (organization_id, idempotency_key, command_kind, resource_type,
             resource_identity, actor_user_id, fingerprint_version,
             request_fingerprint)
         values ($1, $2, $3, $4, $5, $6, $7, $8)
         on conflict (organization_id, idempotency_key) do nothing
         returning true",
    )
    .bind(organization_id)
    .bind(idempotency_key)
    .bind(command.kind)
    .bind(command.resource_type)
    .bind(command.resource_identity)
    .bind(command.actor_user_id)
    .bind(FINGERPRINT_VERSION)
    .bind(&fingerprint)
    .fetch_optional(&mut **tx)
    .await?;

    if inserted.is_some() {
        return Ok(BindingState::New);
    }

    let existing = sqlx::query(
        "select command_kind, resource_type, resource_identity, actor_user_id,
                fingerprint_version, request_fingerprint
         from financial_idempotency_commands
         where organization_id = $1 and idempotency_key = $2",
    )
    .bind(organization_id)
    .bind(idempotency_key)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or(PersistenceError::Conflict)?;

    let matches = existing.get::<String, _>("command_kind") == command.kind
        && existing.get::<String, _>("resource_type") == command.resource_type
        && existing.get::<String, _>("resource_identity") == command.resource_identity
        && existing.get::<Option<Uuid>, _>("actor_user_id") == command.actor_user_id
        && existing.get::<String, _>("fingerprint_version") == FINGERPRINT_VERSION
        && existing.get::<String, _>("request_fingerprint") == fingerprint;

    if matches {
        Ok(BindingState::Replay)
    } else {
        Err(PersistenceError::Conflict)
    }
}
