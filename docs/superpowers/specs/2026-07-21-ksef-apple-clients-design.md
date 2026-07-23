# KSeF Native Apple Clients — Production and Open-Source Design

**Status:** Approved production and open-source design
**Date:** 2026-07-21
**Scope:** Native iPhone and macOS applications, shared Swift packages, local encrypted cache, Rust-backend integration, on-device intelligence, Apple platform integrations, testing, distribution, and open-source governance.

## 1. Executive decision

The client product will be a **native Swift and SwiftUI application suite** consisting of one iPhone app and one macOS app built from shared domain, networking, persistence, security, design-system, and intelligence packages.

The production baseline is:

```text
iPhone: iOS 26 or later
Mac:    macOS 26 or later
Swift:  Swift 6 with strict concurrency enabled
UI:     SwiftUI first, narrow UIKit/AppKit interop only where required
API:    generated Swift client from the Rust backend OpenAPI contract
Cache:  encrypted SQLite through GRDB and SQLCipher
AI:     progressive capability stack, never required for core operation
```

The intelligence strategy is deliberately layered:

1. Deterministic rules and typed queries are available on every supported device.
2. Foundation Models is used when an appropriate Apple model is available and enabled.
3. Core ML provides production custom-model inference on iOS/macOS 26.
4. Core AI provides enhanced custom-model inference on iOS/macOS 27 after the SDK and framework are production-stable.
5. No AI provider is allowed to become the financial system of record.

As of the design date, Xcode 27, iOS 27, macOS 27, and Core AI are beta technologies. The stable production branch therefore builds with the latest stable Xcode 26 toolchain. Core AI lives behind an isolated adapter and a non-blocking next-platform build until Apple releases the final SDKs. The application does not ship an App Store production build made with a beta toolchain.

The Rust backend remains authoritative for:

- KSeF synchronization and source-document integrity.
- Invoice and correction relationships.
- Economic balances.
- Payment allocations and settlement events.
- Organization membership and authorization.
- Audit history.
- Notification event generation.

The clients may cache, search, explain, preview, and queue user intent, but they never independently declare an invoice legally or financially paid.

## 2. Product goal

Provide a trustworthy native workspace that lets a business owner, accountant, or reviewer:

1. See receivables, payables, overdue items, and synchronization health immediately.
2. Search and inspect all invoices available through the Rust backend.
3. Understand original, correcting, advance, and final invoice relationships.
4. Review bank transactions and reconciliation suggestions.
5. Confirm, reject, split, reverse, or manually record settlements with a complete audit trail.
6. Work quickly on macOS using tables, keyboard shortcuts, multiple windows, drag and drop, and bulk review.
7. Monitor and approve high-value items on iPhone.
8. Continue reading cached data during temporary network loss.
9. Use natural-language and semantic assistance without sacrificing correctness or privacy.
10. Run against either the official hosted service or a compatible self-hosted Rust backend.

## 3. Non-goals for the first production release

- Direct KSeF authentication or certificate custody in the Apple apps.
- Invoice issuance.
- Bank payment initiation.
- Full bookkeeping, tax calculation, payroll, inventory, or ERP workflows.
- A chat-first interface that hides the underlying financial records.
- AI-generated settlement decisions without deterministic evidence and user policy.
- Cloud LLM usage by default.
- Training models on customer data by default.
- An iPad-specific product, Apple Watch app, visionOS app, or web client.
- Replicating the complete backend database on every device.
- Full multi-master offline editing.
- Storing raw KSeF XML indefinitely on mobile devices.
- Third-party analytics, advertising, tracking, or social SDKs.

## 4. Design principles

### 4.1 Server-authoritative financial truth

The client can display cached projections and pending actions. A mutation becomes authoritative only after the Rust backend accepts it and returns the new resource version. Pending, accepted, rejected, and conflicted states are visually distinct.

### 4.2 Native platform behavior

The iPhone app is not a compressed Mac interface, and the Mac app is not an enlarged phone interface. Shared domain logic is maximized; interaction design is platform-specific.

### 4.3 Progressive intelligence

The app works completely with AI disabled. Each intelligent capability selects the best available provider at runtime and falls back safely when the provider is unavailable, unsupported, disabled, or produces an invalid result.

### 4.4 Privacy before convenience

Sensitive invoice and bank content stays on device for intelligent processing by default. Network-backed intelligence is a separately governed feature, disabled by default, and never silently selected.

### 4.5 Explicit state and explainable actions

The UI distinguishes:

```text
payment state
payment evidence
verification coverage
due state
document relationship
reconciliation confidence
sync freshness
pending local action
server-confirmed state
```

A single ambiguous “paid” badge is insufficient.

### 4.6 Offline-capable, not offline-authoritative

Read operations use the local encrypted cache. High-risk mutations may be drafted or queued, but the UI does not represent them as completed before server acknowledgement.

### 4.7 Small, testable modules

Feature packages expose narrow interfaces. Views do not own networking, SQL, token refresh, prompt construction, or financial calculations.

### 4.8 Open-source parity

The community build contains the same core client, synchronization, persistence, and intelligence interfaces as the hosted product. Hosted configuration and commercial support do not require a private fork of the financial workflow.

## 5. Platform and capability matrix

| Capability | iOS/macOS 26 | iOS/macOS 27 after final release | No Apple Intelligence | Intel Mac where supported |
|---|---|---|---|---|
| Core application | Required | Required | Required | Required where the OS supports the app |
| Deterministic search and explanations | Required | Required | Required | Required |
| Encrypted cache | Required | Required | Required | Required |
| Foundation Models base provider | Capability checked | Capability checked | Unavailable fallback | Capability checked |
| Core ML custom models | Supported | Supported fallback | Supported | CPU/GPU capability checked |
| Core AI custom models | Not linked in stable 26 build | Optional preferred adapter | Optional models unavailable | Unavailable without supported Apple silicon |
| App Intents and Shortcuts | Supported | Enhanced schemas when stable | Supported | Supported where platform APIs allow |
| Widgets | Supported | Supported | Supported | Supported |

Rules:

- Minimum deployment versions remain iOS 26 and macOS 26 when the iOS/macOS 27 adapter is added.
- Core AI code is isolated so the base product keeps compiling with the stable iOS/macOS 26 toolchain. The Core AI package is not a dependency of the stable Xcode 26 workspace or production app target until the final Xcode 27 SDK is adopted.
- Every AI feature checks both compile-time framework availability and runtime model/device availability.
- Device support is capability-based rather than inferred only from an OS version.
- Beta-only APIs never block stable release CI.

## 6. Users, roles, and client capabilities

The backend owns role-to-capability mapping. The client renders actions from capabilities returned in the authenticated session rather than hard-coding role names.

Initial role expectations:

| Role | Typical client behavior |
|---|---|
| Owner | Full organization visibility, policy management, sensitive exports, settlement actions |
| Administrator | Members, devices, integrations, notification and AI policy, operational health |
| Accountant | Invoice, bank import, reconciliation, manual settlement, reports |
| Reviewer | Confirm/reject suggestions and inspect evidence, without administration |
| Viewer | Read-only invoices, dashboards, and approved reports |

Example capabilities:

```text
invoice.read
invoice.export_raw
bank_import.create
bank_transaction.read
reconciliation.review
settlement.create
settlement.reverse
audit.read
organization.manage
client_policy.manage
```

