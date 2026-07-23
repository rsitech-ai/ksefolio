# KSeFolio Roadmap

Milestones **M0–M5** follow the approved backend and Apple client
specifications summarized in the
[spec coverage matrix](docs/architecture/spec-coverage-matrix.md) and the
[current specification status](docs/specification/status.md).
Status reflects the current reviewed source candidate.
Historical wave SHAs remain attached to their individual evidence rows.

**Gate A** is **Blocked:external live-proof**. The offline authentication,
encrypted multipart export, and HWM flow is implemented. KSeF TEST permits a
synthetic NIP and locally held self-signed TEST certificate; the remaining
blocker is provisioning a TEST credential and archiving live XAdES acceptance
plus encrypted multipart export/HWM evidence. See
[ksef-test-gate.md](docs/operations/ksef-test-gate.md) and
[gate-a-ksef-test.md](docs/evidence/gate-a-ksef-test.md). Offline unit/fixture
hardening and mock-transport sync proofs are **not** Gate A evidence.

**Not production-ready** until Gate A clears, an independent security review is archived, and SLSA/provenance + release-evidence gates land (M4/M5). Evidence stubs (not passes): [docs/evidence/](docs/evidence/README.md).

| Milestone | Intent | Status |
|---|---|---|
| **M0** Contributor preview | Buildable monorepo, health API, Compose stack, Apple shells, governance | **Shipped** |
| **M1** KSeF technical preview | Pure-Rust XAdES, HWM sync, durable checkpoints, compatibility report | **Blocked (Gate A)** — offline ready; live TEST unproven |
| **M2** Financial preview | FA(3), bank imports, settlement ledger, client sync API | **Shipped** |
| **M3** Native preview | Mac/iPhone auth, offline cache, core product surfaces, baseline a11y/l10n | **Partial** — core workflows + privacy mode + LocalAuth gate + Mac menus/multi-window + a11y/EN-PL chrome baselines shipped; full VoiceOver + full PL/EN audit open ([checklist](docs/apple/accessibility-checklist.md)) |
| **M4** Release candidate | FM/Core ML gates, security/resilience/ops evidence, SBOM/signing/provenance | **Partial** — docs/scaffolding; production evidence archive **not-started** |
| **M5** Stable 1.0 | Every production-readiness gate evidenced in `release-evidence/` / `docs/evidence/` | **Not started** |

## M0 — Contributor preview

**Status: Shipped**

- Monorepo builds on Linux and macOS (Rust workspace + Apple packages/shells).
- Rust health / ready API and worker run locally; `doctor` diagnostics present.
- iPhone and Mac shells build with Swift 6 strict concurrency.
- Community Docker Compose: PostgreSQL, MinIO, server, worker, mock OIDC.
- Governance: Apache-2.0, NOTICE, SECURITY, CONTRIBUTING, CODEOWNERS,
  issue/PR templates, and CI workflows.

## M1 — KSeF technical preview

**Status: Blocked on Gate A**

Shipped offline / synthetic:

- Pure-Rust XAdES (exclusive C14N, SHA-256/RSA-SHA256, chain embed) with golden/independent verify.
- Auth state machine, export start/poll/download fixtures, ZIP/tar quarantine, HWM property tests.
- Live sync seam (`try_execute_live_ksef_sync`) with mock-transport success/failure/HWM proofs; worker skips `no_credentials` without env/creds.
- Credential metadata API without exposing private keys; contract digests pinned.

Still required for Gate A (do not claim):

- Official KSeF TEST acceptance of AuthTokenRequest 2.1 XAdES.
- Live encrypted export + HWM against PermanentStorage with redacted compatibility report.

## M2 — Financial preview

**Status: Shipped**

- FA(3) invoices and corrections queryable (typed `correctionOf`/`correctedBy` on detail; FA3 DaneFaKorygowanej live-sync links); raw source download gated and audited.
- CAMT.053, MT940, and profile-driven CSV imports idempotent; object store (local FS / MinIO).
- Settlement ledger with append-only reverse; explainable reconciliation; no floating-point money at boundaries.
- Credit-note settlement: per-document signed open toward zero; bank credits blocked on credit notes; peer isolation (no peer mutation when settling one side of a correction pair).
- Bootstrap, change cursor, SSE hints, resource versions, idempotent review / requeue mutations.
- Jobs RLS, notification outbox, audit events, sync-runs, aging + cash-flow reports, org members, privacy export/deletion-request.

