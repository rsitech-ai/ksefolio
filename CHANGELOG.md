# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased] — 0.x

Pre-1.0 engineering preview. **Not production-ready.** Live KSeF TEST Gate A remains blocked on an operator-provisioned TEST credential and redacted MF acceptance evidence.

### Added

- Settlement allocations: one-to-many `POST /v1/settlements/allocations`, many-to-one `POST /v1/settlements/allocations/combine`, and confirm optional `amount` for partial payment (§18.2); macOS split/combine editors + recon detail amount field.
- Explicit overpayment (§18.2): `allowOverpayment` on manual/split/combine; `payment_state=overpaid` and `excess_amount` on settlement events; silent over-allocation rejected; Apple consent dialogs + excess display.
- Bank transaction classify (§8.6): `POST /v1/bank-transactions/{id}/classify` (`duplicate`/`irrelevant`/`other` + note); zeros `available_amount`, cancels pending suggestions; Apple classify on bank list / recon via LocalAuth + MutationQueue.
- FX mismatch advisory: `FX_MISMATCH` scoring feature (no auto-convert); confirm/allocate blocked server-side; Apple recon UI surfaces advisory and blocks confirm.
- Monorepo bootstrap: Rust server/worker workspace, community Docker Compose,
  Apache-2.0 licensing, and Rust/Apple CI.
- KSeF offline stack: pure-Rust XAdES, auth/export client fixtures, package quarantine, HWM sync logic, live sync seam with mock-transport proofs.
- Server-side KSeF Authentication certificate provisioning: validates RSA 2048 X.509 KeyUsage, certificate/private-key match and validity; derives metadata; refuses overwrite; AES-256-GCM seals key material; supports owner-only passphrase files. Apple clients remain read-only and never import KSeF private keys.
- KSeF authentication status polling now tolerates extended OCSP/CRL verification instead of failing after eight seconds.
- Financial core: FA(3) parse, CAMT.053 / MT940 / CSV bank import, settlement ledger + reverse, reconciliation review APIs.
- Public API surface: bootstrap/change-feed, jobs (+ RLS, idempotent requeue), audit events, sync-runs, aging + cash-flow reports, org members, privacy export/deletion-request, credential metadata (no private keys), invoice raw source.
- Apple clients: Swift 6 shells, OIDC/PKCE + Keychain, encrypted cache, MutationQueue, Overview / invoices / banking / reconciliation / Operations / Reports (aging + cash-flow), App Intents, widgets, background refresh, support bundles, client policy.
- Widget targets remain source-available but are not embedded in distributable
  apps until a shared App Group is provisioned and signed cross-process data
  sharing passes.
- Invoice corrections polish: typed `correctionOf`/`correctedBy` on detail API + Apple navigation/labels + Linked filter; FA(3) DaneFaKorygowanej parse → live-sync link when peer exists.
- Apple invoice detail pair-exposure: display-only sum of open amounts for self + `correctionOf`/`correctedBy` peers (same currency); mixed currencies show per-doc opens without summing (no pair-level settlement).
- Apple SSE wake coordinator: backoff reconnect + durable change-cursor poll fallback on SSE loss; degraded-sync indicator on Operations / invoice status line.
- Privacy mode toggle (screen masking + widget redaction + iPhone app-switcher obscure); LocalAuthentication gate for high-risk mutations (passcode fallback; simulator skip); macOS ⌘K / ⌘R / ⇧⌘R menu commands.
- Advisory AI: grounded Foundation Models path and Core ML stub embed/rerank with deterministic fallback.
- Advisory deterministic anomaly indicators: rule-based recon badges (currency / amount outlier / duplicate remittance) with policy deny-wins; never mutates candidates, amounts, or settlements (not an ML-quality claim).
- Ops/docs: doctor + `/health/ready`, threat model, runbook, data inventory, SBOM/checksum manifest/unsigned provenance stub/signing checklist, Cosign sketch (local keyless/key-based recipe + verify stub; no in-tree signatures), backup/restore drill, fuzz targets, optional OTEL (+ Compose `--profile otel` collector), cargo-deny policy.
- Object-store ↔ `raw_documents` reconcile (report-only): `ksefolio-server doctor` prints orphan/missing counts; admin `POST /v1/ops/object-store/reconcile`; OTEL gauges when enabled.
- Certificate-expiry ops warn path: `/health/ready` and `doctor` report `status=degraded` when active credentials expire within 60 days (HTTP 200); doctor exits non-zero; log + OTEL gauge stub (`ksefolio.certificate_expiry.warnings`); optional webhook/PagerDuty Events API v2 stub via `KSEFOLIO_ALERT_WEBHOOK` / `KSEFOLIO_PAGERDUTY_ROUTING_KEY` ([cert-expiry-alerting.md](docs/operations/cert-expiry-alerting.md); live fan-out evidence still open).
- Kubernetes manifest sketch (`deploy/kubernetes/`): Deployment+Service for api/worker, ConfigMap/Secret placeholders, Postgres external-or-nonprod StatefulSet stub, NetworkPolicy sketch (default-deny ingress + API :8080); API HPA/PDB sketches (`hpa-api.yaml` CPU min=1 max=3 needs metrics-server; `pdb-api.yaml` minAvailable 1; no worker HPA); **not** multi-AZ HA / production-ready — community path remains Compose.
- Apple OIDC enrollment UX polish: localized cancel/network/invalid-state/token-exchange errors + “Sign in with organization IdP” affordance/retry; optional display-only issuer host (`KSEFOLIO_OIDC_ISSUER_HOST` / issuer URL host); unit-mapped without live Keycloak.
- Engineering OIDC smoke (`scripts/oidc-smoke.sh`): Compose `--profile oidc` discovery + JWKS; fails clearly when Keycloak down; optional CC/ROPC only on customized realm; evidence template empty — **not** live IdP UX e2e.
- OpenAPI Swift drift check (`scripts/check-openapi-swift-drift.sh`): regenerate-vs-committed Types/Client gate (local / Done-infra); full façade swap still open.

### Changed

- Spec coverage matrix and ops docs kept honest: Gate A explicitly blocked; production claims deferred to evidence gates.

### Security

- Organization-scoped jobs with FORCE RLS; support-bundle redaction canaries; no KSeF private keys in API or repo.
- Apple LocalAuthentication before high-risk local mutations (biometrics unlock local material only; not server identity).
- Independent security review and live key-custody proof still open (Plan 05).

### Fixed

- Requeue `Idempotency-Key` persistence; audit event API vs OpenAPI; OIDC JWKS / Keycloak hostname ceilings; local clippy and Apple app build green.
- Credit-note settlement: per-document signed open toward zero; bank credits blocked on credit notes; peer isolation when settling one side of a correction pair.

### Known blockers

- **Gate A** — live KSeF TEST XAdES accept + encrypted export/HWM (offline implementation complete; blocked on TEST credential + live evidence; [ksef-test-gate.md](docs/operations/ksef-test-gate.md)).
- **Gate C** — independent security review not started (threat model + redaction present only).
- Production evidence archive (verified restore, load/SLO, **signed RC / CI SLSA attestations**) not started; local SLSA + Cosign sketches are Partial only (not Gate F).
- Trained Core ML models; Core AI 27 production (isolation scaffold Done-infra only; needs final Xcode 27).

[Unreleased]: https://github.com/rsitech-ai/ksefolio/compare/main...HEAD