The app must hide unavailable actions and also handle server rejection because UI hiding is not authorization.

## 7. Information architecture

Shared top-level destinations:

```text
Overview
Invoices
Reconciliation
Banking
Reports
Operations
Settings
```

The platform presentations differ:

### iPhone tabs

```text
Overview
Invoices
Review
More
```

`More` contains Banking, Reports, Operations, Audit, Organizations, and Settings according to permission.

### macOS sidebar

```text
Overview

Receivables
Payables
All Invoices

Reconciliation Inbox
Bank Transactions
Imports

Reports
Sync Health
Audit Log

Organizations
Settings
```

The sidebar remains visually lightweight. Counts may appear as compact badges, while detailed metadata belongs in the table, detail, or inspector pane.

## 8. macOS product design

### 8.1 Scene structure

The macOS app uses explicit scenes:

```text
WindowGroup("KSeF", id: "main")
WindowGroup("Invoice", id: "invoice-detail", for: InvoiceID.self)
WindowGroup("Reconciliation", id: "reconciliation-detail", for: SuggestionID.self)
Settings
```

A menu bar extra is optional and disabled by default. If enabled, it displays privacy-safe sync state and counts only; full counterparties, amounts, and document numbers remain in the main window.

### 8.2 Main layout

The primary layout is a `NavigationSplitView` with:

1. Native source-list sidebar.
2. Table/list content pane.
3. Optional inspector for filters, evidence, actions, or metadata.

Selection is stable and window-scoped. Search, filter state, table column state, and selected organization restore per window where appropriate.

### 8.3 Overview

The overview contains:

- Receivables total and overdue total.
- Payables total and due-soon total.
- Reconciliation queue count.
- Unmatched bank transaction value.
- KSeF synchronization freshness.
- Bank-import freshness.
- Certificate and permission warnings from the backend.
- Aging chart and upcoming cash obligations.

Every card has a keyboard-accessible drill-down action. Values show source freshness and verification coverage.

### 8.4 Invoice workspace

The invoice workspace uses a real desktop table with:

- Column sorting and reordering.
- Column visibility configuration.
- Multi-selection.
- Saved filters.
- Search tokens and natural-language search.
- Context menus.
- Bulk export and review where permitted.
- Keyboard navigation.
- Copy actions for KSeF number, invoice number, NIP, IBAN, and amounts.

Recommended default columns:

```text
status
direction
counterparty
invoice number
KSeF number
issue date
due date
gross amount
open amount
currency
verification source
sync date
```

### 8.5 Invoice detail

The detail surface contains:

- Identity and parties.
- Issue, sale, receipt, and due dates.
- Amounts and VAT summary.
- Payment terms and bank accounts.
- Settlement evidence and open balance.
- Correction/advance/final relationship graph.
- Allocated bank transactions.
- Manual settlements and reversals.
- Backend audit events.
- Source metadata.
- Raw XML download when permitted.
- Standardized print/export view.

The native structured detail is primary. A generated PDF or HTML preview is secondary and clearly identified as a presentation of source data, not a replacement for the KSeF source XML.

### 8.6 Reconciliation inbox

This is the main operational screen. It supports:

- Suggested matches ordered by risk and value.
- Deterministic evidence chips.
- Side-by-side bank transaction and invoice comparison.
- One-to-one confirmation.
- One-to-many allocation editor.
- Many-to-one allocation editor.
- Partial-payment allocation.
- Manual settlement.
- Reversal with reason.
- Duplicate or irrelevant transaction classification.
- Keyboard shortcuts for confirm, reject, next, and previous.
- Bulk confirmation only for policy-eligible suggestions.

AI may summarize or reorder the review queue, but the evidence and monetary allocation remain deterministic and visible.

### 8.7 Bank import

The Mac app accepts drag and drop and file selection for supported statements. The client performs only safe local checks:

- File size.
- Type detection.
- SHA-256 calculation.
- Duplicate-upload precheck against the local cache.

The backend performs authoritative parsing. Upload uses background-capable URLSession transport, progress reporting, cancellation, and idempotency keys.

### 8.8 Menus and keyboard commands

Important actions appear in menus and toolbars:

```text
Command-K     global command/search palette
Command-F     search current workspace
Command-R     refresh current organization
Command-Shift-R  open reconciliation inbox
Command-Option-I open selected invoice in a new window
Command-Return confirm eligible selection
Command-Delete reject or reverse after confirmation
```

Actual shortcuts must avoid conflicts with system conventions and undergo accessibility review.

### 8.9 Multiple windows

Opening the same invoice in more than one window is allowed, but all windows observe the same local record version. Pending mutation state is shared through the application service layer. Conflicts are resolved centrally, not independently per view.

## 9. iPhone product design

### 9.1 Overview

The first screen answers:

- How much should we receive?
- How much must we pay?
- What is overdue?
- What requires review?
- Is synchronization healthy?

Cards are concise, tappable, and privacy-sensitive. Values may be hidden in the app switcher and when the user enables privacy mode.

### 9.2 Invoice list and search

The list supports:

- Direction and status filters.
- Counterparty search.
- Date and amount filters.
- Natural-language query entry.
- Recent and saved searches.
- Offline result indication.
- Pull to refresh.

Rows show only the minimum needed for scanning: counterparty, invoice number, due state, amount, and settlement state.

### 9.3 Invoice detail

The mobile detail is sectioned and progressive:

```text
Summary
Payment and due state
Counterparty
Dates and amounts
Related documents
Payments and settlements
Source and audit
```

Raw XML and complex exports require explicit user action. Large files are streamed rather than loaded fully into memory.

### 9.4 Review workflow

The iPhone app supports quick decisions:

- Confirm an unambiguous suggestion.
- Reject a suggestion.
- Add a review note.
- Open full evidence.
- Defer an item.

Complex split allocations open a focused editor. High-risk or bulk operations may require Face ID/Touch ID and are never confirmed by a swipe alone.

### 9.5 File import

The iPhone document picker may upload CAMT, MT940, or CSV files, but mobile import is secondary to macOS. The app clearly shows upload progress and backend parse results.

### 9.6 Notifications and deep links

Notifications open directly to:

- A review suggestion.
- An overdue invoice.
- Sync health.
- A certificate or permission warning.
- A completed bank import.

Notification payloads contain opaque event identifiers rather than financial content. The app fetches authorized details after opening.

## 10. Design system

A shared `KSeFDesignSystem` package contains:

- Semantic spacing and typography tokens.
- Status components.
- Money and date formatting.
- Empty, loading, stale, offline, error, and permission-denied states.
- Buttons and confirmation surfaces.
- Charts and aging buckets.
- Accessibility helpers.
- Preview fixtures.

The design system uses semantic system colors and materials. Color never acts as the only status signal.

Status language is standardized:

```text
Unverified
Unpaid
Partially paid
Paid
Overpaid
Not due
Due soon
Overdue
Suggested
Confirmed
Reversed
Syncing
Stale
Offline
```

The app must not use “paid” when the backend reports incomplete evidence coverage without presenting that limitation.

## 11. Accessibility

Production acceptance requires:

- VoiceOver labels, values, and action descriptions.
- Dynamic Type on iPhone without clipped amounts or actions.
- Full keyboard access on macOS.
- Visible focus indicators.
- Sufficient contrast in light, dark, and increased-contrast modes.
- Reduced-motion behavior.
- No reliance on red/green alone.
- Accessible chart alternatives and data tables.
- Logical reading order.
- Minimum touch targets.
- Localized accessibility text.
- Automation identifiers for critical flows.

Tables and charts provide textual summaries such as “PLN 42,300 overdue across 12 invoices” rather than exposing only visual marks.

## 12. Localization and financial formatting

Initial production languages:

```text
Polish: complete product and operational language
English: complete product, developer, and self-hosting language
```

Rules:

- Source strings use String Catalogs.
- Currency uses ISO 4217 codes and locale-aware formatting.
- Monetary calculations never use `Double` or `Float`.
- Dates retain their semantic type and source timezone, while display follows locale and organization policy.
- NIP, IBAN, KSeF numbers, and invoice numbers preserve exact source text alongside normalized search forms.
- Pluralization uses localization rules, not manual suffixes.
- Screenshots and accessibility tests run in Polish and English.

## 13. Client architecture

The client is a modular application, not a collection of micro-frameworks with arbitrary boundaries. Modules exist where they isolate responsibility or enable independent testing.

```text
┌─────────────────────────────────────────────┐
│ KSeFiOSApp             KSeFmacOSApp         │
│ Widgets / Intents / optional Share extension│
└───────────────────────┬─────────────────────┘
                        │
┌───────────────────────▼─────────────────────┐
│ Feature packages                            │
│ Overview, Invoices, Reconciliation, Banking,│
│ Reports, Operations, Settings               │
└───────────────────────┬─────────────────────┘
                        │
┌───────────────────────▼─────────────────────┐
│ Application services                        │
│ Session, Sync, Commands, Navigation, AI      │
└──────────────┬───────────────┬──────────────┘
               │               │
        Generated API      Encrypted local DB
               │               │
               └────── Rust backend ──────────┘
```

### 13.1 Dependency direction

```text
App targets
  → Feature modules
    → Application services
      → Domain

Infrastructure modules implement protocols owned by Application or Domain.
Domain never imports SwiftUI, GRDB, URLSession, OpenAPI runtime, Foundation Models, Core ML, or Core AI.
```

### 13.2 State ownership

Use modern SwiftUI Observation and the narrowest owner:

- `@State` for local value state.
- `@Binding` for parent-owned editable state.
- `@Observable` for reference state with a clear owner.
- Explicit initializer injection for feature-local dependencies.
- `@Environment` for application-wide services and configuration.
- `@SceneStorage` for window-specific selection and layout.
- `@AppStorage` for non-sensitive user preferences.

There is no global mutable singleton and no universal “AppViewModel.”

### 13.3 Concurrency

Swift 6 strict concurrency is mandatory.

Actors:

```text
SessionController
APIClient
TokenStore
LocalDatabase
ClientSyncEngine
UploadManager
IntelligenceCoordinator
ModelAssetManager
NotificationCoordinator
```

UI models are `@MainActor`. Network, database, hashing, import upload, and AI inference do not execute synchronously in SwiftUI `body` evaluation.

Cancellation propagates from views to services. Long-running work reports progress and supports safe cancellation.

## 14. Proposed Apple workspace

The final open-source repository is a coordinated monorepo so API contract changes can update Rust and Swift atomically while each product remains independently buildable.

```text
ksef/
├── server/                         # Rust backend workspace
├── clients/
│   └── apple/
│       ├── KSeF.xcworkspace
│       ├── Apps/
│       │   ├── iOS/
│       │   └── macOS/
│       ├── Extensions/
│       │   ├── Widgets/
│       │   ├── AppIntents/
│       │   └── Share/             # optional, feature-gated
│       ├── Packages/
│       │   ├── KSeFDomain/
│       │   ├── KSeFAPI/
│       │   ├── KSeFPersistence/
│       │   ├── KSeFSecurity/
│       │   ├── KSeFSync/
│       │   ├── KSeFDesignSystem/
│       │   ├── KSeFIntelligence/
│       │   ├── KSeFFoundationModels/
│       │   ├── KSeFCoreML/
│       │   ├── KSeFCoreAI27/      # isolated next-platform package
│       │   ├── KSeFAppIntents/
│       │   ├── KSeFFeatures/
│       │   └── KSeFTestSupport/
│       ├── Configuration/
│       ├── Scripts/
│       └── Tests/
├── contracts/
│   ├── public-api.openapi.yaml
│   ├── generated/
│   └── compatibility/
├── models/
│   ├── manifests/
│   ├── evaluations/
│   └── licenses/
├── docs/
│   ├── architecture/
│   ├── apple/
│   ├── operations/
│   └── adr/
├── LICENSE
├── CONTRIBUTING.md
├── GOVERNANCE.md
├── SECURITY.md
└── CODE_OF_CONDUCT.md
```

The current backend-only working tree can migrate into this structure before implementation begins. The runtime architecture does not depend on monorepo layout.

## 15. Package responsibilities

### `KSeFDomain`

Contains value-semantic types and rules used by the UI:

```text
Money
CurrencyCode
InvoiceID
InvoiceSummary
InvoiceDetail
PaymentState
DueState
VerificationCoverage
CorrectionRelationship
BankTransactionSummary
ReconciliationSuggestion
SettlementEvent
Organization
Capability
```

It does not replicate backend calculations that require complete organization data. Server-computed balances and states arrive with explicit versions and provenance.

### `KSeFAPI`

Contains:

- Build-time generated OpenAPI types and operations.
- URLSession transport.
- Authentication middleware.
- Problem-details decoding.
- Idempotency-key injection.
- Request correlation IDs.
- Retry policy for safe operations.
- Streaming downloads and uploads.
- SSE event decoding.

Generated DTOs are mapped into domain models at the package boundary. Feature code does not depend directly on generated types.

### `KSeFPersistence`

Contains:

- GRDB database schema.
- SQLCipher configuration.
- Migrations.
- FTS5 indexes.
- Database observations.
- Cache retention.
- Tombstone processing.
- Pending-action queue.
- Widget snapshot store.

### `KSeFSecurity`

Contains:

- Keychain access.
- LocalAuthentication policy.
- PKCE generation.
- Sensitive-screen protection.
- Secure random identifiers.
- File hashing.
- Secure data deletion coordination.

### `KSeFSync`

Contains:

- Bootstrap and delta synchronization.
- Change cursor persistence.
- SSE wake-up processing.
- Background refresh coordination.
- Conflict and retry handling.
- Upload state.
- Remote wipe/session revocation handling.

### `KSeFIntelligence`

Contains capability protocols, routing, policy, result validation, provenance, and feature-facing APIs. It imports no concrete AI framework.

### Provider packages

`KSeFFoundationModels`, `KSeFCoreML`, and `KSeFCoreAI27` contain framework-specific adapters. Removing all three still leaves a functional application. `KSeFCoreAI27` has its own package manifest and next-platform scheme while Xcode 27 is beta, so Xcode 26 never needs to parse or link Core AI source.

### `KSeFAppIntents`

Contains small system-facing entities and intents. It calls application services rather than embedding business logic.

### `KSeFFeatures`

Contains focused feature modules and shared views. Platform-specific views stay in iOS or macOS folders when interaction differs materially.

## 16. API client generation and compatibility

