//! PostgreSQL persistence. Every tenant-scoped query runs inside a transaction
//! that sets `app.organization_id` for row-level security, and additionally
//! carries an explicit `organization_id` predicate (defense in depth).

pub mod audit;
pub mod auth;
pub mod banking;
pub mod changes;
pub mod credentials;
pub mod dashboard;
pub mod devices;
mod financial_idempotency;
pub mod invoices;
pub mod jobs;
pub mod live_wire;
pub mod members;
pub mod notifications;
pub mod object_store;
pub mod oidc;
pub mod policy;
pub mod privacy;
pub mod reconciliation;
pub mod sync_runs;
pub mod tokens;

use sqlx::postgres::{PgPool, PgPoolOptions};
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

pub static MIGRATOR: sqlx::migrate::Migrator = sqlx::migrate!("../../migrations");

#[derive(Debug, thiserror::Error)]
pub enum PersistenceError {
    #[error("database error: {0}")]
    Database(#[from] sqlx::Error),
    #[error("migration error: {0}")]
    Migration(#[from] sqlx::migrate::MigrateError),
    #[error("not found")]
    NotFound,
    #[error("authentication rejected")]
    AuthRejected,
    #[error("refresh token reuse detected; family revoked")]
    RefreshReuse,
    #[error("version conflict")]
    Conflict,
    #[error("invalid request: {0}")]
    InvalidRequest(String),
    #[error("fx mismatch: bank {bank_currency} vs invoice {invoice_currency}")]
    FxMismatch {
        bank_currency: String,
        invoice_currency: String,
    },
}

pub type Result<T> = std::result::Result<T, PersistenceError>;

#[derive(Clone)]
pub struct Db {
    pool: PgPool,
}

impl Db {
    pub async fn connect(database_url: &str) -> Result<Self> {
        let pool = PgPoolOptions::new()
            .max_connections(16)
            .connect(database_url)
            .await?;
        Ok(Self { pool })
    }

    pub fn pool(&self) -> &PgPool {
        &self.pool
    }

    pub async fn migrate(&self) -> Result<()> {
        MIGRATOR.run(&self.pool).await?;
        Ok(())
    }

    /// Count embedded migrations not yet recorded in `_sqlx_migrations`.
    pub async fn pending_migration_count(&self) -> Result<i64> {
        use sqlx::migrate::Migrate;
        let mut conn = self.pool.acquire().await?;
        let conn = &mut *conn;
        conn.ensure_migrations_table().await?;
        let applied = conn.list_applied_migrations().await?;
        let applied: std::collections::HashSet<i64> =
            applied.into_iter().map(|m| m.version).collect();
        let pending = MIGRATOR
            .iter()
            .filter(|m| !m.migration_type.is_down_migration())
            .filter(|m| !applied.contains(&m.version))
            .count();
        Ok(pending as i64)
    }

    /// Active `ksef_credentials` within the certificate warning horizon (all orgs).
    ///
    /// ponytail: O(orgs) via per-tenant RLS transactions. Ceiling: large org
    /// counts; upgrade: BYPASSRLS doctor role or security-definer aggregate.
    pub async fn certificate_expiry_warning_count(&self) -> Result<i64> {
        let org_ids: Vec<Uuid> = sqlx::query_scalar("select id from organizations order by id")
            .fetch_all(&self.pool)
            .await?;
        let mut total = 0i64;
        for organization_id in org_ids {
            total += self.certificate_expiry_alerts(organization_id).await?.len() as i64;
        }
        Ok(total)
    }

    /// Absolute seconds between PostgreSQL `now()` and the local UTC clock.
    pub async fn database_clock_skew_seconds(&self) -> Result<i64> {
        let db_now: chrono::DateTime<chrono::Utc> = sqlx::query_scalar("select now()")
            .fetch_one(&self.pool)
            .await?;
        Ok((db_now - chrono::Utc::now()).num_seconds().abs())
    }

    /// Begins a transaction scoped to one organization for RLS.
    pub async fn org_tx(&self, organization_id: Uuid) -> Result<Transaction<'_, Postgres>> {
        let mut tx = self.pool.begin().await?;
        sqlx::query("select set_config('app.organization_id', $1, true)")
            .bind(organization_id.to_string())
            .execute(&mut *tx)
            .await?;
        Ok(tx)
    }

    /// Begins a transaction that may read/update all jobs (worker claim path).
    ///
    /// Uses `SET LOCAL ROLE ksefolio_worker` (BYPASSRLS). Safe when the pool
    /// already connects as that role (dual-URL) or when the login is a member
    /// of it (single-URL / community Compose).
    pub async fn worker_tx(&self) -> Result<Transaction<'_, Postgres>> {
        let mut tx = self.pool.begin().await?;
        sqlx::query("set local role ksefolio_worker")
            .execute(&mut *tx)
            .await?;
        Ok(tx)
    }
}
