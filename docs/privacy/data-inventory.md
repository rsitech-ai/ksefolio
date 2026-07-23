# KSeFolio data inventory (engineering)

**Status:** Engineering field map for Apple clients design §30 and App Store
privacy disclosures. **Not** legal advice, GDPR counsel, or a compliance
attestation.

**Sources (code on `feat/andrzej_apple-clients-phase0`):** GRDB/SQLCipher local
cache (`EncryptedDatabase`, `LocalStore`), Keychain (`KeychainStore`,
`SessionController`), Postgres RLS + `org_tx` (`server/migrations`,
`persistence`), object store (`object-storage`), notifications/APNs,
Foundation Models prompts (`PromptVersions`), support-bundle redaction,
`client_policies` defaults.

**Related:** [threat-model.md](../security/threat-model.md),
[SECURITY.md](../../SECURITY.md), Apple clients design §30.

## Defaults (product)

| Default | Current code |
|---|---|
| Analytics / remote telemetry | **Off** in community builds; no analytics SDK. OSLog locally; optional privacy-safe aggregate endpoint is deployment-configured only (design §33). |
| Cloud / network AI | **Off** unless org policy is `managedNetworkProviderAllowed` **and** user opts into Private Cloud Compute (`AIPolicy.swift`). Default org policy: `onDeviceOnly`. |
| Spotlight invoice indexing | **Off** (`spotlight_indexing_allowed` default `false`). |
| Notification payloads | Opaque event IDs / generic text; APNs envelopes must not carry NIP, IBAN, amounts (`NotificationRouter`, `0009_notifications.sql`). |
| Local cache retention policy | Org `cache_retention_days` default **90** (admin-configurable). Automated purge hooks are still maturing — treat as policy signal + UI guidance today. |
| Local auth for sensitive actions | Org `require_local_auth_for_sensitive_actions` default **true** (forces Face ID / Touch ID; user opt-out only when policy is false). |

## Trust boundaries (storage)

| Boundary | Mechanism |
|---|---|
| Device secrets | Apple Keychain via `KeychainStore` (refresh token; SQLCipher passphrase). Access tokens held in process memory only. |
| Device invoice/bank cache | GRDB `DatabasePool` + SQLCipher (`EncryptedDatabase.usePassphrase`). App Sandbox / iOS file protection on the DB file. |
| Device raw XML download | Application Support `InvoiceSources/` with `.completeFileProtection` (`InvoiceSourceFileStore`). Not SQLCipher; caller-owned retention. |
| Server tenant data | PostgreSQL with **FORCE RLS** on tenant tables; API uses `Db::org_tx` setting `app.organization_id`. |
| Server raw packages / XML | Content-addressed object store (local FS or S3/MinIO); metadata in `raw_documents` (RLS). |
| Auth tokens (server) | Refresh and access tokens stored **hashed** (`refresh_tokens`, `access_tokens`); rotating refresh; reuse revokes family. |
| Privacy-export download grants | Fresh requester-bound opaque paths are returned only to the export requester. PostgreSQL stores only SHA-256 hashes in `data_export_download_grants` (FORCE RLS); at most eight unexpired grants are retained per export. |

## Field map

Columns match design §30. “Access role” uses capability gates from
`domain::Role` (client renders from capabilities, not role names).

### Invoice amounts (`gross_amount`, `open_amount`, currency)

| Dimension | Value |
|---|---|
| **Purpose** | Settlement status, list/detail UI, reconciliation scoring, dashboard. |
| **Storage** | Postgres `invoices` (RLS). Device: SQLCipher `invoice_summary` via change-feed sync. Not in Keychain. |
| **Retention** | Server: org records until operator lifecycle/erasure (workflow **not** fully shipped). Device: cached while enrolled; org `cache_retention_days` policy (default 90). |
| **Access role** | `invoice.read` (viewer+). Mutations that change open amounts go through settlement capabilities (`settlement.create` / `settlement.reverse`, accountant+). |
| **Sync** | Upserted on change-feed (`change_log` → client `LocalStore`). Amounts travel in invoice summary JSON. |
| **Telemetry** | **Ineligible.** Never in default metrics, OSLog should use privacy annotations; support bundles redact amounts. |
| **AI** | Eligible only as fields already on-device for summarization/filter drafts when org/user AI policy allows on-device models. Never sent to network AI by default. |
| **Export / deletion** | Visible in API invoice payloads. Raw XML export is separate (`invoice.export_raw`, owner). Org privacy export: `POST /v1/organizations/{id}/exports` (async JSON/ZIP of summaries + settlements; raw only with `includeRaw` + owner). User deletion: `POST /v1/me/deletion-request` clears sessions/tokens and queues operator review — **does not** erase org amounts (legal hold). |