The Rust backend publishes the canonical OpenAPI contract. Apple’s Swift OpenAPI Generator creates the Swift client at build time.

Requirements:

- Contract generation is deterministic and pinned by dependency version.
- Generated source is not manually edited.
- CI fails when the contract changes without generated-client compilation and compatibility review.
- Decimal amounts remain strings until parsed into an exact money type.
- Unknown response fields are tolerated.
- Unknown enum cases map to an explicit `.unknown(rawValue:)` form at the domain boundary.
- Breaking API changes require a versioned endpoint or negotiated compatibility window.
- Client sends app version, platform, OS version, and supported capability identifiers without sending device advertising identifiers.

The app supports a documented backend compatibility matrix:

```text
Apple client release | minimum server | maximum tested server | OpenAPI hash
```

## 17. Authentication and session flow

The native app uses Authorization Code with PKCE through the Rust backend’s generic OIDC facade.

Recommended flow:

1. App generates verifier, challenge, state, and nonce.
2. App opens an `ASWebAuthenticationSession` to the backend authorization endpoint.
3. Backend performs OIDC discovery and redirects to the configured identity provider.
4. Backend completes provider callback and redirects the browser to the app’s universal link with a single-use application authorization code.
5. App validates state and exchanges code plus verifier for short-lived access and rotating refresh tokens.
6. Refresh token is stored in Keychain as device-only material.
7. Backend binds the refresh-token family to the registered device session.

Rules:

- Provider credentials are never embedded in the app.
- Universal links are preferred; a custom scheme is allowed only for local development.
- Access tokens live in memory and expire quickly.
- Refresh tokens never enter logs or the local database.
- Refresh-token reuse or remote revocation locks the session and clears sensitive cache according to policy.
- Organization switching never trusts an arbitrary client header; the backend returns an authorized context token or validates the selected organization against the session.
- Sensitive actions can require recent local biometric authentication without treating biometrics as server identity.

## 18. Local persistence and encryption

### 18.1 Technology

Use GRDB over SQLCipher for the primary local cache.

Reasons:

- Explicit migrations and indexes.
- Predictable SQLite query planning.
- FTS5 for local invoice search.
- Database observation suitable for SwiftUI.
- Control over large datasets and pagination.
- Full database-file encryption.
- Transparent use from iOS and macOS.

The encryption key is random per installation and stored in Keychain. It is never derived from a user password and never synchronized through iCloud Keychain unless a future security review explicitly changes that policy.

### 18.2 Cache contents

Cache by default:

- Invoice summaries and normalized searchable fields.
- Selected invoice details.
- Correction relationships.
- Bank transaction summaries.
- Reconciliation suggestions.
- Dashboard projections.
- Sync cursors and resource versions.
- Pending user actions.

Do not cache by default:

- KSeF private credentials.
- Backend OIDC provider tokens.
- Complete raw invoice XML.
- Full bank statement source files.
- Unbounded audit history.

Raw XML or rendered files downloaded by a user use a separate encrypted file store with retention limits.

### 18.3 Organization isolation

Every local row includes organization ID. Organization switch changes the active query scope. A local database compromise must not expose plaintext because SQLCipher encrypts the file, but application authorization still scopes every query.

**Change-feed cursors are per organization.** The server change feed is scoped by `X-KSeF-Organization`; clients store durable cursors keyed by organization id (`sync_state.organization_id`) and must never reuse an org A cursor against org B. Cross-org cursor misuse is additionally rejected by server RLS / membership checks.

For very high-security deployments, the app can use separate database files and keys per organization. The first release uses one encrypted store with strict organization keys unless a threat-model review mandates per-organization stores.

### 18.4 App extensions

Widgets and App Intents do not receive unrestricted access to the full database. The main app writes a minimized, encrypted/protected snapshot into an App Group container containing only data required by enabled extensions.

### 18.5 Migration and recovery

- Migrations are forward-only within a released version.
- Failed migration preserves the original encrypted file.
- The app can discard and rebuild server-derived cache after explicit confirmation.
- Pending local actions are exported to a secure recovery record before destructive cache reset.
- Schema version and cipher parameters are tested across every supported upgrade path.

## 19. Client synchronization protocol

The backend already owns KSeF synchronization. The Apple client synchronizes backend projections, not KSeF directly.

### 19.1 Required backend endpoints

The public contract should include:

```text
GET  /v1/client/bootstrap
GET  /v1/client/changes?cursor=...&limit=...
GET  /v1/client/events                 # SSE
POST /v1/devices
PATCH /v1/devices/{id}
DELETE /v1/devices/{id}
GET  /v1/client-policy
```

A bootstrap response contains the first page of essential resources, current change cursor, organization capabilities, policy, and server compatibility metadata.

A change page contains:

```text
ordered sequence number
resource type
resource identifier
operation: upsert or delete
resource version
minimal payload or fetch hint
next cursor
server high-water mark
```

Tombstones are explicit so deletions and revoked access clear local records.

### 19.2 Synchronization sequence

```text
open app
  → restore encrypted cache
  → validate session
  → display cached data with freshness
  → request changes after saved cursor
  → apply page transactionally
  → advance cursor only after commit
  → repeat until high-water mark
  → subscribe to SSE while active
```

SSE events are wake-up hints, not the source of truth. After reconnection, the client always resumes from the durable change cursor.

### 19.3 Conflict handling

Mutations include:

- Idempotency key.
- Expected resource version or ETag.
- Client action timestamp.
- Device session ID.

If the server reports a conflict, the client:

1. Fetches current state.
2. Preserves the user’s attempted action as a local record.
3. Explains what changed.
4. Offers safe reapplication only when semantically valid.

No last-write-wins behavior is used for settlement decisions.

### 19.4 Offline mutation policy

| Action | Offline behavior |
|---|---|
| Add local note draft | Allowed and queued |
| Confirm/reject suggestion | Queued as pending; never shown as server-confirmed |
| Create manual settlement | Draft allowed; confirmation requires server acceptance |
| Reverse settlement | Requires online connection in V1 |
| Change member/role/policy | Requires online connection |
| Export raw XML | Requires cached file or online connection |

## 20. Background refresh and uploads

The backend performs continuous KSeF work; the client background strategy is lightweight.

### iPhone

- APNs visible notification for high-value events.
- APNs content-available wake-up where appropriate.
- `BGAppRefreshTask` for opportunistic delta synchronization.
- Background URLSession for file upload/download.
- No assumption that background tasks run at a precise time.
- Expiration handlers preserve cursors and partial upload state safely.

### macOS

- Refresh while the app is active.
- Resume on wake and network restoration.
- APNs event hints.
- Background URLSession transfers.
- Optional launch-at-login only after explicit user consent and only when it provides clear value.

## 21. Intelligence architecture

### 21.1 Core rule

AI output is advisory or interpretive. It may produce a typed query, a summary, a ranking, an extracted reference, or an explanation. It may not directly:

- Mark an invoice paid.
- Create or reverse a settlement.
- Change a legal invoice relationship.
- Grant access.
- Trigger an export of sensitive data.
- Send content to a network model without explicit policy.

### 21.2 Capability protocols

Use small protocols instead of one universal provider:

