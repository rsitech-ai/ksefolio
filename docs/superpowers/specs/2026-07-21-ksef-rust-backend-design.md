# KSeF Rust Backend — Production and Open-Source Design

**Status:** Approved design, refined for production and open-source use
**Date:** 2026-07-21
**Scope:** Rust-only backend for native macOS and iPhone applications that synchronize KSeF invoices, import settlement evidence, reconcile payments, and expose receivables/payables workflows.

## 1. Executive decision

The backend will be a **Rust-only modular monolith** deployed as separate API and worker processes from one workspace and one release image. It will use PostgreSQL as the transactional authority, S3-compatible object storage for immutable source documents, and a durable PostgreSQL job/outbox model.

The design is suitable as the foundation of a production system and an open-source project. It is not considered production-ready merely because the architecture is documented. Production readiness is earned by passing the explicit conformance, correctness, security, resilience, and operations gates in section 22.

The shipped backend will not require Python, Java, C#, Node.js, Redis, RabbitMQ, Kafka, or a non-Rust signing sidecar. External infrastructure such as PostgreSQL, object storage, an OIDC identity provider, APNs, and an HSM/KMS is allowed.

## 2. Product goal

Provide a trustworthy cash-control backend that:

1. Synchronizes all invoices visible to an organization through KSeF.
2. Preserves immutable source XML and KSeF metadata.
3. Normalizes invoices into a searchable domain model.
4. Models originals, corrections, advances, final invoices, and their economic balance.
5. Imports bank and accounting settlement evidence.
6. Reconciles payments deterministically and explains every match.
7. Distinguishes paid/unpaid state from due/overdue state and from verification confidence.
8. Supports native macOS and iPhone clients through a stable, versioned REST API.
9. Supports both managed multi-tenant hosting and practical self-hosting.

## 3. Non-goals for the first production release

- Issuing invoices to KSeF.
- Initiating bank payments.
- Becoming an AISP or implementing direct bank connectivity without a regulated partner.
- General bookkeeping, tax calculation, payroll, inventory, or a full ERP.
- OCR-first ingestion.
- Machine-learning decisions that silently alter settlement state.
- Runtime-loaded native Rust plugins; Rust has no stable native ABI.
- Microservices.
- Full event sourcing.

## 4. Principles

### 4.1 Correctness over cleverness

Invoice identity, monetary balance, checkpoint movement, and settlement allocation must be deterministic, auditable, and idempotent.

### 4.2 Raw source plus canonical model

Every imported document has two representations:

- An immutable raw representation: source bytes, content hash, KSeF envelope metadata, source context, and retrieval timestamp.
- A versioned canonical representation used by search, reporting, and reconciliation.

Parser improvements may rebuild canonical data from immutable raw documents without altering the source record.

### 4.3 Append-only financial decisions

Payment allocations and manual settlements are recorded as append-only ledger events with explicit reversal events. Current state is materialized from that ledger. History is never erased by editing an allocation in place.

### 4.4 Ports and adapters

KSeF transport, signing keys, object storage, identity, bank formats, notifications, and persistence sit behind narrow traits. Domain crates do not depend on Axum, SQLx, XML, or cloud SDKs.

### 4.5 One deployable system, isolated responsibilities

The codebase is one modular monolith, but API serving, background work, migrations, and diagnostics run as separate roles. This retains transactional simplicity without forcing all workloads into one process.

### 4.6 Secure and private defaults

No production telemetry is enabled without configuration. No invoice XML, bank titles, NIP, IBAN, certificate content, access tokens, or private-key material enters ordinary logs.

## 5. Architecture

