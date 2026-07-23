# Gate C — external reviewer brief

Short orientation for an **independent** security reviewer. This brief is not a
review, not a pass, and not authorization to claim production readiness.

**Evidence pack:** [docs/evidence/gate-c-security-review.md](../evidence/gate-c-security-review.md)
**Threat model:** [threat-model.md](threat-model.md)
**Disclosure:** [SECURITY.md](../../SECURITY.md)

## What to attack (priority)

1. **Cross-tenant disclosure** — invoice, bank, audit, jobs via API or direct SQL assumptions; RLS / `org_tx` bypasses; worker `BYPASSRLS` role misuse.
2. **Auth / session** — refresh reuse, enrollment token theft, OIDC id_token forgery (JWKS/alg/iss/aud/nonce), org elevation via client-supplied roles or deep-link org IDs.
3. **Settlement forgery** — confirm/reject/allocate/reverse without capability; idempotency gaps; LWW or client-authoritative money.
4. **XML / archive** — XXE, path traversal, zip bombs on KSeF packages and bank imports.
5. **Credential leakage** — KSeF private keys or tokens in API, logs, doctor output, Apple support bundles, widgets, notifications.
6. **Apple local boundary** — Keychain/SQLCipher key handling; LocalAuth bypass on high-risk mutations; support-bundle redaction; extension/widget data minimization.

Full threat IDs: `THR-*` in [threat-model.md](threat-model.md). Scope checklist:
evidence pack §1.

## Out of scope (for this review engagement)

Unless the engagement charter explicitly expands:

- Live Ministry of Finance KSeF **TEST** acceptance (Gate A — needs operator credentials)
- SLSA / release provenance CI (Gate F)
- Accessibility (§40.4), load/SLO, and backup RPO/RTO contractual evidence (Gates D–E)
- Legal/GDPR counsel (data inventory is engineering-only)
- Core AI 27 / trained Core ML quality (advisory heuristics only today)

## How to run local doctor / tests

Needs: Rust toolchain, Docker (optional community stack), Postgres for integration
tests, Swift 6 toolchain for Apple packages.

### Doctor (no secrets in output)

```bash
# Community Compose
docker compose run --rm --no-deps \
  -e KSEFOLIO_DATABASE_URL \
  ksefolio-api doctor

# Local binary (after migrate / config)
cd server && cargo run -p ksefolio-server -- doctor
```

Doctor checks DB, migrations, object store, OIDC shape, clock skew, cert warnings,
and object-store reconcile counts. It must not print tokens, keys, or XML.

### Backend security-relevant tests

```bash
# Cross-tenant / financial flow (needs Postgres)
cd server && cargo test -p ksefolio-server --test financial_flow

# Auth refresh reuse + OIDC dev identity
cd server && cargo test -p ksefolio-server --test api_integration

# Archive / XXE unit coverage
cd server && cargo test -p ksefolio-ksef-sync -p ksefolio-ksef-xades -p ksefolio-invoice-parser

# Full workspace (CI shape)
cd server && cargo test --workspace
```

### Apple redaction / LocalAuth / deep-link unit tests

```bash
cd clients/apple/Packages/KSeFKit && swift test
# Focused:
#   SupportBundleTests, LocalAuthTests, DeepLinkRouterTests
```

### Optional engineering scanners (not Gate C by themselves)

```bash
./scripts/secret-scan.sh
./scripts/cargo-deny-check.sh   # server/deny.toml
./scripts/generate-sbom.sh
```

## Deliverable expected from the reviewer

1. Dated report (external archive OK) linked from evidence pack §8 — **no secrets in-repo**
2. Finding register with stable IDs, severity, disposition, expiry for accepted risks
3. Explicit statement of revision/tag reviewed

Maintainers fill evidence pack §8 and may claim Gate C **only** after that archive
exists and critical/high items are fixed or accepted with expiry.