```swift
protocol SearchInterpreting: Sendable {
    func interpret(_ text: String, context: SearchContext) async throws -> InvoiceFilter
}

protocol DocumentSummarizing: Sendable {
    func summarize(_ document: InvoiceSummaryInput) async throws -> GeneratedSummary
}

protocol SemanticEmbedding: Sendable {
    func embed(_ text: String) async throws -> EmbeddingVector
}

protocol CandidateReranking: Sendable {
    func rank(_ candidates: [ReviewCandidate], context: RankingContext) async throws -> [RankedCandidate]
}

protocol ExplanationRendering: Sendable {
    func render(_ evidence: DeterministicEvidence) async throws -> GeneratedExplanation
}
```

The `IntelligenceCoordinator` selects a provider by capability, organization policy, device availability, cost/privacy mode, model health, and user setting.

### 21.3 Provider order

Default provider selection:

```text
Typed deterministic parser/template
        ↓ when capability benefits from AI
Foundation Models on-device
        ↓ for custom numeric/embedding models
Core ML on iOS/macOS 26
        ↓ on supported iOS/macOS 27 after final release
Core AI
```

Provider choice is per capability. Core AI does not replace Foundation Models for every language task, and Foundation Models does not replace compact deterministic or tabular models.

### 21.4 Foundation Models provider

Use for:

- Natural-language search to a strongly typed filter.
- Invoice/correction-chain summaries.
- Plain-language rendering of deterministic match evidence.
- Extraction from short user-provided text where deterministic extraction is inconclusive.

Requirements:

- Guided/structured generation into bounded Swift types.
- Strict validation after generation.
- Versioned instructions and prompts.
- Runtime availability checks.
- Context-size budgeting.
- No raw prompt logging.
- Tool calls are read-only unless an explicit user confirmation flow invokes a normal application command.
- On-device mode is the default.

New iOS/macOS 27 capabilities such as dynamic provider profiles or Private Cloud Compute are separate, policy-controlled enhancements. They are not silently enabled for invoice data.

### 21.5 Core ML provider

Core ML is the production custom-model runtime for the iOS/macOS 26 baseline.

Initial model candidates:

- Multilingual sentence embeddings for local semantic search.
- Transfer-title reference classification.
- Counterparty-name similarity/reranking.
- Review-queue prioritization.
- Anomaly indicator for unusual payment timing or amount patterns.

Models remain optional. The server’s deterministic reconciliation result stays primary.

### 21.6 Core AI provider

Core AI is isolated in `KSeFCoreAI27`.

Use it after final platform release for models that benefit from:

- Modern model architectures.
- Stateful inference.
- Explicit specialization and model caching.
- Fine-grained CPU/GPU/Neural Engine selection.
- Ahead-of-time compilation.
- Lower-copy tensor pipelines.

The adapter must:

- Compile only with a toolchain that provides Core AI.
- Be guarded by OS and hardware availability.
- Expose only the stable internal capability protocols.
- Provide identical result validation and provenance as Core ML.
- Fall back to Core ML without changing user-visible correctness.
- Pass numerical comparison tests against the source model and Core ML baseline where both exist.

### 21.7 Deterministic provider

The deterministic provider is always installed and handles:

- KSeF-number recognition.
- Invoice-number tokenization.
- NIP and IBAN validation.
- Date/amount/currency parsing.
- Search filter grammar.
- Evidence-to-text templates.
- Exact local FTS queries.

This provider is the functional baseline and test oracle for fail-closed behavior.

## 22. Intelligent user features

### 22.1 Natural-language search

Example:

```text
“Show overdue incoming invoices from German suppliers over PLN 10,000 from the last quarter.”
```

Output is a typed `InvoiceFilter`, displayed as editable chips before or alongside results:

```text
Direction: Payables
Due: Overdue
Country: Germany
Gross amount: > PLN 10,000
Issue date: previous calendar quarter
```

The model cannot create arbitrary SQL or API parameters. Invalid or unsupported clauses are shown explicitly.

### 22.2 Invoice summary

Summaries contain only facts present in the structured input:

- Parties.
- Amounts.
- Due terms.
- Correction effects.
- Payment evidence.
- Remaining balance.

Generated summaries include provider, model version, creation time, and a “view source fields” action. They are not stored in the legal audit log unless a user explicitly saves them as a note.

### 22.3 Reconciliation explanation

The backend sends deterministic evidence. AI may make it more readable but cannot add reasons.

Example source evidence:

```text
invoice number exact match
counterparty IBAN exact match
currency exact match
amount equals open balance
payment date 2 days before due date
```

The rendered explanation is validated against this closed evidence set.

### 22.4 Semantic local search

A compact embedding model can rank cached invoices by counterparty and descriptive similarity. Exact KSeF number, invoice number, NIP, IBAN, and amount matches always outrank semantic results.

### 22.5 Review prioritization

The client may reorder already-authorized review items by expected user value, such as high amount, overdue exposure, or uncertainty. It does not change backend confidence or auto-match policy.

### 22.6 Anomaly indicators

Anomaly detection is labeled advisory. It can highlight:

- Unusual amount for a counterparty.
- Unexpected account number.
- Payment timing outside normal patterns.
- Possible duplicate transfer title.

It does not claim fraud or block a transaction automatically.

## 23. AI policy and privacy controls

Organization policy values:

```text
aiDisabled
onDeviceOnly
onDeviceWithDownloadableModels
managedNetworkProviderAllowed
```

Default is `onDeviceOnly` where available, with deterministic fallback.

User-facing controls:

- Disable all intelligent features.
- Disable model downloads over cellular.
- Delete downloaded models and local embeddings.
- View active provider and model versions.
- View whether a feature stayed on device.
- Re-run with deterministic mode.

Network-backed intelligence requires:

- Administrator enablement.
- Explicit provider configuration.
- Clear data-category disclosure.
- Per-request or durable user consent according to organization policy.
- Data-processing and retention documentation.
- Redaction/minimization before transmission.
- No use for authoritative settlement actions.

## 24. Model lifecycle and open-source model policy

Every distributed or downloadable model has a machine-readable manifest:

```text
model_id
version
framework: CoreML or CoreAI
sha256
artifact size
minimum OS
supported hardware
input/output schema
languages
license SPDX identifier
source repository
training-data statement
evaluation dataset version
quality metrics
privacy classification
release status
```

Rules:

- No model weight is committed or downloaded without a redistribution-compatible license.
- Model code and weights have separate license records when necessary.
- Hash verification is mandatory before loading.
- Model downloads use HTTPS and signed release metadata.
- Rollback to a known-good model is supported.
- Bad model versions can be disabled through signed server policy without shipping executable code.
- Model outputs include provenance.
- Customer data is not used for training without a separate explicit program and consent.

## 25. AI evaluation gates

Each intelligent capability has a synthetic or properly licensed evaluation corpus.

Required measurements:

### Search interpretation

- Exact schema validity.
- Correct direction, date, amount, status, and counterparty extraction.
- Unsupported-clause detection.
- Polish and English parity.
- Fail-closed rate.

### Explanation rendering

- Factual consistency with evidence.
- No invented invoice, amount, date, or counterparty.
- Readability.
- Language quality.

### Embedding/reranking

- Recall at K for relevant cached invoices.
- Exact-match preservation.
- Latency and energy use by device class.
- Counterparty-name robustness.

### Anomaly indicators

- Precision/recall on synthetic scenarios.
- False-positive rate.
- Stability across model versions.
- Clear advisory wording.