```text
┌──────────────────────────────────────────────┐
│ SwiftUI macOS app        SwiftUI iPhone app  │
└───────────────────────┬──────────────────────┘
                        │ HTTPS REST/JSON + SSE
┌───────────────────────▼──────────────────────┐
│ ksef-server api                              │
│ Axum, OIDC/session auth, invoices, dashboard,│
│ bank imports, reconciliation review, audit   │
└───────────────────────┬──────────────────────┘
                        │
              ┌─────────▼─────────┐
              │ PostgreSQL        │
              │ domain data       │
              │ durable jobs      │
              │ transactional     │
              │ outbox + RLS      │
              └─────────┬─────────┘
                        │
┌───────────────────────▼──────────────────────┐
│ ksef-server worker                           │
│ KSeF auth/sync, archive processing, FA(3),   │
│ bank parsing, reconciliation, notifications  │
└──────────────┬──────────────────┬─────────────┘
               │                  │
          KSeF API        S3-compatible storage
```

The release contains:

```text
ksef-server api
ksef-server worker
ksef-server migrate
ksef-server doctor
ksef-server bootstrap
ksefctl
```

The API and worker normally run as separate containers or systemd services from the same signed image.

## 6. Deployment profiles

### 6.1 Community single-node

- One API process.
- One worker process.
- PostgreSQL.
- MinIO or another S3-compatible store.
- Generic OIDC provider or documented development identity mode.
- Docker Compose reference deployment.

This profile targets pilots and small self-hosted installations. It is not an SQLite mode; using PostgreSQL everywhere avoids a second consistency model.

### 6.2 Production high-availability

- Multiple stateless API replicas.
- Multiple workers with leased jobs.
- Managed PostgreSQL with point-in-time recovery.
- Versioned object storage with lifecycle rules.
- External OIDC.
- KMS/HSM or PKCS#11-backed signing.
- Central OpenTelemetry collector.
- Separate migration job.

### 6.3 Managed multi-tenant

Uses the same binaries and schema as self-hosting. Commercial integrations and hosted operations are configuration and deployment concerns, not a closed fork of the core domain.

## 7. Rust workspace

```text
ksef-rust-backend/
├── Cargo.toml
├── Cargo.lock
├── rust-toolchain.toml
├── deny.toml
├── README.md
├── CONTRIBUTING.md
├── GOVERNANCE.md
├── SECURITY.md
├── CODE_OF_CONDUCT.md
├── ROADMAP.md
├── CHANGELOG.md
├── LICENSE
├── migrations/
├── openapi/
│   ├── public-api/
│   └── ksef/
├── schemas/
│   ├── auth-token-request/
│   └── fa3/
├── apps/
│   ├── server/
│   └── ksefctl/
├── crates/
│   ├── domain/
│   ├── application/
│   ├── api-contract/
│   ├── api-server/
│   ├── identity/
│   ├── tenancy/
│   ├── persistence/
│   ├── job-runner/
│   ├── outbox/
│   ├── ksef-contract/
│   ├── ksef-client/
│   ├── ksef-xades/
│   ├── ksef-sync/
│   ├── invoice-parser/
│   ├── bank-import-core/
│   ├── bank-import-camt053/
│   ├── bank-import-mt940/
│   ├── bank-import-csv/
│   ├── reconciliation/
│   ├── object-storage/
│   ├── notifications/
│   ├── telemetry/
│   └── test-support/
├── docs/
│   ├── architecture/
│   ├── operations/
│   ├── user/
│   └── adr/
├── fuzz/
└── tests/
    ├── fixtures/
    ├── contract/
    ├── integration/
    └── e2e/
```

First-party crates use Rust 2024 edition and `#![forbid(unsafe_code)]`. Any future need for unsafe code requires a dedicated crate, an ADR, a security review, and explicit workspace policy exemption.

## 8. Public extension model

The open-source project exposes stable Rust traits for extension, but does not promise a dynamic native plugin ABI.

Initial extension surfaces:

```rust
pub trait BankStatementParser: Send + Sync {
    fn format_id(&self) -> &'static str;
    fn detect(&self, input: &[u8]) -> DetectionScore;
    fn parse(&self, input: &[u8], profile: &ImportProfile)
        -> Result<ParsedStatement, ImportError>;
}

pub trait SigningProvider: Send + Sync {
    async fn certificate_chain(&self, key_ref: &KeyRef)
        -> Result<CertificateChain, SigningError>;
    async fn sign_digest(&self, request: SignDigestRequest)
        -> Result<SignatureBytes, SigningError>;
}

pub trait ObjectRepository: Send + Sync {
    async fn put_immutable(&self, object: ImmutableObject)
        -> Result<ObjectRef, StorageError>;
    async fn get(&self, object: &ObjectRef)
        -> Result<ByteStream, StorageError>;
}
```

Official adapters compile into the server. Third-party parser crates may be added through Cargo features or downstream builds. A WASI component plugin system is a possible later design, but is deliberately excluded until a real ecosystem requires runtime extensions.

## 9. Identity and sessions

The server supports generic OpenID Connect rather than Apple-only authentication.

- Native clients use Authorization Code with PKCE.
- Sign in with Apple is a supported OIDC configuration, not a hard-coded identity architecture.
- Self-hosters may use Keycloak, Authentik, Entra ID, or another compliant provider.
- Provider tokens are validated and exchanged for short-lived application access tokens plus rotating, device-bound refresh tokens.
- Refresh-token reuse revokes the token family.
- Sessions can be listed and remotely revoked.
- OIDC discovery HTTP clients must not follow redirects, reducing SSRF exposure.

A development identity mode is available only when explicitly enabled and refuses to start in the production environment profile.

## 10. Tenancy and authorization

Every tenant-owned row contains `organization_id`. Defense in depth includes:

1. Application-layer authorization on every use case.
2. PostgreSQL row-level security.
3. `SET LOCAL app.organization_id` inside every tenant transaction.
4. Organization-scoped object-store paths and encryption context.
5. Cross-tenant negative tests in CI.

Initial roles:

```text
Owner
Administrator
Accountant
Reviewer
Viewer
```

Permissions are capability-based internally. Roles map to capabilities so future custom roles do not require rewriting authorization logic.

## 11. KSeF contract management

The official KSeF OpenAPI document and XML schemas are pinned by version and SHA-256 hash.

A scheduled compatibility workflow:

1. Fetches the official OpenAPI and XSD sources.
2. Compares hashes with the pinned versions.
3. Generates candidate Rust bindings using a Rust OpenAPI generator.
4. Runs schema and contract tests.
5. Opens a machine-generated pull request describing the change.
6. Never auto-merges external contract changes.

KSeF response models tolerate unknown fields. Requests generated by our code remain strict.

The repository maintains a compatibility matrix:

```text
backend release | KSeF API | AuthTokenRequest | FA schema | TEST | DEMO | PRD
```

As of this design date, KSeF API 2.6.1 is the latest documented production release. The design assumes further change and treats contract monitoring as a permanent operational function.

## 12. Phase 0: pure-Rust KSeF conformance gate

No broad product implementation begins before this gate passes.

Required proof:

1. Generate AuthTokenRequest 2.1.
2. Produce a pure-Rust XAdES signature accepted by KSeF TEST.
3. Support certificate-chain embedding and the exact algorithms accepted by KSeF.
4. Complete asynchronous authentication and token refresh.
5. Fetch and select KSeF public keys by `publicKeyId`.
6. Start an encrypted invoice export.
7. Poll status with correct retry behavior.
8. Download, hash-check, decrypt, reconstruct, and unpack both ZIP and TarGz packages.
9. Parse `_metadata.json` and at least a representative FA(3) corpus.
10. Demonstrate HWM continuation for normal and truncated exports.
11. Demonstrate HTTP 429 handling with `Retry-After`.
12. Capture and expose `X-System-Warning` without treating it as success or failure.

If the candidate XAdES crate fails interoperability, the project implements the minimal KSeF-specific XAdES profile inside the isolated `ksef-xades` crate. The rest of the system depends only on the internal signer trait.