### NIP (organization and counterparty)

| Dimension | Value |
|---|---|
| **Purpose** | Org identity (`organizations.nip`); counterparty matching and search (`invoices.counterparty_nip`). |
| **Storage** | Postgres (RLS on invoices; org row is tenancy root). Device: SQLCipher `invoice_summary.counterparty_nip`. Validated client-side via `PolishIdentifiers.isValidNIP`. |
| **Retention** | Same as invoice/org records; local cache follows retention policy. |
| **Access role** | Readable with `invoice.read` / org membership. Org NIP visible to members of that org. |
| **Sync** | Counterparty NIP in change-feed invoice summary. Org NIP via bootstrap/org APIs (not a per-invoice sync field). |
| **Telemetry** | **Ineligible.** |
| **AI** | May appear in on-device search interpretation when user types a NIP; not for network AI by default. Deterministic interpreter prefers exact NIP tokens without model calls. |
| **Export / deletion** | Included in invoice API/export views and org privacy export. Org deletion / membership removal lifecycle incomplete; user deletion request does not wipe org NIP rows (legal hold). |

### IBAN (counterparty / account)

| Dimension | Value |
|---|---|
| **Purpose** | Bank import fingerprinting and reconciliation features (`counterparty_iban`; account IBAN used in fingerprint hash, not always persisted as a column). |
| **Storage** | Postgres `bank_transactions.counterparty_iban` (RLS). **Not** present in the current SQLCipher `bank_transaction` cache schema (local cache holds remittance/name/amount only). Not Keychain. |
| **Retention** | Tied to bank import / transaction rows; import reverse is a workflow, not silent erase of history. |
| **Access role** | `bank_transaction.read` / bank import capabilities (accountant+ for create). |
| **Sync** | Bank rows are primarily API-fetched into local cache today (change-feed for bank/suggestions still partial — ponytail in `EncryptedDatabase`). IBAN stays server-side unless a future sync payload adds it. |
| **Telemetry** | **Ineligible.** Redacted from support bundles and notification payloads. |
| **AI** | Deterministic search marks IBAN queries as unsupported for model mapping; do not send IBAN to network AI. |
| **Export / deletion** | Available to authorized bank-read API consumers. No separate IBAN export endpoint. Deletion follows bank-import reverse / org lifecycle (incomplete). |

### Refresh tokens

| Dimension | Value |
|---|---|
| **Purpose** | Device session continuity; rotate short-lived access tokens. |
| **Storage** | **Client:** Keychain account `refresh-token` (`SessionController`). **Server:** SHA-256 hash only in `refresh_tokens`, bound to `device_sessions`. |
| **Retention** | Until rotation, expiry, revoke, or sign-out. Reuse of a rotated token revokes the family. |
| **Access role** | Bound to the enrolled user/device; not an org capability. Admins can revoke devices (`device.revoke` audit). |
| **Sync** | Not synced via change-feed. Presented only on enroll/refresh HTTP responses; client persists locally. |
| **Telemetry** | **Ineligible.** Never log or put in support bundles. |
| **AI** | **Ineligible.** |
| **Export / deletion** | Not user-exportable. Sign-out deletes Keychain refresh token; server revoke clears family. Access token is memory-only and dropped on sign-out. |

### Push tokens (APNs)

| Dimension | Value |
|---|---|
| **Purpose** | Deliver privacy-minimized push envelopes to the device. |
| **Storage** | Postgres `device_sessions.push_token` (plaintext device token for APNs path). Cleared/updated via `POST /v1/devices`. Not in SQLCipher. |
| **Retention** | While device session is active; cleared on sign-out (`clearPushToken`) and when session revoked. |
| **Access role** | Own device session only; server workers read tokens for delivery within org notification fan-out. |
| **Sync** | Client → server registration only (not change-feed). |
| **Telemetry** | **Ineligible** as full token; delivery logs may use redacted hints (`redact_token`). |
| **AI** | **Ineligible.** |
| **Export / deletion** | Not exported to users. Sign-out / device revoke removes or empties token; notification event detail stays server-side and is not copied into APNs payloads. |

### Privacy-export download grants

| Dimension | Value |
|---|---|
| **Purpose** | Short-lived capability for downloading a completed organization privacy export. |
| **Storage** | The plaintext path exists only in the authenticated response and client memory. The server stores a SHA-256 hash in `data_export_download_grants`, bound to organization, export, requesting user, and export expiry. Durable idempotency JSON does not contain the path. |
| **Retention** | Expires with the export (default seven days). Expired rows are pruned during status polling and active rows are capped at eight per export. |
| **Access role** | Export metadata requires `invoice.read`; only `requested_by_user_id` receives a path and only that authenticated user may download with it. |
| **Sync** | Not synchronized through the change feed or SQLCipher cache. A fresh path is minted by authenticated export-status polling. |
| **Telemetry** | **Ineligible.** Never log, trace, persist as command JSON, or place in support bundles. |
| **AI** | **Ineligible.** |
| **Export / deletion** | The grant authorizes only the already-created export artifact and carries no independent data. Export expiry makes all of its grants unusable. |