Release blocking rules:

- Structured outputs must validate 100% or fall back.
- Explanation golden tests allow no unsupported factual claims.
- Exact identifiers must never be overridden by semantic similarity.
- A new model cannot replace the current model unless quality and performance thresholds pass.

## 26. App Intents, Siri, Shortcuts, and Spotlight

Start with a narrow, useful system surface.

### App entities

```text
InvoiceEntity
OrganizationEntity
SavedSearchEntity
```

Entities expose minimal display fields, not the full financial model.

### Initial intents

```text
OpenInvoice
OpenReconciliationInbox
FindInvoices
ShowOverdueSummary
RefreshOrganization
```

High-risk settlement mutations are not exposed as first-release voice actions. A future confirm action requires authentication, explicit confirmation, and backend version checks.

### Spotlight privacy

Invoice indexing is disabled by default. Users or organizations may opt into indexing invoice numbers and counterparties. Amounts, bank titles, raw XML, and audit events are excluded. Searchable items use an appropriate data-protection class.

### Runtime handoff

All intents route through one application command layer. Deep-link and intent routing do not manipulate view state through global side effects.

## 27. Widgets

Initial widgets:

```text
Cash overview
Overdue count
Review queue
Sync health
```

Rules:

- Widget data comes from a minimized snapshot, not direct unrestricted database access.
- Values are marked privacy-sensitive.
- Lock-screen presentation redacts according to system privacy and user preference.
- Refresh is best effort.
- Tapping opens a precise deep link.
- No settlement mutation occurs inside a widget in V1.

## 28. Routing and deep links

One typed router supports:

```text
ksef://organization/{id}/overview
ksef://organization/{id}/invoice/{invoiceID}
ksef://organization/{id}/reconciliation/{suggestionID}
ksef://organization/{id}/operations/sync
```

Universal HTTPS links are preferred for production. Routes validate organization access and fetch current data before presentation. A deep link never bypasses authentication or capability checks.

## 29. Security architecture

### 29.1 Threat priorities

- Stolen refresh token.
- Unlocked device exposing invoice or bank data.
- Compromised local cache.
- Malicious deep links or notification payloads.
- Cross-organization cache leakage.
- Sensitive data in logs or crash reports.
- Dependency or model supply-chain compromise.
- Network interception.
- Prompt or model output causing an unauthorized action.
- App extension receiving excessive data.

### 29.2 Controls

- App Sandbox on macOS.
- App Transport Security and standard platform trust evaluation.
- No blanket certificate-pinning policy that creates unsafe emergency bypasses.
- Keychain for refresh tokens and database keys.
- Device-only accessibility for refresh tokens where supported.
- SQLCipher for local database encryption.
- iOS file protection for downloaded sensitive files.
- CryptoKit for hashes and local cryptographic helpers.
- LocalAuthentication for sensitive local actions.
- Minimal entitlements.
- Opaque push payloads.
- Strict universal-link validation.
- Secure cache wipe on remote session revocation or organization removal.
- No KSeF certificate or private key on the client.
- No raw financial data in OSLog by default.
- No third-party telemetry SDK.
- Dependency and model hashes pinned in release metadata.

### 29.3 Local authentication

Biometrics protect app access or selected sensitive operations according to user and organization policy. Biometric success unlocks local material; it does not replace backend authentication or authorization.

### 29.4 Screen privacy

- Sensitive values use privacy-sensitive rendering where supported.
- iPhone app-switcher snapshots may be obscured.
- Mac privacy mode can mask amounts and counterparties.
- Clipboard copies of sensitive fields are explicit and may expire where platform behavior permits.
- Notification previews default to generic wording.

### 29.5 Logging and support bundles

Support bundles are opt-in and reviewable. They may include:

- App version.
- OS/device capability class.
- Non-sensitive error codes.
- Sync cursor metadata.
- Database schema version.
- Model IDs and hashes.

They exclude tokens, invoice XML, bank titles, NIP, IBAN, counterparties, amounts, and user prompts unless the user separately attaches a redacted example.

## 30. Privacy design

The project ships a data inventory that maps each field to:

```text
purpose
storage location
retention
access role
sync behavior
telemetry eligibility
AI eligibility
export/deletion behavior
```

Privacy defaults:

- No analytics collection.
- No cloud AI.
- No Spotlight invoice indexing.
- Generic notification text.
- Limited local raw-file retention.
- Explicit user action for exports.
- Organization policy can reduce cache duration.

The app displays whether data is cached locally and offers a clear cache-removal action.

## 31. Error model and user experience

The backend uses `application/problem+json`. The client maps stable error codes to domain errors:

```text
notAuthenticated
notAuthorized
organizationRemoved
versionConflict
rateLimited
serviceUnavailable
syncStale
invalidDocument
uploadRejected
modelUnavailable
modelInvalidOutput
localDatabaseLocked
localDatabaseCorrupt
networkOffline
```

Every feature supplies:

- Loading state.
- Cached/stale state.
- Offline state.
- Empty state.
- Permission-denied state.
- Recoverable error with retry.
- Non-recoverable error with safe next action.

Technical trace IDs are copyable from a details disclosure, not shown as primary user messaging.

## 32. Performance budgets

These are release targets, measured on representative supported hardware:

| Scenario | Target |
|---|---|
| Warm app launch to cached overview | under 700 ms P50 |
| Cold launch to usable cached UI | under 1.5 s P50 |
| Local exact/FTS search over 50k invoices | under 150 ms P95 |
| Invoice detail from cache | under 100 ms P95 |
| Main-list interaction | sustained platform refresh rate without repeated dropped frames |
| Incremental sync apply of 1,000 changes | under 2 s on representative iPhone |
| Non-AI idle memory on iPhone | under 200 MB target |
| AI model load | lazy, cancellable, with visible progress when material |
| Main-thread blocking I/O | none by design |

Large tables use stable identity, SQL pagination, lazy views, and narrow observation. Derived formatting and AI inference never run repeatedly in `body`.

Core AI/Core ML model budgets are model-specific and include latency, peak memory, energy impact, warm/cold behavior, and eviction policy.

## 33. Observability

### Local

Use OSLog with privacy annotations and signposts for:

- Launch phases.
- Database migration.
- Sync page application.
- API latency.
- Large-list rendering.
- Model load and inference duration.
- Background task completion.

### Remote

Remote telemetry is disabled by default in community builds. Deployments may configure an open protocol endpoint for privacy-safe diagnostics.

Allowed default metrics are aggregate and non-financial:

```text
app version
platform/OS family
operation category
success/failure code
latency bucket
model ID and version
crash-free session indicator
```

No invoice, bank, identity, prompt, or organization content is emitted.

## 34. Testing strategy

### 34.1 Unit tests

- Money and formatting boundaries.
- Domain mapping from generated DTOs.
- Capability decisions.
- Router parsing.
- Retry and backoff.
- Cache retention.
- Pending-action state machine.
- AI result validation.
- Notification redaction.

### 34.2 Database tests

- Fresh install and every migration path.
- SQLCipher open/close and wrong-key behavior.
- FTS normalization.
- Tombstone application.
- Cursor atomicity.
- Crash between page apply and cursor advance.
- Pending-action recovery.
- Organization scoping.

### 34.3 Contract tests