A young third-party XAdES crate may be evaluated, but it is not trusted solely because it verifies its own output. KSeF TEST acceptance, independent digest verification, and golden-vector comparison are mandatory.

## 13. KSeF credential design

Database records contain metadata and opaque key references only:

```text
credential_id
organization_id
certificate_serial
certificate_fingerprint
subject
valid_from
valid_until
provider_kind
provider_key_reference
status
created_at
rotated_at
revoked_at
```

Supported signing providers:

- In-memory test key for unit tests.
- Local encrypted key for development and explicitly accepted small self-hosted deployments.
- PKCS#11/HSM provider for production.
- Cloud KMS provider when its signing primitives match the required certificate and algorithm profile.

Private keys are never returned through the public API, stored in logs, included in database backups as plaintext, or sent to the Apple clients. Sensitive buffers use zeroization where practical.

Certificate expiry, suspension, revocation, and loss of KSeF permission produce visible operational alerts.

## 14. Incremental KSeF synchronization

Each KSeF context maintains an independent checkpoint for every relevant subject role:

```text
Seller
Buyer
ThirdSubject
AuthorizedSubject
```

Synchronization uses `PermanentStorage`, the HWM restriction, and contiguous windows. TarGz is preferred when available, with ZIP retained for compatibility.

Workflow:

```text
acquire per-context advisory lock
  → load checkpoint
  → authenticate or refresh
  → create encrypted export
  → persist external reference
  → poll operation
  → download all parts
  → verify hashes and size limits
  → decrypt and reassemble
  → safely unpack
  → parse package metadata
  → persist raw objects
  → parse canonical invoices
  → commit invoices + next checkpoint atomically
  → enqueue reconciliation through outbox
```

Continuation rule:

- If the package is truncated, continue from `LastPermanentStorageDate`.
- Otherwise continue from `PermanentStorageHwmDate`.

Database uniqueness by `(organization_id, ksef_number)` provides the final deduplication barrier.

The checkpoint advances only after all required package data is durably represented. Raw objects use content-addressed immutable keys. Objects are written and hash-verified before the database transaction references them; a reconciler removes unreferenced orphan objects and alerts on any missing referenced object. This avoids pretending that PostgreSQL and object storage share a distributed transaction. Parser failures are quarantined rather than silently skipped. A failed item does not disappear from the synchronization history.

## 15. Archive and XML safety

All KSeF and imported files are untrusted input.

Controls include:

- Streaming downloads and bounded buffers.
- Maximum encrypted part size, total archive size, decompressed size, file count, XML depth, text-node size, and parse duration.
- ZIP/Tar path traversal rejection.
- Symbolic-link and hard-link rejection.
- Duplicate archive-entry policy.
- XML DTD, external entities, processing instructions, and network access disabled.
- Hash verification before canonical persistence.
- Quarantine storage for malformed inputs.
- Fuzzing for archive readers, XML parsers, metadata parsers, CAMT, MT940, and CSV mappings.

## 16. Invoice model

Core entities:

```text
Invoice
InvoiceParty
InvoiceLine
InvoicePaymentTerm
InvoiceBankAccount
InvoiceReference
InvoiceDocumentRelation
InvoiceEconomicGroup
RawDocument
ParserRun
```

The legal document graph and the economic group are separate concepts. Originals and corrections remain immutable individual documents.

```text
economic_document_balance = signed sum of documents in the group
open_balance = economic_document_balance
             - confirmed bank allocations
             - confirmed manual settlements
```

Amounts use PostgreSQL `NUMERIC` and Rust `Decimal`; binary floating point is forbidden for monetary logic. Currency is a validated domain type rather than an arbitrary string.

## 17. Banking and import framework

Initial official parsers:

- ISO 20022 CAMT.053.
- MT940.
- Configurable CSV profiles.