## M3 — Native preview

**Status: Partial**

Shipped:

- Mac/iPhone: OIDC/PKCE + Keychain, organization switching, encrypted offline cache, MutationQueue.
- Overview, invoices (+ raw source + typed correction links + Linked filter + pair-exposure open summary), bank import/transactions, reconciliation review, settlement reverse, Operations sync health.
- SSE-loss recovery: `SSEWakeCoordinator` backoff reconnect + durable change-cursor poll fallback; degraded-sync indicator on Operations / invoice status line.
- Privacy mode (AppStorage): masks amounts/counterparties on Overview, invoice lists, invoice detail, bank transactions (including remittance free-form), reports, Review inbox+detail (including bank Remittance comparison lines), mutation-editor display context (manual/split/combine open/available/counterparty/totals), and widget snapshots; iPhone app-switcher obscuring when enabled (§§9.1, 29.4). Working amount TextFields in editors stay unmasked (required to submit).
- LocalAuthentication gate for high-risk mutations (confirm/reject, manual settlement, reverse, import reverse, deletion, raw XML) with passcode fallback; simulator skip; org `requireLocalAuthForSensitiveActions` (default true) forces the gate — user Settings opt-out only when policy allows (§§9.4, 29.3).
- macOS menus: ⌘K search focus, ⌘R org refresh, ⇧⌘R reconciliation inbox, ⌥⌘I open selected invoice in a new window (§8.8); shortcuts listed in Settings / Help.
- macOS multi-window: typed `WindowGroup` for invoice (`InvoiceID`) and reconciliation (`SuggestionID`) detail; reconciliation window shows side-by-side bank vs invoice comparison with deterministic evidence chips; confirm/reject reuse LocalAuth + MutationQueue via shared `AppEnvironment` (§§8.1, 8.6, 8.9).
- One-to-many split allocation: `POST /v1/settlements/allocations` (line amounts must sum exactly to bank `available_amount`; over-allocation rejected; Idempotency-Key + expected bank/invoice versions) + macOS-primary `SplitAllocationEditorView` via LocalAuth + MutationQueue (Decimal-only).
- Many-to-one combine allocation: `POST /v1/settlements/allocations/combine` (each source amount equals that bank `available_amount`; total ≤ invoice open; Idempotency-Key + expected versions + audit) + macOS `CombineAllocationEditorView` multi-select unmatched bank txs via LocalAuth + MutationQueue.
- Explicit overpayment (§18.2): `allowOverpayment` on manual/split/combine; `payment_state=overpaid`, `excess_amount` on settlement events; silent over-allocation rejected.
- Partial payment (§18.2): confirm accepts optional `amount` (≤ min(available, open)); bank `available_amount` reduced by allocated only; invoice may stay `partiallyPaid`. Reconciliation detail amount field + split/combine line amounts.
- Bank transaction classify (§8.6): `POST /v1/bank-transactions/{id}/classify` (duplicate/irrelevant/other + note; Idempotency-Key; zeros available_amount; cancels pending suggestions; audit + change_log) + Apple classify on bank list / recon via LocalAuth + MutationQueue.
- FX mismatch advisory: `FX_MISMATCH` feature (0 pts) when bank currency ≠ invoice currency; confirm/allocate blocked; no auto-convert; Apple recon inbox/detail surfaces advisory and disables confirm.
- Advisory deterministic anomaly indicators (`4b2f91c`): rule-based recon badges (currency / amount outlier / duplicate remittance); policy deny-wins; never mutates candidates, amounts, or settlements (not an ML-quality claim).
- Deterministic search / App Intents / privacy-safe widget targets;
  opportunistic background refresh; retention prune + remote revoke wipe.
  Widget distribution remains disabled until the host and extension share a
  provisioned App Group and pass a signed cross-process snapshot smoke.
