# KSeFolio threat model (backend design §21)

**Status:** Living document for Gates C–F documentation. This is **not** an independent security review, and it does **not** claim Gate A (live KSeF TEST) or overall production readiness.

**Sources:** [Rust backend design §21](../superpowers/specs/2026-07-21-ksef-rust-backend-design.md#21-security-and-privacy), [SECURITY.md](../../SECURITY.md), and the current repository tree.

**Reporting:** Private disclosure via [SECURITY.md](../../SECURITY.md).

## Scope and assets

| Asset | Trust boundary | Notes |
|---|---|---|
| KSeF signing credentials / private keys | Server signing provider only | Never on Apple clients; metadata-only `ksef_credentials` table is migrated; TEST/self-hosted software keys use the owner-only AES-256-GCM sealed provider |
| Tenant invoices, bank imports, settlements | PostgreSQL RLS + `org_tx` | Cross-tenant disclosure is critical |
| Device refresh / access tokens | API auth + hashed storage | Theft/replay → session family revoke |
| Privacy-export download grants | Authenticated status API + hashed requester-bound grants | Plaintext path is response-only; grants expire with the export |
| Raw KSeF packages / object store | Content-addressed S3/FS | Archive bombs and path traversal |
| OIDC discovery / token endpoints | Outbound HTTP from API | SSRF via redirects |
| Dependency / CI supply chain | Cargo.lock + Actions | SBOM + audit still maturing |
| Logs / metrics / support bundles | Telemetry boundary | Must not contain XML, IBAN, tokens, keys |

Out of scope for this pass: managed multi-tenant hardening evidence, PKCS#11 production custody proof, Apple Keychain/device threat deep-dive (Plan 05 Task 1 split files).

## Priority threats (§21.1) → mitigations in code

Machine-readable mapping (status honest: mostly **Partial**): [threat-traceability.csv](threat-traceability.csv).

| ID | Threat | Mitigations present today | Residual / gap |
|---|---|---|---|
| THR-CRED-001 | Theft or misuse of KSeF signing credentials | `SigningProvider` abstracts key ops (`server/crates/ksef-xades/src/provider.rs`); provisioning verifies RSA size, Authentication KeyUsage, certificate/key match, owner-only source secrets, and no overwrite; local key payloads are AES-256-GCM sealed with Argon2id; metadata rows contain fingerprint/validity/provider ref only; Apple clients are read-only and never import keys | Local sealed keys remain an explicit TEST/self-hosted escape hatch; non-exportable PKCS#11/HSM custody and live production rotation/revocation are not implemented/proven |
| THR-TENANT-001 | Cross-tenant invoice or bank-data disclosure | `Db::org_tx` sets `app.organization_id` GUC (`persistence/src/lib.rs`); FORCE RLS on tenant tables including `jobs` and `job_attempts` (attempts via jobs join); banking/jobs/audit/reconciliation paths use `org_tx`; cross-tenant assertions in `server/apps/server/tests/financial_flow.rs` | Worker claim uses `SET LOCAL ROLE ksefolio_worker` (BYPASSRLS); community Compose may still use a superuser URL (ponytail); independent review still required for Gate C |
| THR-SETTLE-001 | Forged settlement evidence | Append-only settlement ledger (`domain/src/settlement.rs`); confirm/reject via reconciliation with audit actions (`persistence/src/audit.rs`, `reconciliation.rs`); capability checks on roles (`domain` Role capabilities) | Golden accountant review + full mutation-path security review still open |
| THR-XML-001 | Malicious XML / archive input | XAdES verify rejects `<!DOCTYPE` / `<!ENTITY` (`ksef-xades/src/verify.rs`); FA(3) parser tests reject XXE fixtures; archive unpack rejects traversal, absolute paths, bombs (`ksef-sync/src/archive.rs`) | Fuzz corpus / release archive chaos not archived as Gate C evidence |
| THR-SSRF-001 | SSRF through OIDC or external URLs | OIDC HTTP client uses `redirect::Policy::none()` and refuses 3xx (`api-server/src/oidc.rs`); app redirect URIs allowlisted via `KSEFOLIO_OIDC_REDIRECT_URIS`; discovery/JWKS cached 1h | Broader outbound allow-list for KSeF/object-store not enforced in community Compose |
| THR-SUPPLY-001 | Dependency and CI supply-chain compromise | Locked `server/Cargo.lock`; Apache-2.0 license + DCO; server/Apple SBOM scripts; `scripts/release-manifest.sh` + unsigned `release-provenance-stub.sh`; signing checklist/notes; Scorecard sketch (runbook + optional manual workflow) | CI attestations / Scorecard **pass** / automated cosign incomplete; Actions SHA pinning Partial — do not claim SLSA or Gate F |
| THR-TOKEN-001 | Token theft and replay | Hashed enrollment/refresh storage; rotating refresh; reuse detects and revokes family (`persistence/src/auth.rs`, `RefreshReuse`); short-lived access tokens (900s); OIDC app codes one-time + redirect binding; privacy-export paths are requester-only response capabilities whose hashes live in FORCE-RLS `data_export_download_grants`, bounded to eight per export | Production OIDC IdP config is operator-owned; APNs / push token leakage not covered |
| THR-OIDC-001 | Forged id_token when userinfo absent | id_token path verifies RS256/PS256/ES256 via JWKS (`jwks_uri`) plus iss/aud/exp/nonce; JWKS force-refresh once on kid miss (`api-server/src/oidc.rs`) | Broader alg allow-list / multi-tenant JWKS partitioning not needed for current single-IdP facade |
| THR-PRIV-001 | Privilege escalation via role or org switching | Membership role stored per org; capabilities gated in domain; session binds user+device; org context from membership, not client-supplied elevation | No multi-org “switch” API beyond membership list — keep rejecting client-chosen roles |
| THR-LEAK-001 | Sensitive data in logs/metrics/traces/support | Software signing provider `Debug` redaction; `ksefolio-telemetry` rejects sensitive attribute keys; audit list payloads are ID/action oriented; doctor avoids secrets; Apple support bundles use fail-closed canaries; privacy-export paths are response-only | Free-form source errors still require call-site discipline and a centralized server support-bundle allowlist is not implemented |

## Controls checklist (§21.2)

| Control | Current state |
|---|---|
| Least-privilege KSeF (read-only first product) | Intent in design; live role binding unverified without Gate A |
| HSM/KMS/PKCS#11 signing boundary | Interface present; production provider missing |
| Envelope encryption for software-held credentials | AES-256-GCM + Argon2id local sealed-key path implemented for TEST/self-hosted use; managed KMS/HSM production custody remains open |
| TLS outside local development | Operator/Compose concern — terminate TLS at reverse proxy |
| Rotating device refresh + revocation | Implemented + tested (`api_integration` refresh reuse) |
| RLS + negative auth tests | Present for banking/jobs/audit paths |
| Immutable audit chain + integrity checkpoints | Append-only audit events; periodic hash checkpoints **partial** |
| Secret redaction at serialization/tracing | Partial; signing providers redact key material, telemetry attributes reject sensitive keys, Apple support bundles use fail-closed canaries, and privacy-export paths are not durably serialized |
| Outbound network allow-list | Not in community profile |
| `cargo-deny` / vuln scanning | Documented intent; automate via SBOM + future deny |
| Rootless / read-only container | Partial community Dockerfile — hardening evidence open |
| Retention / deletion / legal hold | Export + deletion-request APIs shipped; deletion does not erase org books (legal hold). Full org erasure / hold flags remain operator maintenance. |

## Gate mapping (honest)

| Gate | Doc contribution | Claim allowed? |
|---|---|---|
| **A** KSeF conformance | N/A — live TEST still required | **No** production / Gate A claim |
| **C** Security | This threat model | Docs only until independent review + redaction tests |
| **D** Resilience | Runbook + `scripts/backup-restore-drill.sh` + [gate-d pack](../evidence/gate-d-backup-restore.md) | Local drill ≠ contractual RPO/RTO; object-store restore still manual |
| **E** Operations | [runbook.md](../operations/runbook.md) | Procedures exist; load/cert alerting incomplete |
| **F** OSS release | SBOM + manifest + unsigned provenance stub + signing checklist + SECURITY/README + Scorecard sketch | Partial local scaffolding + Scorecard sketch; **Scorecard pass / Gate F / SLSA not** claimed |

## Verification pointers

```bash
# Cross-tenant / financial flow (needs Postgres)
cd server && cargo test -p ksefolio-server --test financial_flow

# Auth refresh reuse + OIDC dev identity
cd server && cargo test -p ksefolio-server --test api_integration

# Archive / XXE unit coverage
cd server && cargo test -p ksefolio-ksef-sync -p ksefolio-ksef-xades -p ksefolio-invoice-parser

# Server SBOM (requires resolvable Cargo workspace)
./scripts/generate-sbom.sh

# Apple SBOM (Package.resolved → SPDX-lite)
./scripts/generate-apple-sbom.sh

# PG backup/restore drill (engineering targets only; needs local Postgres)
# Compose defaults: postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio
(cd deploy/compose && docker compose up -d postgres)
./scripts/backup-restore-drill.sh --evidence-dir docs/evidence/artifacts/gate-d-local

# Checksum manifest + unsigned provenance stub (not SLSA / not Gate F)
./scripts/release-manifest.sh
./scripts/release-provenance-stub.sh
# Signing practice: scripts/release-signing-checklist.md
```

## Related documents

- [Threat traceability CSV](threat-traceability.csv) (threat ID → mitigation → evidence paths; statuses Partial/Open — not Gate C)
- [Gate C evidence pack](../evidence/gate-c-security-review.md) (reviewer slot empty — not a pass)
- [Gate D evidence pack](../evidence/gate-d-backup-restore.md) (local drill only — no prod RPO/RTO)
- [Reviewer brief](reviewer-brief.md)
- [Operations runbook](../operations/runbook.md)
- [Community Compose](../operations/community-compose.md)
- [Specification coverage matrix](../architecture/spec-coverage-matrix.md)
- Plan 05 Task 1 may still split this into system / credential / Apple / bank models; the CSV above is the current release-traceability artifact.
