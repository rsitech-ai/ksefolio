//! ksefolio-server: api, migrate, bootstrap, and doctor roles from one binary.

mod ksef_provisioning;

use anyhow::{bail, Context};
use clap::{Parser, Subcommand};
use ksefolio_api_server::{identity_config::IdentityConfig, router, shutdown_channel, AppState};
use ksefolio_domain::Role;
use ksefolio_job_runner::{JobState, JOB_KSEF_SYNC};
use ksefolio_ksef_xades::LocalEncryptedKeyProvider;
use ksefolio_notifications::{
    push_provider_from_env, NotificationEnvelope, PushDelivery, PushProvider,
};
use ksefolio_persistence::{
    credentials::NewKsefCredential,
    jobs::max_attempts_for_job_kind,
    notifications::{NotificationDeliveryStatus, NOTIFICATION_OUTBOX_MAX_ATTEMPTS},
    Db, PersistenceError,
};
use sha2::{Digest, Sha256};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::time::Instant;
use zeroize::Zeroizing;

const WORKER_SHUTDOWN_DRAIN_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);

#[derive(Parser)]
#[command(name = "ksefolio-server", version, about = "KSeFolio backend server")]
struct Cli {
    /// PostgreSQL connection string.
    #[arg(long, env = "KSEFOLIO_DATABASE_URL")]
    database_url: String,

    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Serve the public client API.
    Api {
        #[arg(long, env = "KSEFOLIO_BIND", default_value = "127.0.0.1:8080")]
        bind: String,
    },
    /// Apply pending database migrations.
    Migrate,
    /// Create an organization, an owner user, and a one-time enrollment token.
    Bootstrap {
        #[arg(long)]
        org_name: String,
        #[arg(long)]
        org_nip: Option<String>,
        #[arg(long)]
        owner_subject: String,
        #[arg(long)]
        owner_name: String,
    },
    /// Mint a new one-time enrollment token for an existing user subject.
    Enroll {
        #[arg(long)]
        subject: String,
    },
    /// Seal and register a matching RSA KSeF Authentication certificate and private key.
    ProvisionKsefCredential {
        #[arg(long)]
        organization_id: uuid::Uuid,
        /// X.509 certificate in DER or PEM form.
        #[arg(long)]
        certificate: PathBuf,
        /// Unencrypted RSA PKCS#8 key in DER/PEM form, or '-' to read DER from stdin.
        #[arg(long)]
        private_key: PathBuf,
        /// New owner-only KSeFolio sealed-key file. Existing files are refused.
        #[arg(long)]
        output: PathBuf,
        /// Owner-only file containing the passphrase for the new sealed-key file.
        #[arg(long)]
        sealed_key_passphrase_file: PathBuf,
        #[arg(long, default_value = "local-encrypted")]
        key_ref: String,
    },
    /// Validate configuration and dependencies without exposing secrets.
    Doctor,
    /// Lease and run durable background jobs (KSeF sync, bank import, reconcile).
    Worker {
        #[arg(long, default_value = "worker-1")]
        worker_id: String,
        #[arg(long, default_value_t = 30)]
        lease_seconds: i64,
        #[arg(long, default_value_t = 1)]
        max_jobs: u32,
        /// When > 0, keep polling forever; sleep this many seconds after an empty claim.
        #[arg(long, default_value_t = 0)]
        poll_secs: u64,
    },
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info,sqlx=warn".into()),
        )
        .init();

    let cli = Cli::parse();
    let db = Db::connect(&cli.database_url)
        .await
        .context("cannot connect to PostgreSQL")?;

    match cli.command {
        Command::Api { bind } => {
            // Optional OTLP; no-op when KSEFOLIO_OTEL_ENDPOINT is unset.
            let _telemetry = ksefolio_telemetry::init_from_env()
                .context("OpenTelemetry initialization failed")?;
            db.migrate().await.context("migration failed")?;
            let identity = IdentityConfig::from_env().context("invalid identity configuration")?;
            if identity.dev_identity {
                tracing::warn!("development identity mode is enabled");
            }
            let (shutdown_trigger, shutdown_token) = shutdown_channel();
            let state = AppState::new(db, contract_hash(), identity).with_shutdown(shutdown_token);
            let listener = tokio::net::TcpListener::bind(&bind)
                .await
                .with_context(|| format!("cannot bind {bind}"))?;
            tracing::info!(%bind, "ksefolio-server api listening");
            axum::serve(listener, router(state))
                .with_graceful_shutdown(async move {
                    shutdown_signal().await;
                    shutdown_trigger.shutdown();
                })
                .await?;
            tracing::info!("ksefolio-server api stopped");
        }
        Command::Migrate => {
            db.migrate().await.context("migration failed")?;
            println!("migrations applied");
        }
        Command::Bootstrap {
            org_name,
            org_nip,
            owner_subject,
            owner_name,
        } => {
            db.migrate().await.context("migration failed")?;
            let organization_id = db
                .create_organization(&org_name, org_nip.as_deref())
                .await?;
            let user_id = db.create_user(&owner_subject, &owner_name).await?;
            db.add_member(organization_id, user_id, Role::Owner).await?;
            let enrollment = db.create_enrollment_token(user_id).await?;
            println!("organization: {organization_id}");
            println!("owner user:   {user_id}");
            println!("enrollment token (valid 24h, shown once):");
            println!("{enrollment}");
        }
        Command::Enroll { subject } => {
            let user_id = db.create_user(&subject, &subject).await?;
            let enrollment = db.create_enrollment_token(user_id).await?;
            println!("enrollment token (valid 24h, shown once):");
            println!("{enrollment}");
        }
        Command::ProvisionKsefCredential {
            organization_id,
            certificate,
            private_key,
            output,
            sealed_key_passphrase_file,
            key_ref,
        } => {
            db.migrate().await.context("migration failed")?;
            if output.exists() {
                bail!(
                    "refusing to overwrite existing sealed-key file {}",
                    output.display()
                );
            }
            let certificate_input = std::fs::read(&certificate)
                .with_context(|| format!("cannot read certificate {}", certificate.display()))?;
            let private_key_input = read_private_key_input(&private_key)?;
            let passphrase = read_owner_only_secret(&sealed_key_passphrase_file)?;
            if passphrase.chars().count() < 16 {
                bail!("sealed-key passphrase must contain at least 16 characters");
            }
            let prepared =
                ksef_provisioning::prepare_ksef_credential(&certificate_input, &private_key_input)?;
            LocalEncryptedKeyProvider::seal_new(
                &output,
                &passphrase,
                std::slice::from_ref(&prepared.certificate_der),
                &prepared.private_key,
            )
            .with_context(|| format!("cannot seal credential at {}", output.display()))?;
            let created = db
                .create_ksef_credential(
                    organization_id,
                    NewKsefCredential {
                        certificate_serial: prepared.certificate_serial,
                        certificate_fingerprint: prepared.certificate_fingerprint,
                        subject: prepared.subject,
                        valid_from: prepared.valid_from,
                        valid_until: prepared.valid_until,
                        provider_kind: "local_encrypted".into(),
                        provider_key_reference: key_ref.clone(),
                    },
                )
                .await;
            let created = match created {
                Ok(created) => created,
                Err(error) => {
                    if let Err(remove_error) = std::fs::remove_file(&output) {
                        tracing::warn!(
                            path = %output.display(),
                            error = %remove_error,
                            "could not remove unregistered sealed-key file"
                        );
                    }
                    return Err(error).context("cannot register KSeF credential metadata");
                }
            };
            println!(
                "KSeF credential {} provisioned for organization {}",
                created["id"].as_str().unwrap_or("<unknown>"),
                organization_id
            );
            println!("sealed key: {}", output.display());
            println!("key ref:    {key_ref}");
            println!("restart the worker with the matching local signing-key environment");
        }
        Command::Doctor => {
            let identity = IdentityConfig::from_env().context("invalid identity configuration")?;
            let oidc = ksefolio_api_server::oidc::OidcClient::new();
            let report = ksefolio_api_server::doctor::collect_report(&db, &identity, &oidc).await;
            // Log + metric; optional webhook/PD when KSEFOLIO_ALERT_WEBHOOK /
            // KSEFOLIO_PAGERDUTY_ROUTING_KEY set (see emit_cert_expiry_alert).
            ksefolio_api_server::doctor::emit_cert_expiry_alert(report.certificate_expiry_warnings)
                .await;
            print!("{}", ksefolio_api_server::doctor::format_text(&report));
            println!("profile:    {:?}", identity.profile);
            println!("contract:   sha256 {}", contract_hash());
            match db.reconcile_object_store().await {
                Ok(counts) => {
                    ksefolio_telemetry::record_object_store_reconcile(
                        counts.orphans,
                        counts.missing,
                    );
                    println!(
                        "reconcile:  orphans={} missing={} (store={} referenced={})",
                        counts.orphans,
                        counts.missing,
                        counts.store_objects,
                        counts.referenced_objects
                    );
                }
                Err(err) => {
                    tracing::warn!(error = %err, "object store reconcile failed");
                    println!("reconcile:  error");
                }
            }
            if !report.is_ready() {
                anyhow::bail!("doctor reported notReady");
            }
            if report.is_degraded() {
                anyhow::bail!("doctor reported degraded (certificate expiry warnings)");
            }
        }
        Command::Worker {
            worker_id,
            lease_seconds,
            max_jobs,
            poll_secs,
        } => {
            // Whole-second heartbeats need enough room to renew before expiry.
            let lease_seconds = lease_seconds.max(3);
            // Optional OTLP; no-op when KSEFOLIO_OTEL_ENDPOINT is unset.
            let _telemetry = ksefolio_telemetry::init_from_env_named("ksefolio-worker")
                .context("OpenTelemetry initialization failed")?;
            db.migrate().await.context("migration failed")?;
            let push = push_provider_from_env().context("push provider from env")?;
            tracing::info!(provider = push.name(), "notification push provider ready");
            let shutdown = shutdown_signal();
            tokio::pin!(shutdown);
            let mut shutdown_requested = false;
            'worker: loop {
                let mut claimed = 0u32;
                while claimed < max_jobs {
                    if shutdown_requested {
                        break;
                    }
                    let mut claim_span = Some(ksefolio_telemetry::JobPhaseSpan::start(
                        ksefolio_telemetry::JOB_PHASE_CLAIM,
                        None,
                        None,
                    ));
                    let row = tokio::select! {
                        _ = &mut shutdown, if !shutdown_requested => {
                            shutdown_requested = true;
                            claim_span.take().expect("claim span").end("shutdown");
                            None
                        }
                        result = db.claim_next_job(&worker_id, lease_seconds) => {
                            match result {
                                Ok(row) => row,
                                Err(err) => {
                                    claim_span.take().expect("claim span").end("error");
                                    return Err(err).context("job claim failed");
                                }
                            }
                        }
                    };

                    if shutdown_requested {
                        break;
                    }
                    let Some(job) = row else {
                        claim_span.take().expect("claim span").end("empty");
                        break;
                    };
                    let mut claim_span = claim_span.take().expect("claim span");
                    claim_span.set_job(&job.kind, job.attempt);
                    claim_span.end("claimed");
                    tracing::info!(
                        %worker_id,
                        job_id = %job.id,
                        kind = %job.kind,
                        attempt = job.attempt,
                        "claimed job"
                    );

                    let handle_span = ksefolio_telemetry::JobPhaseSpan::start(
                        ksefolio_telemetry::JOB_PHASE_HANDLE,
                        Some(&job.kind),
                        Some(job.attempt),
                    );
                    let handle_started = Instant::now();
                    let heartbeat_period =
                        std::time::Duration::from_secs((lease_seconds.max(3) as u64 / 3).max(1));
                    let mut heartbeat = tokio::time::interval_at(
                        tokio::time::Instant::now() + heartbeat_period,
                        heartbeat_period,
                    );
                    let drain_deadline =
                        tokio::time::sleep(std::time::Duration::from_secs(365 * 24 * 60 * 60));
                    tokio::pin!(drain_deadline);
                    let mut draining = false;
                    let mut cancelled_for_shutdown = false;
                    let handle = async {
                        if job.kind == JOB_KSEF_SYNC {
                            match db.handle_ksef_sync(&job.payload).await {
                                Ok(status) => {
                                    ksefolio_telemetry::record_ksef_sync_run(
                                        status,
                                        handle_started.elapsed().as_secs_f64(),
                                    );
                                    Ok(())
                                }
                                Err(err) => Err(err),
                            }
                        } else {
                            db.handle_job(&job.kind, &job.payload).await
                        }
                    };
                    tokio::pin!(handle);
                    let handle_result = loop {
                        tokio::select! {
                            result = &mut handle => break result,
                            _ = heartbeat.tick() => {
                                match db
                                    .renew_job_lease(
                                        job.id,
                                        &worker_id,
                                        job.attempt,
                                        lease_seconds,
                                    )
                                    .await
                                {
                                    Ok(true) => {
                                        tracing::debug!(
                                            job_id = %job.id,
                                            attempt = job.attempt,
                                            "renewed job lease"
                                        );
                                    }
                                    Ok(false) => {
                                        tracing::warn!(
                                            job_id = %job.id,
                                            attempt = job.attempt,
                                            "job lease lost; cancelling handler"
                                        );
                                        break Err(PersistenceError::Conflict);
                                    }
                                    Err(err) => {
                                        tracing::warn!(
                                            job_id = %job.id,
                                            attempt = job.attempt,
                                            error = %err,
                                            "job lease heartbeat failed; cancelling handler"
                                        );
                                        break Err(err);
                                    }
                                }
                            }
                            _ = &mut shutdown, if !shutdown_requested => {
                                shutdown_requested = true;
                                draining = true;
                                drain_deadline
                                    .as_mut()
                                    .reset(tokio::time::Instant::now() + WORKER_SHUTDOWN_DRAIN_TIMEOUT);
                                tracing::info!(
                                    job_id = %job.id,
                                    attempt = job.attempt,
                                    drain_seconds = WORKER_SHUTDOWN_DRAIN_TIMEOUT.as_secs(),
                                    "shutdown requested; draining in-flight job"
                                );
                            }
                            _ = &mut drain_deadline, if draining => {
                                cancelled_for_shutdown = true;
                                tracing::warn!(
                                    job_id = %job.id,
                                    attempt = job.attempt,
                                    "worker shutdown drain deadline expired; cancelling handler"
                                );
                                break Err(PersistenceError::InvalidRequest(
                                    "worker shutdown drain deadline expired".into(),
                                ));
                            }
                        }
                    };
                    if cancelled_for_shutdown {
                        handle_span.end("shutdown");
                        tracing::info!(
                            job_id = %job.id,
                            attempt = job.attempt,
                            "cancelled handler remains fenced until its lease expires"
                        );
                        claimed += 1;
                        break;
                    }
                    match handle_result {
                        Ok(()) => {
                            handle_span.end("ok");
                            let complete_span = ksefolio_telemetry::JobPhaseSpan::start(
                                ksefolio_telemetry::JOB_PHASE_COMPLETE,
                                Some(&job.kind),
                                Some(job.attempt),
                            );
                            match db.complete_job(job.id, &worker_id, job.attempt).await {
                                Ok(()) => {
                                    complete_span.end("completed");
                                    ksefolio_telemetry::record_job_terminal(&job.kind, "completed");
                                }
                                Err(err) => {
                                    complete_span.end("error");
                                    return Err(err).context("job complete failed");
                                }
                            }
                        }
                        Err(err) => {
                            handle_span.end("failed");
                            tracing::error!(
                                job_id = %job.id,
                                kind = %job.kind,
                                attempt = job.attempt,
                                error = %err,
                                "job failed"
                            );
                            let complete_span = ksefolio_telemetry::JobPhaseSpan::start(
                                ksefolio_telemetry::JOB_PHASE_COMPLETE,
                                Some(&job.kind),
                                Some(job.attempt),
                            );
                            let state = match db
                                .fail_job_with_max(
                                    job.id,
                                    &worker_id,
                                    job.attempt,
                                    &err.to_string(),
                                    max_attempts_for_job_kind(&job.kind),
                                )
                                .await
                            {
                                Ok(state) => state,
                                Err(fail_err) => {
                                    complete_span.end("error");
                                    return Err(fail_err).context("job fail failed");
                                }
                            };
                            if state == JobState::DeadLettered {
                                complete_span.end("dead_lettered");
                                ksefolio_telemetry::record_job_terminal(&job.kind, "dead_lettered");
                                tracing::warn!(job_id = %job.id, "job dead-lettered");
                            } else {
                                complete_span.end("failed");
                                ksefolio_telemetry::record_job_terminal(&job.kind, "failed");
                            }
                        }
                    }
                    claimed += 1;
                }
                if shutdown_requested {
                    tracing::info!("worker stopped after draining in-flight job");
                    break 'worker;
                }
                // Opaque notification outbox → logging or live APNs (env-selected).
                let outbox_result = tokio::select! {
                    _ = &mut shutdown, if !shutdown_requested => {
                        shutdown_requested = true;
                        None
                    }
                    result = drain_notification_outbox(
                        &db,
                        push.as_ref(),
                        &worker_id,
                        lease_seconds,
                    ) => Some(result),
                };
                if let Some(Err(err)) = outbox_result {
                    tracing::warn!(error = %err, "notification outbox drain failed");
                }
                if shutdown_requested {
                    tracing::info!("worker stopped during notification drain");
                    break 'worker;
                }
                if poll_secs == 0 {
                    println!("worker {worker_id}: completed {claimed} job(s)");
                    break;
                }
                if claimed == 0 {
                    tokio::select! {
                        _ = &mut shutdown, if !shutdown_requested => {
                            shutdown_requested = true;
                        }
                        _ = tokio::time::sleep(std::time::Duration::from_secs(poll_secs)) => {}
                    }
                    if shutdown_requested {
                        tracing::info!("worker stopped while idle");
                        break 'worker;
                    }
                }
            }
        }
    }
    Ok(())
}