Every import is idempotent and reversible. The original file is retained with a hash. Transactions receive a stable source fingerprint derived from source account, booking date, value date, amount, currency, bank reference, and normalized source fields.

Import workflow:

```text
upload to quarantine
  → detect format
  → parse with resource limits
  → validate account/currency/date consistency
  → preview warnings
  → commit import atomically
  → enqueue reconciliation
```

A duplicate import never duplicates transactions. Reversing an import creates reversal records and recalculates affected settlement state without deleting audit history.

## 18. Settlement ledger and reconciliation

Authoritative settlement evidence is represented by append-only events:

```text
BankPaymentAllocated
BankPaymentAllocationReversed
ManualSettlementRecorded
ManualSettlementReversed
RefundAllocated
RefundAllocationReversed
```

Current invoice settlement state is a materialized projection.

### 18.1 Candidate signals

- Exact KSeF number.
- Exact collective identifier.
- Normalized invoice number.
- Counterparty NIP.
- Counterparty IBAN.
- Counterparty name.
- Transfer direction.
- Currency.
- Amount and current open balance.
- Booking/value date relative to issue and due dates.
- Historical confirmed mapping rules.

### 18.2 Allocation patterns

- One payment to one invoice.
- One payment to multiple invoices.
- Multiple payments to one invoice.
- Partial payment.
- Overpayment.
- Refund or chargeback.
- Cash, card, compensation, or netting through manual evidence.
- Corrections and credit balances.

### 18.3 Explainability

Every candidate stores its feature values, score contribution, engine version, and explanation. The score recommends an action; it is not accounting truth.

Auto-confirmation is restricted to explicit deterministic policies configured by an organization. All other suggestions enter the review queue.

### 18.4 Invariants

- Confirmed allocations cannot exceed the available bank transaction value except through an explicit overpayment model.
- A transaction value is conserved across allocations and reversals.
- Re-running the same engine version on identical inputs is deterministic.
- A correction never mutates the original document.
- Absence of payment evidence may yield `unverified`, not automatically `unpaid`, when account coverage is incomplete.

## 19. Durable jobs and outbox

PostgreSQL provides the initial durable scheduler and queue using row leases and `FOR UPDATE SKIP LOCKED`.

Core tables:

```text
jobs
job_attempts
worker_leases
scheduled_tasks
outbox_events
dead_letter_jobs
```

Job states:

```text
pending
running
waiting_external
retry_scheduled
completed
dead_lettered
cancelled
```

Requirements:

- Every job has an idempotency key.
- External operation references are persisted before polling.
- Leases expire safely after worker death.
- Backoff includes jitter and honors upstream `Retry-After`.
- Per-organization and per-KSeF-context concurrency limits prevent noisy-neighbor behavior.
- Poison jobs enter a dead-letter queue with safe diagnostics.
- Business state and outbox events commit in one database transaction.

Kafka or another broker may be added only after measured throughput or integration requirements justify it.

## 20. Public HTTP API

The API is versioned under `/v1`, documented through OpenAPI, and used to generate the Swift client.

Standards:

- `application/problem+json` errors with stable error codes and trace IDs.
- Cursor pagination.
- Idempotency keys for retryable mutations.
- ETags or version fields for optimistic concurrency on review decisions.
- UTC timestamps in RFC 3339.
- Decimal monetary amounts serialized as strings.
- Explicit organization context in the authenticated session, never trusted from an arbitrary request header alone.

Primary resources:

```text
/v1/auth/*
/v1/organizations/*
/v1/ksef-connections/*
/v1/sync-runs/*
/v1/invoices/*
/v1/bank-imports/*
/v1/bank-transactions/*
/v1/reconciliation/*
/v1/settlements/*
/v1/dashboard/*
/v1/audit-events/*
/v1/system/health
```

Long-running import and synchronization progress is exposed through polling plus Server-Sent Events. The server does not require WebSockets for the initial release.

