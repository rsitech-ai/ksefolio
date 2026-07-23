# Gate C — independent security review

**Status:** **Not-started** for independent review. **Evidence pack ready** for an
external reviewer (this page + [reviewer-brief.md](../security/reviewer-brief.md)).

This document is **not** a pass, sign-off, or substitute review. Internal threat-model
notes, unit redaction canaries, and automated Ask-mode branch review are **inputs**
only. Do not claim Gate C complete while the review slot below is empty.

**Branch / tip (pack authored):** `feat/andrzej_apple-clients-phase0` @ `f62a107`.

**Specs requiring Gate C:**

- Backend design Gate C — [§ production readiness](../superpowers/specs/2026-07-21-ksef-rust-backend-design.md) (XAdES, key handling, tenancy, archive/XML, auth, settlement mutations)
- Apple design §40.3 — token, local database, deep-link, and extension boundaries

Related roadmap: ROADMAP M4/M5; matrix row **Gate C independent security review**.

---

## 1. Scope checklist (what the independent review must cover)

Use this as the reviewer’s attack surface list. Tick only after **external** review
archives evidence (report path + finding register). Internal authors must not self-tick.

### Backend

- [ ] **XAdES / signing** — verify path, exclusive C14N, key material never in API responses
- [ ] **Key handling / custody** — `SigningProvider` boundary; software vs future PKCS#11; no private keys in logs/support
- [ ] **Tenancy / RLS** — `org_tx` + FORCE RLS; negative cross-tenant tests; worker `BYPASSRLS` role assumptions
- [ ] **Archive / XML** — XXE rejection, ZIP/tar path traversal, archive bombs, quarantine on parse failure
- [ ] **Auth / tokens** — enrollment, rotating refresh, reuse→family revoke, OIDC JWKS id_token verify, opaque access tokens
- [ ] **Settlement / audit mutations** — append-only ledger, capability gates, idempotency, no LWW
- [ ] **SSRF / outbound** — OIDC client redirect policy; allowlists for app redirect URIs
- [ ] **Telemetry / support** — doctor and metrics print no secrets; support-bundle canaries (Apple)
- [ ] **Dependencies** — known critical/high CVEs mitigated or accepted with expiry (`cargo-deny` local policy)

### Apple clients

- [ ] **Tokens / Keychain** — refresh in Keychain; access token memory-only; wipe on remote revoke
- [ ] **Local database** — SQLCipher passphrase in Keychain; org isolation in GRDB
- [ ] **LocalAuth surfaces** — high-risk mutations gated (see §4); org policy ceiling
- [ ] **Deep links** — org ID is a hint only; membership check before `selectOrganization`
- [ ] **Extensions / widgets / intents** — privacy-minimized payloads; redacted lock-screen snapshots
- [ ] **Support-bundle redaction** — canaries fail closed (see §5)
- [ ] **AI boundaries** — FM/Core ML advisory only; cannot mutate financial truth

### Explicitly out of scope for this evidence pack (still product gaps)

- Live KSeF TEST / Gate A (operator-provisioned TEST credential + MF acceptance evidence) — separate gate
- SLSA L1+ / Gate F CI attestations — separate gate
- Managed multi-region HA tenancy evidence
- Production PKCS#11 custody proof
- Full App Store privacy legal review (engineering inventory only)
- Accessibility audit (§40.4) — separate workstream

---

## 2. Document and code pointers

| Artifact | Path | Role for Gate C |
|---|---|---|
| Threat model | [docs/security/threat-model.md](../security/threat-model.md) | Priority threats → mitigations → residuals |
| Threat traceability CSV | [docs/security/threat-traceability.csv](../security/threat-traceability.csv) | Threat ID → mitigation → code/docs evidence; honest Partial/Open (not a review) |
| Reviewer orientation | [docs/security/reviewer-brief.md](../security/reviewer-brief.md) | How to attack, out-of-scope, how to run doctor/tests |
| Data inventory | [docs/privacy/data-inventory.md](../privacy/data-inventory.md) | Field map, trust boundaries, telemetry eligibility |
| Disclosure policy | [SECURITY.md](../../SECURITY.md) | Private reporting; links threat model + inventory |
| Coverage matrix | [docs/architecture/spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) | Honest status; Gate C remains open |
| Community tenancy notes | [docs/operations/community-compose.md](../operations/community-compose.md) | Worker `BYPASSRLS`, dual-URL hardening |
| Ops doctor | [docs/operations/runbook.md](../operations/runbook.md) | `doctor` / `/health/ready` (no secrets) |

---

## 3. RLS / tenancy notes (reviewer focus)

| Control | Where | Notes / ceiling |
|---|---|---|
| Tenant GUC | `Db::org_tx` sets `app.organization_id` (`server/crates/persistence/src/lib.rs`) | All tenant API paths should use `org_tx` |
| FORCE RLS | Migrations on tenant tables including `jobs` / `job_attempts` (`0010`/`0011`) | Attempts inherit org via jobs join |
| Worker claim | `SET LOCAL ROLE ksefolio_worker` (`BYPASSRLS`) or dedicated worker URL | Review role grants and community Compose superuser URL (ponytail) |
| Negative tests | `server/apps/server/tests/financial_flow.rs` | Cross-tenant assertions — must stay green |
| Residual | Threat `THR-TENANT-001` | Independent review still required; community profile may use privileged DB URL |

---

## 4. LocalAuth surfaces (Apple)

Source: `clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/LocalAuth.swift`
(`SensitiveLocalAction`). Gate is **local device-owner auth only** — never replaces
server authorization.