### Invoice XML / FA(3) source

| Dimension | Value |
|---|---|
| **Purpose** | Authoritative KSeF source, parse/quarantine, owner download for audit. |
| **Storage** | Object store bytes + `raw_documents` metadata (RLS); `invoices.raw_document_id`. Optional **owner** download to device `InvoiceSources/` with complete file protection. Not stored in the SQLCipher summary cache. |
| **Retention** | Server archive intent is long-lived / content-addressed. Device: explicit download; UI instructs delete-when-finished; org cache retention may apply — automated local purge still limited. |
| **Access role** | Server ingest/workers. Client download requires **`invoice.export_raw` (owner only)**. |
| **Sync** | Not pushed on the invoice summary change-feed. Fetched on demand via source download API. |
| **Telemetry** | **Ineligible.** |
| **AI** | **Ineligible** for network AI. On-device summarization uses structured fields, not raw XML upload. |
| **Export / deletion** | Explicit owner export path (audited `invoice.export_raw`). Org privacy ZIP/JSON may embed raw only when `includeRaw` + owner. Org-wide erasure / legal-hold tooling not complete as self-serve wipe. |

### AI prompts / instructions

| Dimension | Value |
|---|---|
| **Purpose** | On-device Foundation Models search mapping and invoice summarization (`PromptVersions`, `FoundationSearchInterpreter`, `FoundationDocumentSummarizer`). |
| **Storage** | Versioned **instruction strings in app binary**. User utterances and model I/O are **ephemeral in-process** — not written to Postgres, SQLCipher, or Keychain. Prompt version IDs may appear in result metadata. |
| **Retention** | None persisted by KSeFolio. OS may retain Apple Intelligence state outside this inventory. |
| **Access role** | Gated by org `ai_policy` + `IntelligenceUserSettings` (default: intelligence on, PCC off, org `onDeviceOnly`). |
| **Sync** | None. |
| **Telemetry** | **Ineligible.** Support bundles explicitly forbid user prompts. |
| **AI** | **Is** the AI input path. Network/PCC only if org + user both allow; otherwise on-device or deterministic-only. |
| **Export / deletion** | Nothing to export from KSeFolio storage. Disabling AI / preferring deterministic stops further model use. |

### Audit events

| Dimension | Value |
|---|---|
| **Purpose** | Append-only trail of sensitive mutations (settlements, imports, device revoke, policy, raw export, member role changes, …). |
| **Storage** | Postgres `audit_events` (FORCE RLS, append-only triggers reject UPDATE/DELETE). List API returns ID/action-oriented payloads (`persistence/src/audit.rs`). Not mirrored into SQLCipher today. |
| **Retention** | Effectively indefinite in DB (immutable). Operator backup/lifecycle owns physical retention. |
| **Access role** | `audit.read` (reviewer+). |
| **Sync** | Read via `GET /v1/audit-events`; not a client cache resource. |
| **Telemetry** | Action/resource IDs only — **no** XML, IBAN, tokens, or amounts in list payloads by design. Still **ineligible** for product analytics pipelines. |
| **AI** | **Ineligible** as model context by default. |
| **Export / deletion** | Readable/exportable to authorized auditors via API. **Cannot** delete rows through normal SQL (trigger). Full org erasure would require a privileged maintenance path not shipped as self-serve. |

## Cross-cutting notes

1. **Roles → capabilities** (server `domain::Role`): viewer ⊂ reviewer ⊂ accountant ⊂ administrator ⊂ owner (owner adds `invoice.export_raw`).
2. **Sign-out today:** clears push token registration, deletes Keychain refresh token, resets in-memory org state. It does **not** claim a full SQLCipher file destroy; treat secure wipe as a follow-up control (design §29 / tests plan).
3. **Tenant export / account deletion:** backend §21.2 workflows are partially shipped — `POST /v1/organizations/{id}/exports` (+ `GET /v1/me/export` poll) and `POST /v1/me/deletion-request`. Deletion clears sessions/tokens and records operator review; it does **not** destroy org financial records (legal hold). Full org erasure remains an operator maintenance path.
4. **Community Compose** may still use a privileged DB URL; production expects non-`BYPASSRLS` API roles (see [community-compose.md](../operations/community-compose.md)).

## Maintenance

When adding a sensitive field, update this table in the same change as the
schema/API, and re-check support-bundle denylist + notification redaction tests.