## 21. Security and privacy

### 21.1 Threat model priorities

- Theft or misuse of KSeF signing credentials.
- Cross-tenant invoice or bank-data disclosure.
- Forged settlement evidence.
- Malicious XML/archive input.
- SSRF through OIDC or external URLs.
- Dependency and CI supply-chain compromise.
- Token theft and replay.
- Privilege escalation through role or organization switching.
- Sensitive data leakage through logs, metrics, traces, crash dumps, or support bundles.

### 21.2 Controls

- Least-privilege KSeF access: read-only in the initial product.
- HSM/KMS/PKCS#11-compatible signing boundary.
- Envelope encryption for software-held credentials.
- TLS everywhere outside local development.
- Rotating device refresh tokens and session revocation.
- RLS and negative authorization testing.
- Immutable audit chain with periodic integrity checkpoints.
- Secret redaction at serialization and tracing boundaries.
- Strict outbound network allow-list in hardened deployments.
- Dependency policy through `cargo-deny`, vulnerability scanning, and review of cryptographic dependencies.
- Rootless container, read-only filesystem, dropped Linux capabilities, and explicit writable mounts.
- Configurable retention and deletion policies with legal-hold capability.
- User data export and account-deletion workflows that preserve legally required organization records while removing unnecessary identity data.

A public `SECURITY.md` defines private vulnerability reporting and response expectations. Security advisories are issued for affected releases.

## 22. Production-readiness gates

The project may call a release production-ready only after all gates pass.

### Gate A — KSeF conformance

- Pure-Rust XAdES accepted by KSeF TEST.
- Authentication, refresh, public-key rotation, export, HWM, truncation, TarGz, ZIP, 429, and system warnings covered by automated contract tests.
- Compatibility matrix published.

### Gate B — financial correctness

- Money, corrections, allocation conservation, import idempotency, and checkpoint invariants proven by unit and property tests.
- Golden corpus reviewed by an accountant familiar with Polish invoices.
- No unresolved high-severity parser or reconciliation defects.

### Gate C — security

- Repository threat model complete.
- Independent security review of XAdES, key handling, tenancy, archive/XML parsing, auth, and settlement mutation paths.
- Cross-tenant test suite passes.
- No known critical or high dependency vulnerability without documented mitigation.
- Secret-redaction tests pass.

### Gate D — resilience and recovery

- Worker-kill tests prove lease recovery and idempotency.
- Database failover and object-store transient failure tests pass.
- Backup restore is tested with documented RPO/RTO targets.
- A full KSeF resynchronization from a historical checkpoint is rehearsed.

### Gate E — operations

- Dashboards, alerts, runbooks, health checks, migration rollback/forward strategy, certificate-expiry alerting, and incident procedures exist.
- Load tests meet defined service targets.
- Upgrade from the previous supported release is rehearsed.

### Gate F — open-source release quality

- License and REUSE checks pass.
- Public API SemVer check passes.
- SBOM, checksums, signatures, and provenance accompany artifacts.
- Installation, upgrade, backup, restore, contribution, and architecture documentation are complete in English and Polish for user-facing material.

## 23. Service targets

Initial engineering targets, not contractual guarantees:

- Normal KSeF synchronization lag: below 30 minutes when KSeF is healthy and limits permit.
- API p95 for indexed list/detail reads: below 300 ms at the reference workload.
- No invoice skipped after a successfully acknowledged KSeF export.
- No duplicate settlement event after retry.
- Community single-node recovery target: documented and tested restore from the latest backup.
- Managed profile target: RPO of 15 minutes and RTO of 2 hours, subject to the chosen infrastructure.

Reference workloads and hardware are published with benchmarks so numbers remain reproducible.

## 24. Testing strategy

### 24.1 Every pull request

- `cargo fmt --check`.
- Clippy with warnings denied.
- Unit tests and doctests.
- SQLx offline query metadata validation.
- Migration linting.
- License and dependency-policy checks.
- Secret scan.