fn read_private_key_input(path: &Path) -> anyhow::Result<Zeroizing<Vec<u8>>> {
    if path.as_os_str() == "-" {
        use std::io::Read;

        let mut input = Vec::new();
        std::io::stdin()
            .read_to_end(&mut input)
            .context("cannot read private key from stdin")?;
        if input.is_empty() {
            bail!("private key stdin was empty");
        }
        return Ok(Zeroizing::new(input));
    }
    ensure_owner_only_file(path)?;
    std::fs::read(path)
        .map(Zeroizing::new)
        .with_context(|| format!("cannot read private key {}", path.display()))
}

fn read_owner_only_secret(path: &Path) -> anyhow::Result<Zeroizing<String>> {
    ensure_owner_only_file(path)?;
    let value = std::fs::read_to_string(path)
        .with_context(|| format!("cannot read secret file {}", path.display()))?;
    let value = value.trim_end_matches(['\r', '\n']).to_string();
    if value.is_empty() {
        bail!("secret file {} is empty", path.display());
    }
    Ok(Zeroizing::new(value))
}

#[cfg(unix)]
fn ensure_owner_only_file(path: &Path) -> anyhow::Result<()> {
    use std::os::unix::fs::PermissionsExt;

    let metadata =
        std::fs::metadata(path).with_context(|| format!("cannot stat {}", path.display()))?;
    if !metadata.is_file() {
        bail!("{} is not a regular file", path.display());
    }
    let mode = metadata.permissions().mode() & 0o777;
    if mode != 0o600 {
        bail!("{} must have owner-only permissions (0600)", path.display());
    }
    Ok(())
}