- Support bundles (redacted) and client policy management surfaces.

Open:

- Full Polish/English localization and VoiceOver / keyboard / reduced-motion baseline audit — verification map: [docs/apple/accessibility-checklist.md](docs/apple/accessibility-checklist.md); **main-screen A11y foundation wave Partial** (Invoice detail / Banking / Review / Overview / Operations / Settings / Reports / Members; Members content `01df890`; prior Reports `a39bd18`; [wave table](docs/architecture/spec-coverage-matrix.md#main-screen-a11y-foundation-wave-2026-07-22); [voiceover-audit.md](docs/evidence/voiceover-audit.md); walks empty — **not** VoiceOver Done / §40.4); **main-screen A11y hints EN/PL l10n wave Partial** (closed foundation hints/labels catalogued through Reports + Members; [wave table](docs/architecture/spec-coverage-matrix.md#main-screen-a11y-hints-enpl-l10n-wave-2026-07-22) — **not** VoiceOver Done / full l10n); **shell deep-link unavailable EN/PL l10n wave Partial** (bank-tx unavailable + synchronize-and-retry + Open Linked Invoice window; [wave table](docs/architecture/spec-coverage-matrix.md#shell-deep-link-unavailable-enpl-l10n-wave-2026-07-22) — **not** full l10n). **Operations dead-letter job-kind EN/PL l10n wave Partial** (closed `job.kind` labels + a11y combine; content `867be97`; [wave table](docs/architecture/spec-coverage-matrix.md#operations-dead-letter-job-kind-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Operations audit-action EN/PL l10n wave Partial** (closed audit `action` labels via `AuditActionLabel`; content `abf67ee`; [wave table](docs/architecture/spec-coverage-matrix.md#operations-audit-action-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Operations audit-resourceType EN/PL l10n wave Partial** (closed audit `resourceType` labels via `AuditResourceTypeLabel`; content `add77ba`; [wave table](docs/architecture/spec-coverage-matrix.md#operations-audit-resourcetype-enpl-l10n-wave-2026-07-23) — **not** full l10n); **Settings export-status EN/PL l10n wave Partial** (closed `queued`/`running`/`completed`/`failed` via `ExportStatusLabel`; content `551b8f0`; [wave table](docs/architecture/spec-coverage-matrix.md#settings-export-status-enpl-l10n-wave-2026-07-23) — **not** full l10n); **Operations sync-run-status EN/PL l10n wave Partial** (closed `queued`/`running`/`completed`/`failed`/`skipped` + `no_credentials` via `SyncRunStatusLabel`; content `b74cc66`; [wave table](docs/architecture/spec-coverage-matrix.md#operations-sync-run-status-enpl-l10n-wave-2026-07-23) — **not** full l10n); **Settings KSeF connection-status EN/PL l10n wave Partial** (closed `active`/`rotated`/`revoked` via `ConnectionStatusLabel`; content `362e206`; [wave table](docs/architecture/spec-coverage-matrix.md#settings-ksef-connection-status-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Banking bank-import-status EN/PL l10n wave Partial** (closed `quarantined`/`parsed`/`committed`/`reversed`/`failed` via `BankImportStatusLabel`; content `a6ba136`; [wave table](docs/architecture/spec-coverage-matrix.md#banking-bank-import-status-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Overview/Operations sync-freshness-status EN/PL l10n wave Partial** (closed `known`/`unknown` via `SyncFreshnessStatusLabel`; content `4a46861`; [wave table](docs/architecture/spec-coverage-matrix.md#overviewoperations-sync-freshness-status-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Settings deletion-status EN/PL l10n wave Partial** (closed `recorded`/`operator_review`/`completed`/`rejected` via `DeletionStatusLabel`; content `30f9420`; [wave table](docs/architecture/spec-coverage-matrix.md#settings-deletion-status-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Invoice detail settlement-kind EN/PL l10n wave Partial** (closed `allocation`/`manual`/`reversal` via `SettlementKindLabel`; content `7632ecc`; [wave table](docs/architecture/spec-coverage-matrix.md#invoice-detail-settlement-kind-enpl-l10n-wave-2026-07-23) — **not** full l10n). **Banking bank-import-format EN/PL l10n wave Partial** (closed `camt.053`/`mt940`/`csv` via `BankImportFormatLabel`; content `265c88e`; [wave table](docs/architecture/spec-coverage-matrix.md#banking-bank-import-format-enpl-l10n-wave-2026-07-23) — **not** full l10n).
- Live IdP UX e2e (Keycloak env) still **open**; Compose OIDC smoke **Done-infra** ([scripts/oidc-smoke.sh](scripts/oidc-smoke.sh); evidence [docs/evidence/oidc-smoke.md](docs/evidence/oidc-smoke.md) empty checklist ready — **not** live e2e). APNs `.p8` delivery unproven (ops runbook **Done**: [docs/operations/apns-setup.md](docs/operations/apns-setup.md); evidence slot empty); Associated Domains / AASA live association unproven (ops runbook **Done**: [docs/operations/associated-domains-aasa.md](docs/operations/associated-domains-aasa.md); evidence slot empty); client IdP error-path UX polished (localized failures + retry).
- OpenAPI migration **Partial** — Overview is the first shipping generated slice (`07f173d`), with per-request organization scope (`506e684`), fractional-second RFC3339 handling, bounded EN/PL failure messages (`c2db51b`), and response-enum forward compatibility for its freshness and certificate-alert fields. The existing 20 write façades and 44-operation offline transport suite remain non-shipping coverage. Hand-written `KSeFAPIClient` still serves all app flows except Overview. Full live parity, remaining response-enum forward compatibility, credential/auth and KSeF-connection management, and token-refresh parity remain open. Wave table: [spec-coverage-matrix.md](docs/architecture/spec-coverage-matrix.md#openapi-write-façade--factory-e2e-wave-2026-07-22); details: [OpenAPIFacadeSpike.md](clients/apple/Packages/KSeFKit/OpenAPI/OpenAPIFacadeSpike.md).
- Privacy mode on working editor amount TextFields (intentionally unmasked; required to submit) — **privacy-mode wave Partial** (remittance free-form closed at `06e50f7`; editor display context `f30462d`; list/inspector money set `7c6e24e`; Operations/Members N/A; [wave table](docs/architecture/spec-coverage-matrix.md#privacy-mode-wave-2026-07-22)).
- Trained-on-customer-data Core ML models (ranking **placeholder** `.mlmodel` + compile/load/fallback infrastructure landed; advisory deterministic anomaly heuristics **Done**; not a learned-quality claim); Core AI 27 isolation scaffold **Partial (Done-infra only)** — production still blocked on final Xcode 27.

## M4 — Release candidate

**Status: Partial** (engineering scaffolding; not an RC claim)

Partial / scaffolding:

- Foundation Models grounded path + Core ML ranking placeholder (`.mlmodel` compile script, hash verify, runtime compile) with deterministic fallbacks; advisory deterministic anomaly indicators **Done**; trained-on-customer-data still open.
- Threat model, data inventory, runbook, community compose, backup/restore drill script + [Gate D evidence pack](docs/evidence/gate-d-backup-restore.md) (local drill only).
- SBOM scripts, checksum manifest, unsigned provenance stub, signing checklist/notes, libFuzzer targets + smoke, optional OTEL, cargo-deny policy + secret-scan (**Partial (Done-infra)**; local archives [cargo-deny.md](docs/evidence/cargo-deny.md) exit 0 + warnings / [secret-scan.md](docs/evidence/secret-scan.md) exit 0 — not Gate F).
- Engineering perf/load smoke harness **Done** (`772a883`, `scripts/perf-smoke.sh`: concurrent `/health/ready` p50/p95/fails; **not** SLO); chaos smoke stub **Partial (Done-infra)** (`scripts/chaos-smoke.sh` Compose restart/TERM → ready; **not** chaos gate); cert-expiry webhook/PagerDuty stub **Partial (Done-infra)** ([cert-expiry-alerting.md](docs/operations/cert-expiry-alerting.md); evidence [cert-expiry-alerting.md](docs/evidence/cert-expiry-alerting.md) empty; live fan-out **open** — do not claim production alerting Done); K8s worker anti-affinity + API TopologySpread sketches **Partial**/commented ([deployment-worker.yaml](deploy/kubernetes/deployment-worker.yaml), [deployment-api.yaml](deploy/kubernetes/deployment-api.yaml); soft hostname; no-op at replicas=1; **true HA still open**); Gate E **load/chaos still open**.
- Release provenance runbook ([docs/operations/release-provenance.md](docs/operations/release-provenance.md)) — local assembly only; **not** a SLSA claim. Fresh public release-manifest and signed-RC evidence remain pending.
- Cosign runbook **Partial** ([cosign.md](docs/operations/cosign.md), [evidence slot](docs/evidence/cosign.md)); no signed public server release candidate, so **Gate F / signed RC remain open**.
- OpenSSF Scorecard **Partial** ([openssf-scorecard.md](docs/operations/openssf-scorecard.md), optional manual workflow, [evidence slot](docs/evidence/scorecard.md)); run against public `main` after publication. **Scorecard pass / Gate F remain open**.
- Actions pinning **Partial** ([actions-pinning.md](docs/operations/actions-pinning.md), [evidence slot](docs/evidence/actions-pinning.md)); current workflow references are SHA-pinned, but a fresh public PR audit is pending. **Gate F remains open**.

Not started / blocked before RC:

- Independent security review ([Gate C evidence pack](docs/evidence/gate-c-security-review.md) ready; review slot empty — **not** a pass; [reviewer brief](docs/security/reviewer-brief.md)), verified **production** RPO/RTO evidence ([Gate D pack](docs/evidence/gate-d-backup-restore.md) is local-only Partial — **not** contractual RPO/RTO), Gate E load/chaos + contractual SLO (local perf smoke + chaos smoke stub ≠ pass), accessibility audit ([checklist](docs/apple/accessibility-checklist.md); §40.4 gate **open**), distribution rehearsals.
- CI SLSA provenance attestations, **Scorecard pass**, automated cosign (see [release-provenance.md](docs/operations/release-provenance.md), [cosign.md](docs/operations/cosign.md), [openssf-scorecard.md](docs/operations/openssf-scorecard.md), [actions-pinning.md](docs/operations/actions-pinning.md), [Gate F stub](docs/evidence/gate-f-release.md), [slsa-signed-rc.md](docs/evidence/slsa-signed-rc.md)); archived release evidence.
- Gate A must clear before any KSeF-production conformance claim.

## M5 — Stable 1.0

**Status: Not started**

Tag only when every backend and Apple production-readiness gate in the approved specifications has evidence linked from `release-evidence/` and [docs/evidence/](docs/evidence/README.md). Evidence slots today (no passes): [Gate A](docs/evidence/gate-a-ksef-test.md) blocked, [Gate C](docs/evidence/gate-c-security-review.md) review slot empty (**evidence pack ready**), [Gate F](docs/evidence/gate-f-release.md), [SLSA / signed RC](docs/evidence/slsa-signed-rc.md), [Cosign](docs/evidence/cosign.md) (sketch **Partial**; Gate F / signed RC open), [Scorecard](docs/evidence/scorecard.md) (sketch **Partial**; pass open), [Actions pinning](docs/evidence/actions-pinning.md) (inventory **Partial**; Gate F open). Supply-chain: local manifest/stub + Cosign sketch + Scorecard sketch + Actions pinning inventory are **Partial** only; **do not** claim SLSA until CI attestations and a Scorecard **pass** land. Core AI 27 adoption (Plan 06) remains optional and post-final-SDK.

## How to read status

| Label | Meaning |
|---|---|
| **Shipped** | Milestone acceptance criteria met for this branch (synthetic/community paths) |
| **Partial** | Substantial delivery; named gaps remain |
| **Blocked (Gate A)** | Live TEST acceptance evidence is missing; synthetic TEST identity and self-signed certificate are allowed; offline proofs are not Gate A |
| **Not started** | No credible claim yet |

Canonical detail: [spec-coverage-matrix.md](docs/architecture/spec-coverage-matrix.md).