### 24.2 Main branch and scheduled checks

- Integration tests with PostgreSQL and S3-compatible storage.
- KSeF mock contract suite.
- KSeF TEST smoke suite on protected credentials.
- Property tests for monetary and checkpoint invariants.
- Fuzz targets for XML, archives, and bank formats.
- Miri on pure domain crates where practical.
- Concurrency model tests for leases and outbox processing.
- Coverage reporting with risk-based thresholds rather than a misleading global percentage alone.
- OpenSSF Scorecard.

### 24.3 Release checks

- Reproducible clean build.
- Database upgrade rehearsal from every supported previous minor release.
- API SemVer compatibility check for published crates.
- Container vulnerability scan.
- SBOM generation.
- Signed binaries and OCI images.
- SLSA provenance.
- End-to-end KSeF TEST run.

## 25. Open-source governance

### 25.1 License

The project is licensed under **Apache-2.0**, retaining explicit patent
language. Contributions use Developer Certificate of Origin sign-off rather
than a broad contributor license agreement.

### 25.2 Community files

- `CONTRIBUTING.md` with local setup and test tiers.
- `GOVERNANCE.md` with maintainer roles and decision process.
- `SECURITY.md` with private disclosure.
- `CODE_OF_CONDUCT.md`.
- Issue and pull-request templates.
- Public roadmap and changelog.
- Architecture Decision Records.
- RFC process for public APIs, storage changes, cryptography, and compatibility breaks.

### 25.3 Stability policy

- Semantic Versioning for public crates and HTTP API contracts.
- Documented MSRV; MSRV increases only in a minor release and are announced.
- Database migrations are forward-compatible across a documented rolling-upgrade window.
- Deprecations remain for at least one minor release unless security requires immediate removal.
- Experimental crates and APIs are clearly marked and excluded from compatibility promises.

### 25.4 Documentation and examples

- English developer documentation.
- Polish and English operator/user documentation.
- Synthetic KSeF and banking fixtures only; no real taxpayer data in the repository.
- A deterministic KSeF mock server and example deployment.
- Architecture diagrams generated from source.
- “Not an official Ministry of Finance product” notice.

## 26. Supply-chain and release design

- Protected branches and required reviews.
- Minimal GitHub Actions permissions.
- Actions pinned to immutable commit SHAs.
- OpenSSF Scorecard monitoring.
- `cargo-deny`, vulnerability audit, and dependency update automation.
- SPDX-compatible licensing metadata and REUSE compliance.
- SBOM for binaries and images.
- Signed release artifacts and OCI images using keyless OIDC signing where possible.
- SLSA 1.2 provenance for published artifacts.
- Multi-architecture Linux images for `amd64` and `arm64`.
- Release candidates deployed to DEMO/TEST before stable release.

## 27. Observability and supportability

- Structured logs with trace and organization correlation IDs, but no raw financial data.
- OpenTelemetry traces and metrics.
- `/health/live`, `/health/ready`, and dependency-specific diagnostics.
- KSeF metrics: auth failures, sync lag, export duration, package size, HWM movement, rate limits, warnings, quarantines.
- Reconciliation metrics: unmatched transactions, suggestion acceptance, auto-match precision from reversals, stale review items.
- Job metrics: queue depth, lease age, retries, dead letters.
- `ksef-server doctor` validates configuration, database, object storage, OIDC discovery, clock skew, certificate validity, and KSeF reachability without exposing secrets.
- Support bundles are opt-in, redacted, reviewable before export, and exclude raw invoices by default.

## 28. Backup, restore, and data lifecycle

- PostgreSQL point-in-time recovery for production deployments.
- Versioned object storage and deletion protection.
- Database/object consistency reconciler detects missing or orphaned objects.
- Restore runbook verifies hashes and rebuilds projections.
- Raw source retention is configurable by organization policy and applicable law.
- Canonical invoice data can be rebuilt from retained raw documents.
- Settlement events and audit history have separate retention controls from operational logs.