#[cfg(not(unix))]
fn ensure_owner_only_file(path: &Path) -> anyhow::Result<()> {
    let metadata =
        std::fs::metadata(path).with_context(|| format!("cannot stat {}", path.display()))?;
    if !metadata.is_file() {
        bail!("{} is not a regular file", path.display());
    }
    Ok(())
}

/// Claim unpublished notification.dispatch outbox rows and deliver via the
/// env-selected push provider (logging by default; APNs when `.p8` env is set).
async fn drain_notification_outbox(
    db: &Db,
    provider: &dyn PushProvider,
    worker_id: &str,
    lease_seconds: i64,
) -> anyhow::Result<()> {
    let claimed = db
        .claim_notification_outbox(worker_id, lease_seconds, 32)
        .await?;
    for claim in claimed {
        let outbox_id = claim.outbox_id;
        let organization_id = claim.organization_id;
        let event_id = claim.event_id;
        let (category, route_token) = db
            .notification_envelope(organization_id, event_id)
            .await
            .context("load notification envelope")?;
        let envelope = NotificationEnvelope::new(event_id, category, route_token);
        let devices = db
            .org_push_devices_for_delivery(organization_id, event_id, provider.name())
            .await?;
        let mut retryable_failure = false;
        let mut last_retryable_error = None;
        for (device_session_id, push_token) in devices {
            if !db
                .renew_notification_outbox_claim(outbox_id, worker_id, claim.attempt, lease_seconds)
                .await?
            {
                anyhow::bail!("notification outbox lease lost");
            }
            let delivery = PushDelivery::new(
                device_session_id,
                push_token,
                envelope.clone(),
                provider.name(),
            );
            match provider.send(&delivery).await {
                Ok(()) => {
                    if let Err(err) = db
                        .record_notification_delivery(
                            organization_id,
                            event_id,
                            device_session_id,
                            provider.name(),
                            NotificationDeliveryStatus::Sent,
                            None,
                        )
                        .await
                    {
                        retryable_failure = true;
                        last_retryable_error = Some(err.to_string());
                        tracing::warn!(
                            %event_id,
                            %device_session_id,
                            error = %err,
                            "notification delivery receipt could not be recorded"
                        );
                    }
                }
                Err(err) => {
                    let status = if err.is_retryable() {
                        retryable_failure = true;
                        last_retryable_error = Some(err.to_string());
                        NotificationDeliveryStatus::Retryable
                    } else {
                        NotificationDeliveryStatus::Permanent
                    };
                    if let Err(record_err) = db
                        .record_notification_delivery(
                            organization_id,
                            event_id,
                            device_session_id,
                            provider.name(),
                            status,
                            Some(&err.to_string()),
                        )
                        .await
                    {
                        retryable_failure = true;
                        last_retryable_error = Some(record_err.to_string());
                        tracing::warn!(
                            %event_id,
                            %device_session_id,
                            error = %record_err,
                            "notification failure receipt could not be recorded"
                        );
                    }
                }
            }
        }
        if retryable_failure && claim.attempt >= NOTIFICATION_OUTBOX_MAX_ATTEMPTS {
            let terminal_error = last_retryable_error
                .as_deref()
                .unwrap_or("notification delivery attempts exhausted");
            db.dead_letter_notification_outbox(outbox_id, worker_id, claim.attempt, terminal_error)
                .await?;
            tracing::error!(
                %event_id,
                %organization_id,
                attempt = claim.attempt,
                "notification outbox dead-lettered after bounded retries"
            );
            continue;
        }
        if retryable_failure {
            tracing::warn!(
                %event_id,
                %organization_id,
                attempt = claim.attempt,
                "notification outbox retained for retry"
            );
            continue;
        }
        db.mark_outbox_published(outbox_id, worker_id, claim.attempt)
            .await?;
        tracing::info!(%event_id, %organization_id, "notification outbox published");
    }
    Ok(())
}