- Generated client builds against the committed OpenAPI contract.
- Decimal and date decoding.
- Unknown fields and enum values.
- Problem-details mapping.
- Cursor pagination.
- SSE reconnection.
- ETag/version conflict.
- Idempotency replay.

A deterministic Rust mock server is shipped for client tests and community development.

### 34.4 Feature tests

- Sign in and organization switch.
- Cached launch while offline.
- Invoice filters and detail.
- Reconciliation confirm/reject/conflict.
- Upload progress and duplicate file.
- Session revocation and data wipe.
- Notification deep link.

### 34.5 UI tests

- iPhone and Mac critical journeys.
- Polish and English.
- Light, dark, increased contrast.
- Large accessibility text.
- VoiceOver smoke tests.
- Keyboard-only Mac workflow.
- Multiple Mac windows.
- Reduced motion.

### 34.6 AI tests

- Deterministic provider contract suite.
- Foundation Models guided-output validation.
- Core ML numerical and performance tests.
- Core AI next-platform numerical comparison.
- Provider-unavailable fallback.
- Model-download corruption.
- Prompt/model version regression corpus.
- No unsupported fact in generated explanations.
- Exact identifiers preserved.

AI tests use deterministic stubs in normal CI and real-device evaluation jobs for framework behavior.

### 34.7 Performance and resilience tests

- 100k cached invoice summaries on Mac.
- 50k on iPhone.
- Rapid organization switching.
- Interrupted sync and upload.
- Low disk space.
- Keychain temporarily unavailable.
- Database corruption recovery.
- Memory pressure during model use.
- Network transitions and captive portal.
- Backend upgrade compatibility.

### 34.8 Security tests

- Malicious universal links.
- Forged notification identifiers.
- Cross-organization local queries.
- Token leakage scans.
- Log redaction tests.
- App Group snapshot minimization.
- SQLCipher key not present in database or preferences.
- Dependency and model signature/hash verification.
- Biometric-policy bypass attempts.

## 35. CI and release engineering

Blocking CI on every pull request:

```text
swift-format check
Swift 6 strict-concurrency build
Swift package tests
OpenAPI generated-client build
unit/database/contract tests
iOS simulator UI smoke tests
macOS UI smoke tests
localization validation
license and dependency policy
secret scanning
```

Scheduled or release CI:

```text
full UI matrix
performance baselines
accessibility audit
real-device Foundation Models evaluation
real-device Core ML evaluation
Xcode 27/Core AI next-platform build
SBOM generation
archive signing
notarization test
upgrade-path tests
```

The Xcode 27/Core AI job remains informational while the SDK is beta and becomes blocking only after an ADR records production adoption.

Actions are pinned to immutable revisions. CI permissions are minimal. Release signing occurs in a protected environment.

## 36. Distribution

### Official iPhone distribution

- Apple App Store and TestFlight.
- Managed bundle identifier and Associated Domains.
- App Store privacy disclosures generated from the maintained data inventory.
- Encryption export-compliance documentation maintained with each release.

### Official macOS distribution

Two supported channels may be offered:

1. Mac App Store build with sandboxed capabilities.
2. Signed and notarized direct-download build for self-hosted and enterprise users.

The direct build uses a signed update feed if automatic updates are enabled. Update code is open source and its signing keys are never stored in the repository.

### Community builds

Community maintainers can build with:

- Their own bundle identifiers.
- Their own Apple Developer team.
- Their own Associated Domains.
- Their own APNs and OIDC configuration.
- A compatible self-hosted Rust backend.

Provisioning profiles, signing certificates, APNs private keys, and official production identifiers are never committed.

## 37. Dependency policy

Principles:

- Prefer Apple frameworks and small audited source dependencies.
- Swift Package Manager is the only package manager for application source.
- `Package.resolved` is committed for app builds.
- Binary-only dependencies are prohibited unless an ADR and security/license review approves them.
- Model artifacts follow the separate model policy.
- Dependency removal must remain practical.

Initial approved dependency classes:

```text
Apple Swift OpenAPI Generator/runtime/URLSession transport
GRDB
SQLCipher community edition built from source
small Apple Swift packages where they materially simplify correct code
```

No third-party analytics or authentication UI SDK is required.

Each dependency must have:

- Compatible license.
- Active maintenance review.
- Security history review.
- Pinned release.
- SBOM entry.
- Documented reason for inclusion.

## 38. Open-source governance

The whole project uses:

```text
Apache-2.0
```

unless a file or model artifact carries its own compatible license declaration.

Governance requirements:

- Developer Certificate of Origin sign-off.
- Public maintainer and reviewer roles.
- `CONTRIBUTING.md` with Xcode, signing-free test, mock server, and fixture setup.
- `SECURITY.md` with private vulnerability reporting.
- `CODE_OF_CONDUCT.md`.
- Architecture Decision Records.
- RFC process for public API, persistence, security, AI provider, and model changes.
- CODEOWNERS for security, persistence, API contract, and AI/model directories.
- Public roadmap and changelog.
- Synthetic fixtures only.
- “Not an official Ministry of Finance product” notice.
- Trademark policy separating source-code rights from official app branding.

Community contributors can add:

- Localizations.
- Bank import UX.
- Additional AI provider adapters.
- Model manifests and evaluations.
- Accessibility improvements.
- Self-hosting documentation.

Financial truth and security boundaries require maintainer review even when extension points are public.

## 39. Supply-chain security

Release requirements:

- Dependency lock files.
- Source and model SBOMs.
- Signed Git tags.
- Signed/notarized Apple artifacts.
- Build provenance.
- Secret scanning.
- License scanning.
- Renovation/update automation with tests.
- Model artifact hashes and signed manifests.
- No unreviewed executable scripts from dependencies.
- Reproducible generated API output where toolchains permit.

The project publishes checksums for direct-download Mac artifacts and model assets.

## 40. Production-readiness gates

The apps are not called production-ready until all gates pass.

### 40.1 Functional gate

- Complete iPhone and Mac critical workflows.
- Correct offline/stale/pending states.
- Backend conflict handling.
- Organization and capability behavior.
- Upgrade from previous release candidate.

### 40.2 Financial correctness gate

- Client displays exact server monetary values.
- No floating-point money path.
- Settlement state cannot be changed by AI output alone.
- Pending mutations are never confused with accepted state.
- Correction relationships and evidence provenance are visible.

### 40.3 Security and privacy gate

- Threat model reviewed.
- Independent security review of token, local database, deep-link, and extension boundaries.
- Log and crash-report redaction verified.
- Session revocation and cache wipe tested.
- SQLCipher key handling verified.
- App Store privacy declarations reviewed.

### 40.4 Accessibility gate

- Critical flows complete with VoiceOver and keyboard.
- Dynamic Type and contrast pass.
- Charts have textual equivalents.
- Polish and English accessibility labels complete.

### 40.5 Performance gate

- Launch, search, list, sync, and memory budgets meet targets on representative devices.
- No unexplained hangs or main-thread I/O.
- Model loading does not destabilize the app.

### 40.6 AI gate

- Every feature has a deterministic fallback.
- Provider availability behavior tested.
- Evaluation thresholds pass.
- No unsupported factual explanation in golden tests.
- On-device/network disclosure is accurate.
- Core AI is not promoted from experimental until final SDK and regression gates pass.

### 40.7 Operations and distribution gate

