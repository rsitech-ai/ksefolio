//! KSeF credential metadata (design §13). Private keys never enter this module.

use chrono::{DateTime, Duration, Utc};
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{Db, PersistenceError, Result};

/// Days remaining at-or-below this value → `critical` (unless already expired).
pub const CERT_CRITICAL_DAYS: i64 = 14;
/// Days remaining at-or-below this value → `warning`.
pub const CERT_WARNING_DAYS: i64 = 60;

#[derive(Debug, Clone)]
pub struct NewKsefCredential {
    pub certificate_serial: String,
    pub certificate_fingerprint: String,
    pub subject: String,
    pub valid_from: DateTime<Utc>,
    pub valid_until: DateTime<Utc>,
    pub provider_kind: String,
    pub provider_key_reference: String,
}

fn validate_provider_kind(kind: &str) -> Result<()> {
    match kind {
        "memory_test" | "local_encrypted" | "pkcs11" | "cloud_kms" => Ok(()),
        _ => Err(PersistenceError::InvalidRequest(
            "providerKind must be memory_test|local_encrypted|pkcs11|cloud_kms".into(),
        )),
    }
}

fn validate_new(input: &NewKsefCredential) -> Result<()> {
    validate_provider_kind(&input.provider_kind)?;
    if input.certificate_serial.trim().is_empty()
        || input.certificate_fingerprint.trim().is_empty()
        || input.subject.trim().is_empty()
        || input.provider_key_reference.trim().is_empty()
    {
        return Err(PersistenceError::InvalidRequest(
            "certificate and provider reference fields must be non-empty".into(),
        ));
    }
    if input.valid_until <= input.valid_from {
        return Err(PersistenceError::InvalidRequest(
            "validUntil must be after validFrom".into(),
        ));
    }
    let fp = input.certificate_fingerprint.to_ascii_lowercase();
    if fp.contains("private") || fp.contains("begin") || input.certificate_fingerprint.len() > 128 {
        return Err(PersistenceError::InvalidRequest(
            "certificateFingerprint looks invalid".into(),
        ));
    }
    Ok(())
}

fn row_to_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "organizationID": row.get::<Uuid, _>("organization_id").to_string(),
        "certificateSerial": row.get::<String, _>("certificate_serial"),
        "certificateFingerprint": row.get::<String, _>("certificate_fingerprint"),
        "subject": row.get::<String, _>("subject"),
        "validFrom": row.get::<DateTime<Utc>, _>("valid_from").to_rfc3339(),
        "validUntil": row.get::<DateTime<Utc>, _>("valid_until").to_rfc3339(),
        "providerKind": row.get::<String, _>("provider_kind"),
        "providerKeyReference": row.get::<String, _>("provider_key_reference"),
        "status": row.get::<String, _>("status"),
        "createdAt": row.get::<DateTime<Utc>, _>("created_at").to_rfc3339(),
        "rotatedAt": row.get::<Option<DateTime<Utc>>, _>("rotated_at").map(|t| t.to_rfc3339()),
        "revokedAt": row.get::<Option<DateTime<Utc>>, _>("revoked_at").map(|t| t.to_rfc3339()),
    })
}

fn alert_severity(valid_until: DateTime<Utc>, now: DateTime<Utc>) -> (&'static str, i64) {
    let days = (valid_until.date_naive() - now.date_naive()).num_days();
    if valid_until <= now {
        ("expired", days)
    } else if days <= CERT_CRITICAL_DAYS {
        ("critical", days)
    } else {
        ("warning", days)
    }
}