| Action | Intended high-risk path |
|---|---|
| `confirmSuggestion` / `rejectSuggestion` | Reconciliation confirm / reject |
| `manualSettlement` | Manual allocation create |
| `splitAllocation` / `combineAllocation` | Split / combine editors |
| `classifyBankTransaction` | Bank-tx classify |
| `reverseSettlement` / `reverseBankImport` | Reversals |
| `deletionRequest` | Account deletion request |
| `organizationExport` | Privacy org export |
| `rawXMLDownload` | Owner raw source download |
| `clientPolicySave` | Client policy write |
| `organizationMemberRoleChange` | Member role change |

Policy: org `requireLocalAuthForSensitiveActions` default **true** (forces LocalAuth;
user opt-out only when policy is false). Wired via `AppEnvironment.authorizeLocally`.

Deep-link org switch: `DeepLinkRouter` + membership check before `selectOrganization`
(org ID in URL is not an elevation vector by design).

---

## 5. Support-bundle canaries

Source: `SupportBundleRedaction.forbiddenSubstrings` and regex checks in
`clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/SupportBundle.swift`.
Tests: `SupportBundleTests` (fail-closed if canaries leak).

Canary / forbidden patterns include (non-exhaustive — code is authoritative):

- Tokens: `refresh-token`, `access-token`, `Bearer `, `Authorization:`, Bearer-token regex
- Bank: IBAN fragments (`PL611090`, full test IBAN), `IBAN`, IBAN-like regex
- Invoice / XML: `FV/2026`, `<Fa>`, `<Faktura`, `DaneFaSensitive`
- Identifiers / amounts: `5261040828`, `nip=`, `PLN 1`, `amount=`
- Prompts / bank titles: `user prompt:`, `bank title`

Fixture: `SupportBundle.fixtureWithSensitiveInputs()` injects known-sensitive strings;
`reviewText()` must not emit them.

**Ceiling:** Apple client bundle only. Centralized server support-bundle allowlist
crate is **not-started** (threat `THR-LEAK-001`). Doctor avoids printing secrets but
is not a full redaction framework.

---

## 6. Known ceilings (honest residuals — not fixed by this pack)

Documented in threat model / inventory; reviewers should treat as open:

1. **Gate A / live key custody** — validated sealed-key provisioning exists for TEST/self-hosted use; live MF TEST evidence and the PKCS#11/HSM production path remain unproven
2. **Community Compose DB** — may still use privileged / superuser-style URL; production expects non-`BYPASSRLS` API role
3. **Worker `BYPASSRLS`** — intentional for claim path; review role hygiene and dual-URL deploys
4. **Envelope encryption / KMS** for software-held credentials — incomplete
5. **Systemic redaction** — telemetry attribute-key redaction and signing-provider
   `Debug` redaction exist; free-form source errors still require call-site
   discipline and a centralized server support-bundle allowlist remains open
6. **Fuzz / archive chaos** — libFuzzer + smoke present; not archived as Gate C evidence
7. **SLSA / CI attestations** — Gate F, not Gate C, but supply-chain residual (`THR-SUPPLY-001`)
8. **Sign-out wipe** — clears Keychain refresh + in-memory state; full SQLCipher file destroy not claimed

---

## 7. Automated branch review (informational — **not** Gate C)

| Field | Value |
|---|---|
| Review date | 2026-07-22 |
| Kind | Ask-mode automated diff / branch review (Cursor security-review agent) |
| Scope | Changed paths on `feat/andrzej_apple-clients-phase0` |
| Result | **0 medium+** (Critical / High / Medium) findings |
| Public PR review | _empty until the public release PR is reviewed_ |

This automated pass lists focus areas and defense-in-depth follow-ups; it **does not**
replace an independent external Gate C review.

### Defense-in-depth follow-ups applied on branch (engineering, not Gate C sign-off)

| Item | Status |
|---|---|
| LocalAuth before organization privacy export | Done (`SensitiveLocalAction.organizationExport`) |
| LocalAuth before client policy save | Done (`SensitiveLocalAction.clientPolicySave`) |
| LocalAuth before organization member role change | Done (`SensitiveLocalAction.organizationMemberRoleChange`) |
| Membership-check deep-link org switch | Done (`DeepLinkRouter` + `selectOrganization`) |

---

## 8. Independent review slot (empty — fill only after external review)

| Field | Value |
|---|---|
| Reviewer / firm | _empty_ |
| Review date (UTC) | _empty_ |
| Scope (git revision / tag) | _empty_ |
| Report link or archive path | _empty_ (no secrets in-repo) |
| Finding register link | _empty_ (e.g. `docs/reviews/` when created) |
| Critical / high open | _empty_ |
| Medium / low open (summary) | _empty_ |
| Verifier sign-off (maintainer) | _empty_ |

### Findings log (empty)

| ID | Severity | Summary | Disposition | Expiry |
|---|---|---|---|---|
| _empty_ | | | | |

---

## 9. Checklist (after independent review lands)

- [ ] External report dated and linked in §8 (no secrets in-repo)
- [ ] Findings tracked with stable IDs; critical/high fixed or explicitly accepted with expiry
- [ ] Review scope covers §1 checklist items relevant to the release tag
- [ ] Cross-tenant suite and secret-redaction tests still pass at reviewed revision
- [ ] ROADMAP / `release-evidence/` / this page updated — **only then** may Gate C be claimed

**Do not claim Gate C complete** while the review slot is empty.