- TestFlight and notarized Mac release rehearsed.
- Crash symbolication works without collecting sensitive content.
- Upgrade and rollback runbooks exist.
- Support bundle redaction works.
- Backend compatibility matrix published.

### 40.8 Open-source release gate

- License headers and notices complete.
- DCO and governance files present.
- Clean-room synthetic sample data.
- Community build succeeds without production secrets.
- Mock backend and contributor setup documented.
- SBOM, signatures, checksums, and provenance published.

## 41. Implementation sequence

### Phase 0 — client foundation and contract spike

- Monorepo/client workspace structure.
- Stable Xcode 26 build.
- Swift 6 strict concurrency.
- Generated OpenAPI client against Rust mock server.
- PKCE/OIDC prototype.
- SQLCipher/GRDB encrypted cache prototype.
- Delta sync and cursor recovery proof.
- iPhone and Mac app shells.
- Intelligence provider interfaces with deterministic implementation.

### Phase 1 — read-only financial workspace

- Session and organization selection.
- Overview.
- Invoice lists, filters, search, and detail.
- Correction relationships.
- Offline cache and freshness.
- Sync health.
- Polish and English localization.
- Accessibility baseline.

### Phase 2 — reconciliation and banking

- Bank transaction list.
- File upload.
- Reconciliation inbox.
- Confirm/reject with optimistic concurrency.
- Split allocation editor.
- Manual settlement drafts and server confirmation.
- Audit history.

### Phase 3 — system integrations

- APNs.
- Background refresh.
- Widgets.
- App Intents and Shortcuts.
- Spotlight opt-in.
- Direct Mac distribution pipeline.

### Phase 4 — production intelligence on OS 26

- Foundation Models typed search and summaries.
- Core ML embeddings/reranking.
- AI policy UI.
- Model manifests/downloads.
- Evaluation harness.
- Deterministic fallback validation.

### Phase 5 — Core AI adoption

Begins only when the iOS/macOS 27 SDK is final:

- Compile and numerical validation of Core AI adapter.
- Core AI model specialization/cache strategy.
- Performance comparison against Core ML.
- Release ADR.
- Gradual rollout with fallback and kill switch.

### Phase 6 — production and community hardening

- Security review.
- Performance audit.
- Accessibility audit.
- Full release provenance.
- Community deployment documentation.
- Public stable API and model policies.

## 42. Key risks and mitigations

| Risk | Mitigation |
|---|---|
| Core AI is beta and changes before final release | Isolated adapter, non-blocking beta CI, stable OS 26 baseline, Core ML fallback |
| Apple Intelligence is unavailable on some devices or disabled | Runtime capability checks and deterministic fallback |
| AI invents financial facts | Typed outputs, closed evidence inputs, validation, provenance, no authoritative mutations |
| Local cache exposes sensitive data | SQLCipher, Keychain key, App Sandbox, iOS file protection, limited raw-file cache |
| Client and server state diverge | Durable change cursor, versioned mutations, ETags, tombstones, no last-write-wins |
| Complex SwiftUI state causes performance problems | Narrow observation, explicit actors, paged SQL, stable identities, Instruments gates |
| Open-source build depends on private Apple credentials | Community bundle configuration, mock server, unsigned test paths, no committed secrets |
| Model licensing blocks redistribution | Mandatory SPDX/model manifest and separate weight review |
| App extensions leak data | Minimized snapshot store, protection class, no full database access |
| Notifications expose financial details | Opaque payloads and generic default text |
| Mac and iPhone UX drift | Shared domain/design system plus platform-specific acceptance tests |

## 43. Acceptance criteria for this design

The client design is accepted when the project commits to:

1. Native SwiftUI iPhone and macOS applications.
2. iOS/macOS 26 production baseline.
3. Stable production builds never depending on beta Core AI APIs.
4. Core ML and deterministic fallbacks for custom intelligence.
5. Core AI as an isolated iOS/macOS 27 enhancement after final SDK release.
6. Rust backend as the sole financial authority.
7. Generated OpenAPI client and durable delta synchronization.
8. Encrypted GRDB/SQLCipher cache with Keychain-held key.
9. Swift 6 strict concurrency and small feature modules.
10. Platform-specific Mac and iPhone workflows.
11. Narrow App Intents, privacy-safe widgets, and explicit Spotlight opt-in.
12. AI provider policy, provenance, evaluation, and model licensing.
13. Complete security, accessibility, performance, release, and open-source gates.
14. Apache-2.0 source licensing with public governance and community-build support.

## Appendix A — Required backend contract refinements

The following items should be added to the Rust backend implementation plan before client work begins:

1. Client bootstrap and durable delta-change endpoints.
2. SSE event-hint endpoint aligned with the change cursor.
3. Device registration, APNs token, and session-revocation resources.
4. Client policy endpoint for cache, notification, Spotlight, and AI rules.
5. Backend compatibility metadata.
6. Resource version/ETag on every reviewable mutation.
7. Opaque notification event identifiers.
8. OpenAPI examples and deterministic mock fixtures for every client-critical operation.
9. Support for exact decimal strings and unknown-enum forward compatibility.
10. Server-side permission and organization context included in bootstrap/session responses.

## Appendix B — Initial public Swift interfaces

Illustrative interfaces; exact names may change during implementation without changing the architecture:

```swift
public protocol InvoiceRepository: Sendable {
    func observeInvoices(_ query: InvoiceQuery) -> AsyncThrowingStream<[InvoiceSummary], Error>
    func invoice(id: InvoiceID) async throws -> InvoiceDetail?
}

public protocol ClientSynchronizing: Sendable {
    func bootstrap() async throws
    func synchronize() async throws -> SyncOutcome
    var state: AsyncStream<ClientSyncState> { get }
}

public protocol ReconciliationCommands: Sendable {
    func confirm(_ command: ConfirmSuggestion) async throws -> ReconciliationResult
    func reject(_ command: RejectSuggestion) async throws -> ReconciliationResult
}

public struct IntelligenceProvenance: Sendable, Codable, Equatable {
    public let providerID: String
    public let modelID: String?
    public let modelVersion: String?
    public let promptVersion: String?
    public let execution: ExecutionLocation
    public let generatedAt: Date
}
```

## Appendix C — External technical references

- Apple, “What’s new in iOS 27”: <https://developer.apple.com/ios/whats-new/>
- Apple Core AI overview: <https://developer.apple.com/core-ai/>
- Apple Core AI documentation: <https://developer.apple.com/documentation/coreai/>
- Apple Foundation Models documentation: <https://developer.apple.com/documentation/foundationmodels/>
- Apple Foundation Models updates: <https://developer.apple.com/documentation/updates/foundationmodels>
- Apple Core ML documentation: <https://developer.apple.com/documentation/coreml/>
- Apple App Intents documentation: <https://developer.apple.com/documentation/appintents/>
- Apple Swift OpenAPI Generator: <https://github.com/apple/swift-openapi-generator>
- Apple CryptoKit documentation: <https://developer.apple.com/documentation/cryptokit/>
- Apple Security documentation: <https://developer.apple.com/documentation/security/>
- Apple Background Tasks documentation: <https://developer.apple.com/documentation/backgroundtasks/>
- GRDB: <https://github.com/groue/GRDB.swift>
- SQLCipher: <https://github.com/sqlcipher/sqlcipher>