## 29. Implementation sequence

### Phase 0 — conformance spike

Pure-Rust XAdES, KSeF authentication, encrypted export, archive processing, and HWM proof.

### Phase 1 — platform foundation

Workspace, configuration, API/worker roles, PostgreSQL, migrations, OIDC, tenancy, RLS, jobs, outbox, storage, telemetry, CI, and Docker Compose.

### Phase 2 — invoice synchronization

KSeF client, credentials, contract watcher, checkpoints, exports, package processing, raw storage, FA(3) parsing, corrections, and invoice API.

### Phase 3 — banking and settlement

CAMT.053, MT940, CSV profiles, import preview, transaction storage, append-only settlement ledger, deterministic reconciliation, and review API.

### Phase 4 — operations and native-client support

Dashboard projections, SSE, APNs, certificate alerts, generated Swift client, admin CLI, runbooks, backups, performance tests, and production hardening.

### Phase 5 — ecosystem

Published extension crates, community fixtures, additional bank/accounting adapters, localization, governance maturity, and stable self-hosted releases.

## 30. Key risks and mitigations

| Risk | Mitigation |
|---|---|
| Pure-Rust XAdES ecosystem is immature | Phase 0 gate; isolated signer trait; independent digest verification; KSeF TEST as interoperability oracle |
| KSeF contract changes | Pinned contracts, scheduled diff workflow, compatibility matrix, tolerant response parsing |
| Incorrect “paid” conclusions | Separate evidence, payment, due, and verification states; append-only ledger; explicit coverage status |
| Cross-tenant disclosure | RLS, application authorization, organization-scoped storage, negative tests |
| Archive/XML attacks | Streaming limits, safe extraction, disabled external entities, fuzzing |
| Duplicate or skipped invoices | HWM rules, persistent external references, idempotent jobs, uniqueness constraints, checkpoint atomicity |
| Community extension breaks core stability | Narrow public traits, SemVer checks, no dynamic native ABI, experimental namespace |
| Operational complexity | Modular monolith, PostgreSQL queue/outbox, one release image, documented single-node profile |
| Supply-chain compromise | Pinned CI actions, Scorecard, signed artifacts, SBOM, SLSA provenance, dependency policy |

## 31. Acceptance criteria for the design

The design is accepted when the project commits to all of the following:

1. Rust-only shipped backend and signing path.
2. Phase 0 KSeF/XAdES conformance before broad implementation.
3. Modular monolith with API and worker roles.
4. PostgreSQL, RLS, durable jobs, and transactional outbox.
5. Immutable raw documents and append-only settlement events.
6. Generic OIDC with native PKCE support.
7. Explainable deterministic reconciliation in V1.
8. Community and HA deployment profiles from one codebase.
9. Apache-2.0 licensing, DCO, public governance, and stable extension traits.
10. Explicit production-readiness gates and signed, provenance-bearing releases.

## Appendix A — External technical references

- Ministry of Finance KSeF API repository and integration guide: <https://github.com/CIRFMF/ksef-api>
- KSeF API changelog: <https://github.com/CIRFMF/ksef-api/blob/main/api-changelog.md>
- KSeF incremental invoice retrieval guidance: <https://github.com/CIRFMF/ksef-api/blob/main/pobieranie-faktur/przyrostowe-pobieranie-faktur.md>
- Rust `openidconnect` documentation: <https://docs.rs/openidconnect/latest/openidconnect/>
- Rust `progenitor` OpenAPI client generator: <https://docs.rs/progenitor/latest/progenitor/>
- OpenSSF Scorecard: <https://securityscorecards.dev/>
- SLSA specification: <https://slsa.dev/spec/v1.2/>
- REUSE licensing specification: <https://reuse.software/spec/>