/// Hash of the committed OpenAPI contract, embedded at build time so the
/// server always reports the contract it was built against.
fn contract_hash() -> String {
    let contract = include_str!("../../../../contracts/public-api.openapi.yaml");
    let digest = Sha256::digest(contract.as_bytes());
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

async fn first_shutdown_signal<C, T>(ctrl_c: C, terminate: T)
where
    C: Future<Output = ()>,
    T: Future<Output = ()>,
{
    tokio::pin!(ctrl_c);
    tokio::pin!(terminate);
    tokio::select! {
        _ = &mut ctrl_c => {}
        _ = &mut terminate => {}
    }
}

async fn shutdown_signal() {
    let ctrl_c = async {
        if let Err(error) = tokio::signal::ctrl_c().await {
            tracing::error!(%error, "failed to install Ctrl-C handler");
            std::future::pending::<()>().await;
        }
    };

    #[cfg(unix)]
    let terminate = async {
        match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            Ok(mut signal) => {
                signal.recv().await;
            }
            Err(error) => {
                tracing::error!(%error, "failed to install SIGTERM handler");
                std::future::pending::<()>().await;
            }
        }
    };

    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    first_shutdown_signal(ctrl_c, terminate).await;
    tracing::info!("shutdown signal received");
}

#[cfg(test)]
mod tests {
    use super::first_shutdown_signal;
    use std::future::{pending, ready};
    use std::time::Duration;

    #[tokio::test]
    async fn shutdown_waiter_completes_when_ctrl_c_arrives() {
        tokio::time::timeout(
            Duration::from_millis(50),
            first_shutdown_signal(ready(()), pending()),
        )
        .await
        .expect("ctrl-c should resolve shutdown");
    }

    #[tokio::test]
    async fn shutdown_waiter_completes_when_terminate_arrives() {
        tokio::time::timeout(
            Duration::from_millis(50),
            first_shutdown_signal(pending(), ready(())),
        )
        .await
        .expect("terminate should resolve shutdown");
    }
}