impl Db {
    pub async fn list_ksef_credentials(&self, organization_id: Uuid) -> Result<Vec<Value>> {
        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            r#"
            select id, organization_id, certificate_serial, certificate_fingerprint,
                   subject, valid_from, valid_until, provider_kind, provider_key_reference,
                   status, created_at, rotated_at, revoked_at
              from ksef_credentials
             where organization_id = $1
             order by created_at desc, id desc
            "#,
        )
        .bind(organization_id)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(rows.iter().map(row_to_json).collect())
    }

    pub async fn create_ksef_credential(
        &self,
        organization_id: Uuid,
        input: NewKsefCredential,
    ) -> Result<Value> {
        validate_new(&input)?;
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            r#"
            insert into ksef_credentials (
                organization_id, certificate_serial, certificate_fingerprint, subject,
                valid_from, valid_until, provider_kind, provider_key_reference, status
            ) values ($1,$2,$3,$4,$5,$6,$7,$8,'active')
            returning id, organization_id, certificate_serial, certificate_fingerprint,
                      subject, valid_from, valid_until, provider_kind, provider_key_reference,
                      status, created_at, rotated_at, revoked_at
            "#,
        )
        .bind(organization_id)
        .bind(&input.certificate_serial)
        .bind(&input.certificate_fingerprint)
        .bind(&input.subject)
        .bind(input.valid_from)
        .bind(input.valid_until)
        .bind(&input.provider_kind)
        .bind(&input.provider_key_reference)
        .fetch_one(&mut *tx)
        .await
        .map_err(|e| match e {
            sqlx::Error::Database(db) if db.constraint().is_some() => PersistenceError::Conflict,
            other => PersistenceError::Database(other),
        })?;
        tx.commit().await?;
        Ok(row_to_json(&row))
    }

    pub async fn rotate_ksef_credential(
        &self,
        organization_id: Uuid,
        credential_id: Uuid,
        replacement: NewKsefCredential,
    ) -> Result<Value> {
        validate_new(&replacement)?;
        let mut tx = self.org_tx(organization_id).await?;
        let updated = sqlx::query(
            r#"
            update ksef_credentials
               set status = 'rotated', rotated_at = now()
             where organization_id = $1
               and id = $2
               and status = 'active'
            "#,
        )
        .bind(organization_id)
        .bind(credential_id)
        .execute(&mut *tx)
        .await?
        .rows_affected();
        if updated == 0 {
            return Err(PersistenceError::NotFound);
        }
        let row = sqlx::query(
            r#"
            insert into ksef_credentials (
                organization_id, certificate_serial, certificate_fingerprint, subject,
                valid_from, valid_until, provider_kind, provider_key_reference, status
            ) values ($1,$2,$3,$4,$5,$6,$7,$8,'active')
            returning id, organization_id, certificate_serial, certificate_fingerprint,
                      subject, valid_from, valid_until, provider_kind, provider_key_reference,
                      status, created_at, rotated_at, revoked_at
            "#,
        )
        .bind(organization_id)
        .bind(&replacement.certificate_serial)
        .bind(&replacement.certificate_fingerprint)
        .bind(&replacement.subject)
        .bind(replacement.valid_from)
        .bind(replacement.valid_until)
        .bind(&replacement.provider_kind)
        .bind(&replacement.provider_key_reference)
        .fetch_one(&mut *tx)
        .await
        .map_err(|e| match e {
            sqlx::Error::Database(db) if db.constraint().is_some() => PersistenceError::Conflict,
            other => PersistenceError::Database(other),
        })?;
        tx.commit().await?;
        Ok(row_to_json(&row))
    }

    pub async fn revoke_ksef_credential(
        &self,
        organization_id: Uuid,
        credential_id: Uuid,
    ) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            r#"
            update ksef_credentials
               set status = 'revoked',
                   revoked_at = coalesce(revoked_at, now())
             where organization_id = $1
               and id = $2
               and status in ('active', 'rotated')
            returning id, organization_id, certificate_serial, certificate_fingerprint,
                      subject, valid_from, valid_until, provider_kind, provider_key_reference,
                      status, created_at, rotated_at, revoked_at
            "#,
        )
        .bind(organization_id)
        .bind(credential_id)
        .fetch_optional(&mut *tx)
        .await?;
        let Some(row) = row else {
            let existing: Option<String> = sqlx::query_scalar(
                "select status from ksef_credentials where organization_id = $1 and id = $2",
            )
            .bind(organization_id)
            .bind(credential_id)
            .fetch_optional(&mut *tx)
            .await?;
            return match existing.as_deref() {
                Some("revoked") => {
                    let row = sqlx::query(
                        r#"
                        select id, organization_id, certificate_serial, certificate_fingerprint,
                               subject, valid_from, valid_until, provider_kind, provider_key_reference,
                               status, created_at, rotated_at, revoked_at
                          from ksef_credentials
                         where organization_id = $1 and id = $2
                        "#,
                    )
                    .bind(organization_id)
                    .bind(credential_id)
                    .fetch_one(&mut *tx)
                    .await?;
                    tx.commit().await?;
                    Ok(row_to_json(&row))
                }
                Some(_) => Err(PersistenceError::Conflict),
                None => Err(PersistenceError::NotFound),
            };
        };
        tx.commit().await?;
        Ok(row_to_json(&row))
    }

    pub async fn certificate_expiry_alerts(&self, organization_id: Uuid) -> Result<Vec<Value>> {
        let mut tx = self.org_tx(organization_id).await?;
        let horizon = Utc::now() + Duration::days(CERT_WARNING_DAYS);
        let rows = sqlx::query(
            r#"
            select id, subject, valid_until, certificate_fingerprint
              from ksef_credentials
             where organization_id = $1
               and status = 'active'
               and valid_until <= $2
             order by valid_until asc, id asc
            "#,
        )
        .bind(organization_id)
        .bind(horizon)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;
        let now = Utc::now();
        Ok(rows
            .into_iter()
            .map(|row| {
                let valid_until: DateTime<Utc> = row.get("valid_until");
                let (severity, days_remaining) = alert_severity(valid_until, now);
                json!({
                    "credentialID": row.get::<Uuid, _>("id").to_string(),
                    "subject": row.get::<String, _>("subject"),
                    "certificateFingerprint": row.get::<String, _>("certificate_fingerprint"),
                    "validUntil": valid_until.to_rfc3339(),
                    "daysRemaining": days_remaining,
                    "severity": severity,
                })
            })
            .collect())
    }
}

impl Db {
    pub async fn has_active_ksef_credentials(&self, organization_id: Uuid) -> Result<bool> {
        let mut tx = self.org_tx(organization_id).await?;
        let count: i64 = sqlx::query_scalar(
            "select count(*)::bigint from ksef_credentials
             where organization_id = $1 and status = 'active'",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(count > 0)
    }
}
