# Localization baseline (Apple UI — EN / PL)

**Status:** Partial product-chrome baseline only — **not** a full bilingual audit and **not** Gate §40.4 / design-system l10n complete.

| Field | Value |
|---|---|
| Branch | `feat/andrzej_apple-clients-phase0` |
| Implementation SHA | `265c88e` (Banking bank-import-format EN/PL; prior settlement-kind `7632ecc`; prior deletion-status `30f9420`; prior sync-freshness-status `4a46861`; prior bank-import-status `a6ba136`; prior connection-status `362e206`; prior sync-run-status `b74cc66`; prior export-status `551b8f0`; prior audit-resourceType `add77ba`; prior audit-action `abf67ee`; prior dead-letter job-kind `867be97`; prior shell deep-link unavailable `290313f`; prior Reports+Members A11y hints `0eabf4b`; prior main-screen hints `6462f43`; prior secondary-chrome `1819056`) |
| Catalog | `clients/apple/Apps/Shared/Resources/Localizable.xcstrings` + `AppShortcuts.xcstrings` (`sourceLanguage` `en`, locales `en` + `pl`) |
| Scope | Primary chrome + primary actions on Overview / Invoices / Review / Banking / Operations / Settings, settlement/recon **primary** chrome (split / combine / partial amount errors / overpayment consent / classify / FX mismatch banners + button titles), Operations **sync-health / dead-letters** chrome (degraded SSE, empty states, quarantine/attempts counts), Settings **privacy export / deletion** chrome (confirm dialogs, privacy footer, export status line), Settings **disclaimer / secondary chrome paragraph** (independent-project disclaimer on Settings + iOS More; single LocalizedStringKey), Banking **list / import** chrome (empty state, format help, choose/drop file, last-import labels, reverse confirm body, available-amount line), Overview **amount / freshness / due-soon** rows via `String(localized:)`, Review / reconciliation **suggestion-list / confirm-reject / empty-state** chrome, Invoices **list / detail** chrome (filter chips + unsupported-clause caption, list empty states, detail offline/unavailable empty states, section titles) + invoice detail **actions / provenance + corrections / pair-exposure** chrome (download source, reverse settlement dialog, record/allocate links, settlement kind/confirmed labels, KSeF number / resource version, pair-exposure section + relation `displayLabel` roles) + invoice detail **field labels / advisory / local-note / pending-review** chrome (Number/Direction/Payment/Gross/Open/Overpaid by, State/Due date/Open balance/Bank account, Name/NIP, Issue/Sale/Due/Gross/VAT/Open, Generate/Show template summary buttons, local-note draft/save/queued notice, pending confidence/bank format keys) + invoice detail **download status + template/FM summary body** chrome (`Saved %@` success line; template body format keys `Invoice %@` / `gross %@ %@` / `open %@ %@` / `payment %@` / `issued %@` / `due %@` / `NIP %@` with localized Receivable/Payable/payment-state labels; FM path `fm.summary.v2` best-effort PL via `userLanguageCode`; invoice detail download failure closed via LocalAuth/session/capability + generic fallback (system-LA free-form on `LocalAuthError.failed` open); **not** guaranteed FM free-form prose), plus Reports **aging / cash-flow** chrome (section headers, metadata rows, empty/refresh, bucket labels, footers, a11y summaries), plus Mac **menu / CommandMenu / keyboard-shortcut titles + Settings shortcut help footer** (⌘K/⌘R/⇧⌘R/⌥⌘I command labels + Settings shortcut list titles + shortcut help footer prose; **not** full Mac chrome beyond menus/shortcuts), plus **Widget / App Intent** chrome (widget configuration titles/descriptions/body labels + intent titles/descriptions/shortcut short titles + overdue-summary dialogs + App Shortcut spoken phrases/synonyms in `AppShortcuts.xcstrings`), plus **Support-bundle UI** chrome (Settings link + nav title, disclosure, generate/review/share/copy, blocked format), plus **Client policy / Spotlight privacy** chrome (nav/section titles, Spotlight indexing toggle + off-by-default indexing privacy footer, AI/cache/notification/local-auth labels + save), plus **Organization Members / KSeF connections** Settings chrome (Members list/empty/role footer + Role/No-email labels + **role display labels** Owner/Administrator/… + **a11y combine/picker** format keys; KSeF connections nav/empty/capability/section/footer + status-until format; API role wire enums unchanged), plus **LocalAuth prompts / biometric gate** chrome (Face ID / Touch ID `localizedReason` strings for all `SensitiveLocalAction` cases + Simulator skip notice) + **LocalAuthError closed cancel/failure** chrome (`cancelled` + unavailable-device/platform + generic-fail fallbacks via `String(localized:)`; **not** system-LA free-form `localizedDescription` on `.failed`), plus **Split / combine / classify closed validation banners** chrome (`SplitAllocationDraft` / `CombineAllocationDraft` / `ClassifyBankTransactionDraft` `ValidationError.description` + classify reason labels via `String(localized:)`; overpayment-consent siblings already catalogued), plus **AppEnvironment closed mutation capability / conflict / offline banners** chrome (capability missing, version-conflict refresh, queued-offline, review failed/FX mismatch closed fallbacks, no-import-to-reverse, no-org-membership via `String(localized:)`; **not** `String(describing: error)` / `problem.detail` / LocalAuth `localizedDescription` free-form), plus **AppEnvironment closed load-path session / capability banners** chrome (`Not enrolled` / `Session revoked` / `No organization selected` / `Capability organization.manage required` via `String(localized:)` on Reports / Members / invoice-detail load paths; **not** `String(describing: error)` free-form), plus **Enrollment / OIDC sign-in + Organization picker** chrome (server URL, IdP button/labels/footer, enrollment token path, full `OIDCUserMessage` error path, org list empty/footer/`NIP %@`; **not** raw `error.localizedDescription` from non-OIDC enroll failures), plus **Manual settlement editor** chrome (nav title, Invoice/Settlement sections, Open balance / Method / Note fields, credit-note caption, method labels via `Cash payment`/`Card`/`Compensation`/`Other`, validation errors, pending/confirm/footer/role-gate copy), plus **Split / combine secondary** chrome (Available/Allocation lines/Select…/Add line/Optional note, unmatched section, Selected total, conservation footers, confirm format keys), plus Review **comparison field / evidence chip** chrome (panel field labels ID/Booking date/Amount/…, Credit/Debit/Not in local cache values, closed evidence-chip labels, empty/a11y evidence chrome, Mac Open invoice window; domain keeps English catalog keys), plus Review **anomaly advisory messages + engine/version footer** chrome (closed `DeterministicAnomalyScorer` messages via `String(localized:)` at score time; `Advisory: %@` a11y; `engine %@ · v%@` footer), plus Mac **window scene titles** chrome (`WindowGroup(Text("Invoice"))` / `Text("Reconciliation")` → catalog Faktura / Rozliczenie; main brand `KSeFolio` unchanged / identical EN+PL; **not** download failure / FM free-form / secondary Mac chrome beyond scene titles + menus/shortcuts) |
| Automated checks | `LocalizationCatalogTests.criticalKeysResolveInEnglishAndPolish` + `appShortcutSpokenPhrasesResolveInEnglishAndPolish` (catalog JSON; **not** runtime `Bundle` lookup in SPM host) |
| Full screen-by-screen PL/EN VoiceOver | **Open** |
| Secondary surfaces (guaranteed FM free-form) | **English-first** / incomplete |

Related: [accessibility-baseline.md](accessibility-baseline.md), [accessibility checklist](../apple/accessibility-checklist.md), [spec coverage matrix](../architecture/spec-coverage-matrix.md).



## Banking bank-import-format EN/PL l10n wave (honest)

Survey after Invoice detail settlement-kind closed (`7632ecc`): Bank Import last-import Format still showed raw `result.formatId` wire beside already-catalogued Status/Format/Transactions chrome. Wave extracts `BankImportFormatLabel` + catalogs the closed OpenAPI/server set (3: camt.053/mt940/csv) — **Partial**; unknown formats stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#banking-bank-import-format-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed bank-import `formatId` labels (3) | **Partial** | unknown formats wire-raw |
| Bank Import last-import Format wiring | **Partial** | — |
| Unknown `formatId` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Invoice detail settlement-kind EN/PL l10n wave (honest)

Survey after Settings deletion-status closed (`30f9420`): invoice detail still localized settlement `kind` only via a private inline helper beside already-catalogued Allocation/Manual/Reversal. Wave extracts `SettlementKindLabel` + keeps the closed set (3: allocation/manual/reversal) — **Partial**; unknown kinds stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#invoice-detail-settlement-kind-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed settlement `kind` labels (3) | **Partial** | unknown kinds wire-raw |
| Invoice detail settlement row / reverse dialog wiring | **Partial** | — |
| Unknown `kind` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Settings deletion-status EN/PL l10n wave (honest)

Survey after Overview/Operations sync-freshness-status closed (`4a46861`): Settings privacy deletion success still showed only server `legalHoldNote` free-form beside already-catalogued export status line. Wave extracts `DeletionStatusLabel` + catalogs the closed OpenAPI set (4: recorded/operator_review/completed/rejected; reuses Completed) + `Deletion %@ — id %@.` success line — **Partial**; unknown statuses stay wire-raw; `legalHoldNote` still appended free-form; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#settings-deletion-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed deletion `status` labels (4) | **Partial** | unknown statuses wire-raw |
| Settings deletion success line wiring | **Partial** | — |
| Unknown `status` wire | **Open** | wire-raw |
| Deletion success `legalHoldNote` | **Open** | server free-form (appended) |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Overview/Operations sync-freshness-status EN/PL l10n wave (honest)

Survey after Banking bank-import-status closed (`a6ba136`): Overview / Operations freshness rows still fell through to raw `freshness.status` when `known` without `lastSuccessAt` (and localized `unknown` only inline). Wave extracts `SyncFreshnessStatusLabel` + catalogs the closed OpenAPI set (2: known/unknown; reuses Unknown) — **Partial**; unknown statuses stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#overviewoperations-sync-freshness-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed freshness `status` labels (2) | **Partial** | unknown statuses wire-raw |
| Overview / Operations freshness wiring | **Partial** | — |
| Unknown `status` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Banking bank-import-status EN/PL l10n wave (honest)

Survey after Settings KSeF connection-status closed (`362e206`): Bank Import last-import Status still showed raw `result.status` wire. Wave extracts `BankImportStatusLabel` + catalogs the closed OpenAPI/server set (5: quarantined/parsed/committed/reversed/failed; reuses Failed) — **Partial**; unknown statuses stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#banking-bank-import-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed bank-import `status` labels (5) | **Partial** | unknown statuses wire-raw |
| Bank Import last-import Status wiring | **Partial** | — |
| Unknown `status` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Settings KSeF connection-status EN/PL l10n wave (honest)

Survey after Operations sync-run-status closed (`b74cc66`): Settings KSeF connections still interpolated raw `c.status` into the status·until line. Wave extracts `ConnectionStatusLabel` + catalogs the closed server set (3: active/rotated/revoked; reuses Active) — **Partial**; unknown statuses stay wire-raw; connection manage mutations still hold-out; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#settings-ksef-connection-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed connection `status` labels (3) | **Partial** | unknown statuses wire-raw |
| Settings connections status·until wiring | **Partial** | — |
| Unknown `status` wire | **Open** | wire-raw |
| Connection manage mutations | **Open** | hold-out (create/revoke/rotate) |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Operations sync-run-status EN/PL l10n wave (honest)

Survey after Settings export-status closed (`551b8f0`): Operations sync-run rows still localized `status` / `skipReason` only via private inline helpers. Wave extracts `SyncRunStatusLabel` + catalogs the closed server set (5 statuses + `no_credentials`) — **Partial**; unknown status/skipReason stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#operations-sync-run-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed sync-run `status` labels (5) | **Partial** | unknown statuses wire-raw |
| Closed sync-run `skipReason` (`no_credentials`) | **Partial** | unknown reasons wire-raw |
| Operations sync-run row wiring | **Partial** | — |
| Unknown `status` / `skipReason` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Settings export-status EN/PL l10n wave (honest)

Survey after Settings privacy export success line still interpolated raw `export.status` into `Export %@ — id %@.` Wave extracts `ExportStatusLabel` + catalogs the closed server set (4: queued/running/completed/failed) — **Partial**; unknown statuses stay wire-raw; deletion success still uses server `legalHoldNote` free-form; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#settings-export-status-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed export `status` labels (4) | **Partial** | unknown statuses wire-raw |
| Settings export success line wiring | **Partial** | — |
| Unknown `status` wire | **Open** | wire-raw |
| Deletion success status | **Partial** | closed in sibling deletion-status wave |
| Deletion success `legalHoldNote` | **Open** | server free-form (appended) |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Operations audit-resourceType EN/PL l10n wave (honest)

Survey after Operations audit-action closed (`abf67ee`): audit rows still showed raw `resourceType` wire beside localized actions. Wave extracts `AuditResourceTypeLabel` + catalogs the closed server set (13) — **Partial**; unknown types stay wire-raw; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#operations-audit-resourcetype-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed audit `resourceType` labels (13) | **Partial** | unknown types wire-raw |
| Operations audit row wiring | **Partial** | — |
| Unknown `resourceType` wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Operations audit-action EN/PL l10n wave (honest)

Survey after Operations dead-letter job-kind closed (`867be97`): audit rows still showed raw `action` wire for allocate/manual/reverse, classify, sync enqueue, privacy export/deletion, and member role change beside the prior seven closed labels. Wave extracts `AuditActionLabel` + catalogs the extended closed set — **Partial**; unknown actions stay wire-raw; `resourceType` closed in the sibling wave above; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#operations-audit-action-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Prior closed audit actions (7) + aliases | **Partial** | extracted to helper |
| Extended closed audit actions (10) | **Partial** | — |
| Unknown action wire | **Open** | wire-raw |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Operations dead-letter job-kind EN/PL l10n wave (honest)

Survey after Operations sync-health / dead-letter chrome catalogued attempts/requeue but still showed raw `job.kind` wire values. Wave catalogs the four closed server kinds only (`reconcile_org` / `bank_import.parse` / `ksef.sync` / `org.export`) via `DeadLetterJobKindLabel` + row a11y combine — **Partial**; unknown kinds and `lastError` stay free-form; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#operations-dead-letter-job-kind-enpl-l10n-wave-2026-07-23).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Closed dead-letter `job.kind` labels (4) | **Partial** | unknown kinds wire-raw |
| Dead-letter row a11y combine | **Partial** | walks empty |
| `lastError` free-form | **Open** | server free-form |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Shell deep-link unavailable EN/PL l10n wave (honest)

Survey after main-screen A11y hints closed (`0eabf4b`): the remaining closed English-first deep-link / shell unavailable set beside already-catalogued `Invoice unavailable` / Mac Open Selected Invoice was still catalog-missing (`Bank transaction unavailable`, `Synchronize and try again.`, `Open Linked Invoice in New Window`). Wave catalogs those three keys only — **Partial**; brand `KSeFolio` unchanged; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#shell-deep-link-unavailable-enpl-l10n-wave-2026-07-22).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Bank transaction unavailable | **Partial** | walks empty |
| Synchronize and try again. | **Partial** | walks empty |
| Open Linked Invoice in New Window | **Partial** | walks empty |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Main-screen A11y hints EN/PL l10n wave (honest)

Survey after Settings A11y foundation (`4e335f3`) and later Reports/Members foundations (`a39bd18` / `01df890`): closed English-first VoiceOver **hints** (and a few ellipsis-free / FX / refresh labels) on Overview / Invoices detail / Review / Banking / Operations / Settings were catalogued at `6462f43`; Reports + Members hints/refresh labels were still catalog-missing. Wave catalogs those hints/labels only — **Partial**; walks empty; **not** VoiceOver Done / full l10n / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#main-screen-a11y-hints-enpl-l10n-wave-2026-07-22).

| Surface | Catalog | Open hold-outs |
|---|---|---|
| Settings privacy / export / deletion hints + ellipsis-free labels | **Partial** | walks empty |
| Overview refresh / switch-org hints | **Partial** | walks empty |
| Banking list/import / classify hints + classify label | **Partial** | walks empty |
| Review confirm/reject/FX hints + FX labels | **Partial** | walks empty |
| Operations refresh/trigger/requeue/degraded hints | **Partial** | walks empty |
| Invoice detail summary/reverse/note/download hints | **Partial** | walks empty |
| Reports refresh / aging + cash-flow hints + refresh label | **Partial** | walks empty |
| Members refresh / role-picker hints + refresh label | **Partial** | walks empty |
| Full VoiceOver / Gate §40.4 / full l10n | **Open** | — |

## Secondary-chrome EN/PL l10n wave (honest)

Wave closed for **catalog keys only** (content `1819056`). Invoice detail download failure maps LocalAuth/session/capability to catalog keys plus a closed generic fallback (system-LA free-form on `LocalAuthError.failed` stays open). Guaranteed FM free-form prose remains **open** — **not** full PL/EN audit / §40.4. Closed-banner progression is tracked separately below. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#secondary-chrome-enpl-l10n-wave-2026-07-22).

| Surface | Content SHA | Catalog | Open hold-outs |
|---|---|---|---|
| Invoice detail actions / provenance + corrections / pair-exposure | `0b2e1fd` | **Partial** | — |
| Invoice detail field labels / advisory / local-note / pending-review | `b5ef2a0` | **Partial** | — |
| Invoice detail download success + template/FM summary body | `16ddab8` | **Partial** | FM free-form best-effort only |
| Split / combine secondary chrome | `6f7e1fe` | **Partial** | — |
| Review comparison field / evidence chip chrome | `642d98f` | **Partial** | — |
| Review anomaly advisory + engine/version footer | `68e5a42` | **Partial** | — |
| Mac window scene titles (Invoice / Reconciliation; brand main unchanged) | `24241ea` | **Partial** | — |
| Invoice detail download failure | `1819056` | **Partial** | system-LA free-form on `LocalAuthError.failed` |
| Guaranteed FM free-form | — | **Open** | English-first / best-effort |

Automated: `LocalizationCatalogTests` critical-key + App Shortcut phrase subset (catalog JSON; **not** runtime `Bundle` lookup in SPM host).

## Closed-banner EN/PL l10n wave (honest)

Wave closed for **catalog keys only** (content `a0a2a0e`): LocalAuthError closed cancel/failure → Split/combine/classify closed validation → AppEnvironment mutation capability/conflict/offline banners → AppEnvironment load-path session/capability banners. System-LA free-form on `LocalAuthError.failed`, server/`problem.detail` mutation free-form, and load-path `String(describing:)` remain **open** — **not** full PL/EN audit / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#closed-banner-enpl-l10n-wave-2026-07-22).

| Surface | Content SHA | Catalog | Open hold-outs |
|---|---|---|---|
| LocalAuthError closed cancel/failure | `59e9335` | **Partial** | system-LA free-form open |
| Split / combine / classify closed validation banners | `f4556ed` | **Partial** | — |
| AppEnvironment closed mutation capability / conflict / offline banners | `8d1eff6` | **Partial** | server/problem free-form open |
| AppEnvironment closed load-path session / capability banners | `a0a2a0e` | **Partial** | `String(describing:)` open |
| System-LA / problem.detail / String(describing:) free-form | — | **Open** | English-first / best-effort |

Automated: `LocalizationCatalogTests` critical-key subset (catalog JSON; **not** runtime `Bundle` lookup in SPM host).

## Approach

SwiftUI `Text("…")` / `Label("…")` / `navigationTitle("…")` / `Tab("…")` / `Button("…")` use `LocalizedStringKey` and resolve against the app String Catalog when the key exists. Explicit `String(localized:)` is used where the API takes a plain `String` (invoice list titles, payment-state badges, filter chip labels in `InvoiceFilterMatching`, bank credit/debit labels, overpayment-consent / partial-amount validation banners, FX mismatch summaries, Operations sync-run / dead-letter counts, Settings export status, Overview amount/link titles, recon comparison panel titles, detail direction labels and ternary empty-state copy, Reports aging/cash-flow bucket labels + a11y summaries in `AgingReportDTO` / `CashFlowReportDTO`). Concatenated `Text("a" + "b")` is avoided for localizable copy (forces verbatim `String`). Ternary `ContentUnavailableView` / `Text` titles are split or wrapped in `String(localized:)` so they do not bypass the catalog as plain `String`.

macOS sidebar destinations keep English `rawValue` for selection identity and display via `LocalizedStringKey` (`titleKey`). Widget extensions include `Apps/Shared/Resources` so configuration/body `LocalizedStringKey` resolves against the shared catalog. App Intent titles/descriptions/shortcut short titles use `LocalizedStringResource` (catalog keys); overdue-summary dialogs use `String(localized:)`. App Shortcut spoken phrases / synonyms localize via dedicated `AppShortcuts.xcstrings` (`${applicationName}` token; Swift source keeps `\(.applicationName)`). Support-bundle review chrome uses `LocalizedStringKey` for Form copy; blocked-error uses `String(localized:)` with `Bundle blocked: %@`. Client policy / Spotlight chrome uses `LocalizedStringKey` for Form labels/toggles/footer; AI/allowed/denied/retention/save labels use `String(localized:)`. Members chrome uses `LocalizedStringKey` for section/nav/empty/footers/role/no-email; role **display** labels + a11y combine/picker use `String(localized:)` while Picker tags / API calls keep wire enums (`owner`/`administrator`/…); KSeF connections chrome uses `LocalizedStringKey` for nav/section/empty/capability/footer and `String(localized:)` for the status-until line. LocalAuth Face ID / Touch ID prompts use `String(localized:)` in `LocalAuthGate.reason(for:)` (LA `localizedReason`) and for the Simulator skip notice on Settings / mutation surfaces. `LocalAuthError.cancelled` and closed unavailability/generic-fail fallbacks use `String(localized:)` (catalog keys); system-LA free-form on `.failed` stays pass-through when LocalAuthentication supplies `localizedDescription`. Enrollment / OIDC chrome uses `LocalizedStringKey` for Form sections/buttons/labels; OIDC failures use `OIDCUserMessage.localizedString` (`String(localized:)`); invalid-URL validation uses `String(localized:)`. Organization picker empty/footer uses `LocalizedStringKey`; NIP captions use `String(localized:)` with `NIP %@` (concatenated footer Text avoided). Manual settlement editor uses `LocalizedStringKey` for Form sections/fields/buttons/footers/confirm; method **display** labels + validation `description` use `String(localized:)` (`Cash payment` avoids colliding with widget `Cash` → `Środki`). Split / combine / classify **closed validation banners** use `String(localized:)` on draft `ValidationError.description` (and classify reason labels); overpayment-consent cases were already catalogued. AppEnvironment **closed mutation capability / conflict / offline banners** use `String(localized:)` (capability missing, version-conflict refresh, queued-offline, review failed/FX mismatch closed fallbacks, no-import-to-reverse, no-org-membership); AppEnvironment **closed load-path session / capability banners** use `String(localized:)` (`Not enrolled` / `Session revoked` / `No organization selected` / `Capability organization.manage required` on Reports / Members / invoice-detail load paths); `String(describing: error)`, `problem.detail`, and LocalAuth `localizedDescription` stay free-form. Split / combine secondary chrome uses `LocalizedStringKey` for section/field/button/footer labels; interpolated confirm / picker / avail-date lines use `String(localized:)` format keys. Review reconciliation comparison field / evidence chip labels keep English catalog keys in `ReconciliationComparisonMapping` (stable privacy-mask switches); `ReconciliationDetailView` localizes labels/values at display via `String(localized: String.LocalizationValue(_:))` plus chip format keys `%@ · +%lld` / `%@, %lld points`, empty evidence caption, Deterministic evidence a11y, and Mac Open invoice window. Closed anomaly advisory messages localize in `DeterministicAnomalyScorer` via `String(localized:)` (currency format key + two static messages); inbox/detail a11y uses `Advisory: %@`; engine/version footer uses `engine %@ · v%@`. Mac window scene titles use `WindowGroup(Text(…))` so Invoice / Reconciliation resolve against the catalog (main brand `KSeFolio` stays identical EN/PL). Invoice detail actions / pair-exposure use `LocalizedStringKey` for section/button/footer chrome; relation `displayLabel` roles + settlement kind labels + reverse-confirm format use `String(localized:)` (wire `kind` / role enums unchanged). Invoice detail field labels / advisory / local-note use `LocalizedStringKey` for `LabeledContent`/buttons/`TextField`; pending-review confidence/bank lines + queued-note notice use `String(localized:)`. Invoice detail download success uses `String(localized:)` with `Saved %@` (simulator LocalAuth notice already catalogued; concatenates notice + saved). Template summary body in `DeterministicDocumentSummarizer` uses `String(localized:)` format keys + Receivable/Payable/payment-state display labels (wire enums unchanged). FM summary (`fm.summary.v2`) passes `userLanguageCode` and instructs Polish when `pl` — best-effort, not catalog-guaranteed free-form prose. Invoice detail download failure maps LocalAuth/session/`notAuthorized` to catalog keys plus closed generic `Couldn't download invoice source.` (system-LA free-form on `LocalAuthError.failed` stays open).

## Covered keys (primary chrome + actions)

Representative catalog keys with honest PL domain wording (invoice / settlement / operations / privacy / banking / review):

| Key (EN source) | PL |
|---|---|
| Overview | Przegląd |
| Invoices / Receivables / Payables | Faktury / Należności / Zobowiązania |
| Review | Weryfikacja |
| Operations | Operacje |
| Settings / Privacy / Privacy mode | Ustawienia / Prywatność / Tryb prywatności |
| Export organization data… / ? / Start export | Eksportuj dane organizacji… / Eksportować…? / Rozpocznij eksport |
| Request account deletion… / ? / Request deletion | Poproś o usunięcie konta… / Poprosić…? / Poproś o usunięcie |
| Export / deletion confirm dialog bodies | Asynchroniczny eksport… / Czyści sesje… blokada prawna… |
| Export %@ — id %@. | Eksport %@ — id %@. |
| Privacy footer (export / deletion / LocalAuth / anomaly) | Tryb prywatności… eksport… usunięcie… blokada prawna… |
| Bank Transactions / Bank Import / Classify / Classify… | Transakcje bankowe / Import bankowy / Klasyfikuj / Klasyfikuj… |
| No bank transactions / Import a statement… | Brak transakcji bankowych / Zaimportuj wyciąg… |
| Supported formats (CAMT/MT940/CSV) | Obsługiwane formaty… |
| Choose file… / Or drop a statement… | Wybierz plik… / Lub upuść plik wyciągu… |
| Last import / Transactions / Format / Reverse import | Ostatni import / Transakcje / Format pliku / Cofnij import |
| Reverse confirm title + body | Cofnąć ten import…? / Rozliczenia… Historia audytu… |
| Avail %@ | Dostępne %@ |
| Due within %lld days | Do zapłaty w ciągu %lld dni |
| Unmatched bank value / Open review / View invoices | Niedopasowane transakcje / Otwórz weryfikację / Pokaż faktury |
| Sync freshness / Bank import / Pending suggestions | Świeżość synchronizacji / Import bankowy / Oczekujące propozycje |
| Confirm / Reject / Refresh / Synchronize | Potwierdź / Odrzuć / Odśwież / Synchronizuj |
| Unpaid / Partially paid / Paid / Overpaid | Nieopłacona / Częściowo opłacona / Opłacona / Nadpłacona |
| Settlement confirmed / rejected | Potwierdzono rozliczenie / Odrzucono rozliczenie |
| Dead-letter jobs / Requeue | Zadania błędne / Ponów |
| Degraded (polling) / Live events unavailable… | Obniżona (odpytywanie) / Brak zdarzeń na żywo… |
| No sync runs yet. / No audit events yet. | Brak przebiegów synchronizacji. / Brak zdarzeń audytu. |
| quarantine %lld / attempts %lld | kwarantanna %lld / próby %lld |
| Split allocation / Record allocation | Podział alokacji / Zarejestruj alokację |
| Combine payments / Allocate selected | Połącz płatności / Alokuj wybrane |
| Confirm overpayment? / Confirm overpayment | Potwierdzić nadpłatę? / Potwierdź nadpłatę |
| Overpayment consent banners (split / combine) | Linia… / Suma wybranych… — potwierdź nadpłatę… |
| FX mismatch banners (static + `Bank %@ ≠ invoice %@ …`) | …potwierdzenie zablokowane (brak przeliczenia FX) |
| Partial confirm amount validation errors | Podaj kwotę / Kwota musi… / min(dostępne, otwarte)… |
| No suggestions / Import a bank statement… | Brak propozycji / Zaimportuj wyciąg… |
| Suggestion unavailable / It may have been reviewed… | Propozycja niedostępna / Mogła zostać zweryfikowana… |
| Reject suggestion / Reason (optional) / Rejection… | Odrzuć propozycję / Powód (opcjonalnie) / Odrzucenie… |
| Confirm allocation / Amount / Allocate up to %@… / Confirm this match?… | Potwierdź alokację / Kwota / Alokuj do %@… / Potwierdzić to dopasowanie?… |
| %lld queued action(s)… / %lld conflict(s)… | %lld akcja/akcje w kolejce… / %lld konflikt(y)… |
| Invoice %@ / Bank tx %@ / Confidence %lld / Proposed %@ | Faktura %@ / Tx bank. %@ / Pewność %lld / Proponowane %@ |
| Reconciliation / Bank transaction / Invoice / Cached miss | Rozliczenie / Transakcja bankowa / Faktura / Brak w cache |
| No invoices yet / No matching invoices | Brak faktur / Brak pasujących faktur |
| Filter chips (`Direction: %@` / `Payment: %@` / `Due: %@` / `Gross: %@ %@ %@` / …) | Kierunek… / Płatność… / Termin… / Brutto… |
| Unsupported clauses caption / Linked documents / Clear %@ | Nieobsługiwane klauzule… / Powiązane dokumenty / Wyczyść %@ |
| Invoice detail empty/offline banners | Faktura niedostępna / cache… / rozliczenia offline… |
| Invoice detail section titles (Summary / Payment and due / …) | Podsumowanie / Płatność i termin / … |
| Receivable / Payable (singular direction) | Należność / Zobowiązanie |
| Reports aging / cash-flow chrome | Podsumowanie wiekowania / przepływów; Na dzień / Waluta / Suma; Nadchodzące należności·zobowiązania; empty/refresh; bucket labels; footers |
| Mac menu / CommandMenu / keyboard-shortcut titles + help footer | Szukaj faktur… / Odśwież organizację / Skrzynka weryfikacji / Skróty klawiszowe…; Otwórz wybraną fakturę·propozycję w nowym oknie; Settings shortcut list titles; shortcut help footer |
| Settings / More independent-project disclaimer | KSeFolio to niezależny projekt open source… Ministerstwem Finansów… Krajową Administracją Skarbową… |
| Widget / App Intent chrome | Przegląd środków / Kolejka weryfikacji / Stan synchronizacji; Otwórz fakturę / Znajdź faktury / Podsumowanie przeterminowanych; overdue dialog format keys; App Shortcut spoken phrases (Znajdź/Szukaj faktur…, Otwórz weryfikację…, Pokaż przeterminowane…, Odśwież/Synchronizuj…, Otwórz fakturę…) |
| Support-bundle UI chrome | Pakiet wsparcia; disclosure; Wygeneruj… / Przejrzyj… / Udostępnij… / Kopiuj…; Pakiet zablokowany: %@ |
| Client policy / Spotlight privacy chrome | Polityka klienta / organizacji; Indeksowanie Spotlight; Polityka AI; retencja / podgląd powiadomień; Zapisz politykę; footer off-by-default + minimal index fields |
| Organization Members UI chrome | Członkowie; Nie załadowano członków.; audyt ról / co najmniej jeden właściciel; Tylko do odczytu — organization.manage; Brak adresu e-mail; Rola |
| Members role display + a11y combine | Właściciel / Administrator organizacji / Księgowy / Recenzent / Przeglądający; Rola dla %@; %@, %@, rola %@; brak e-maila |
| KSeF connections Settings chrome | Połączenia KSeF; Brak połączeń KSeF; Połączenia; status · do %@; empty enroll copy; capability unavailable; footer podmiot/status/ważność |
| LocalAuth prompts / biometric gate | Potwierdź/Odrzuć propozycję rozliczenia; ręczne rozliczenie; alokacje; klasyfikacja; cofnij rozliczenie/import; eksport/usunięcie; XML; polityka klienta; rola członka; Symulator: Face ID / Touch ID pominięte… |
| LocalAuthError closed cancel/failure copy | Anulowano uwierzytelnianie lokalne.; Uwierzytelnianie lokalne nie powiodło się.; …niedostępne na tym urządzeniu/tej platformie (**not** system-LA free-form) |
| Split / combine / classify closed validation banners | Dodaj co najmniej dwie linie faktur.; Wybierz fakturę…; Sumy linii…; Wybierz co najmniej dwie niedopasowane…; Waluta bankowa…; Dodaj notatkę, gdy powód to Inne.; Duplikat / Nieistotne / Inne |
| AppEnvironment closed mutation capability / conflict / offline banners | Brak uprawnienia settlement.create/reverse.; Ta faktura/transakcja… Odśwież…; W kolejce offline…; Weryfikacja nie powiodła się.; Niezgodność walut…; Brak importu do cofnięcia.; Brak członkostwa… (**not** problem.detail / String(describing:)) |
| AppEnvironment closed load-path session / capability banners | Niezarejestrowany; Sesja unieważniona; Nie wybrano organizacji; Brak uprawnienia organization.manage. (**not** String(describing:)) |
| Main-screen A11y foundation hints / FX / ellipsis-free labels | Settings privacy/export/deletion hints; Overview refresh/switch-org; Banking classify/import; Review confirm/reject/FX; Operations refresh/trigger/requeue/degraded; Invoice detail advisory/reverse/note/download; Reports aging/cash-flow/refresh; Members refresh/role-picker (**not** VoiceOver Done) |
| macOS sidebar: All Invoices, Reconciliation Inbox, Sync Health, Audit Log, Imports, Reports | Wszystkie faktury, Skrzynka weryfikacji, Stan synchronizacji, Dziennik audytu, Importy, Raporty |
| Enrollment / OIDC sign-in chrome | Serwer / Adres serwera; Zaloguj przez IdP organizacji; Dostawca tożsamości; Logowanie organizacji; Token rejestracji; Zarejestruj to urządzenie; Enrolling/Signing in busy labels; pełna ścieżka błędów `OIDCUserMessage` (cancel·network·invalid state·token exchange·not configured·invalid URL·incomplete auth·unknown) |
| Organization picker chrome | Organizacje; Brak organizacji; Zsynchronizuj… członkostwa; NIP %@; footer przełączania organizacji / kursora change-feed |
| Manual settlement editor chrome | Rozliczenie ręczne; Saldo otwarte; Rozliczenie; Metoda; Gotówka (`Cash payment`) / Karta / Kompensata / Inne; walidacja kwoty/notatki; Oczekiwanie…; Zarejestruj…; confirm dialog; footer 409 / settlement.create |
| Invoice detail actions / provenance + corrections / pair-exposure | Pobierz źródło / Pobieranie…; Cofnij / Cofnięcie w toku… / Cofnąć to rozliczenie?; `%@ · %@. Wymaga potwierdzenia online.`; Zarejestruj ręczne rozliczenie / Alokuj płatności bankowe…; Potwierdzone rozliczenie; Alokacja / Ręczne / Cofnięcie; Numer KSeF / Wersja zasobu; Ekspozycja pary / Otwarte (grupa) / Ta faktura / Korekty i powiązane; role `displayLabel` (Korekta do / Korygowana przez / …) |
| Invoice detail field labels / advisory / local-note / pending-review | Numer / Kierunek / Płatność / Brutto / Otwarte / Nadpłacone o; Stan / Termin płatności / Saldo otwarte / Rachunek bankowy; Nazwa / Numer NIP; Data wystawienia / Data sprzedaży / VAT (PTU); Wygeneruj·Pokaż podsumowanie; Notatka (w kolejce offline) / Zapisz notatkę lokalną / W kolejce — nie potwierdzone…; `Oczekujące · pewność %lld` / `Tx bank. %@` |
| Invoice detail download status + template/FM summary body | `Zapisano %@`; template `Faktura %@` / `brutto %@ %@` / `otwarte %@ %@` / `płatność %@` / `wystawiono %@` / `termin %@` / `NIP: %@` + Należność/Zobowiązanie/Nieopłacona…; FM `fm.summary.v2` best-effort PL |
| Split / combine secondary chrome | Dostępne / Linie alokacji / Wybierz… / Dodaj linię / Opcjonalna notatka; Niedopasowane transakcje bankowe; Suma wybranych; conservation footers; format `Dostępne %@ w %lld liniach.` / `%@ · otwarte %@` / `Dostępne %@ · %@` / `%lld transakcji · wybrane %@ %@` / nadpłata excess |
| Review comparison field / evidence chip chrome | Identyfikator / Data księgowania / Tytuł przelewu / Niedopasowana reszta / Wersja / Termin / Stan; Brak w lokalnej pamięci podręcznej; Uznanie/Obciążenie; chip labels (Zgodność numeru KSeF/faktury, Dokładna·Częściowa kwota otwarta, Zgodność NIP, Niezgodność waluty); Brak deterministycznych cech… / Dowody deterministyczne; Otwórz okno faktury; format `%@ · +%lld pkt` / `%@, %lld pkt` |
| Review anomaly advisory + engine/version footer | `Waluta %@ różni się od domyślnej organizacji %@ — tylko informacyjnie`; kwota nietypowa / tytuł podobny messages; `Informacja: %@`; `silnik %@ · v%@` |
| Mac window scene titles | Faktura / Rozliczenie (`WindowGroup` detail scenes); main brand KSeFolio unchanged |

Full set: see `Localizable.xcstrings` (~565 keys) + `AppShortcuts.xcstrings` (9 spoken phrases). Critical-key subset is asserted by `LocalizationCatalogTests`.

## Remaining English-only / incomplete screens

Do **not** claim these are localized:

- Invoice detail **download failure** closed (LocalAuth/session/capability + generic fallback; system-LA free-form on `LocalAuthError.failed` open). **Guaranteed** FM free-form summary prose still open (success `Saved %@` + template body format keys catalogued; FM `fm.summary.v2` is best-effort PL only)
- **System-LA free-form** failure strings on `LocalAuthError.failed` when LocalAuthentication supplies `localizedDescription` (closed cancel / unavailable / generic-fail fallbacks are catalogued)
- AppEnvironment **server/problem free-form** (`problem.detail`, `String(describing: error)`, non-OIDC enroll failures) — closed capability/conflict/offline mutation banners and closed load-path session/capability banners are catalogued
- Secondary Mac chrome beyond catalogued window scene titles + CommandMenu + shortcut list titles + shortcut help footer
- Main-screen A11y foundation **hints** / ellipsis-free export·deletion labels / FX mismatch a11y labels / Reports + Members refresh hints catalogued EN/PL (this wave); remaining Dynamic Type / secondary-surface a11y copy and VoiceOver walks still open
- Dynamic / interpolated strings beyond catalogued format keys (server-supplied `legalHoldNote` on deletion; Overview due-soon, Review queued/conflict/confidence/proposed, invoice filter chips, Reports bucket/a11y format keys, App Intent overdue-summary dialogs, Support-bundle blocked format, Client policy cache-retention `%lld days`, KSeF connections `%@ · until %@`, Members role-display / a11y combine format keys, reverse-settlement confirm `%@ · %@. Requires online confirmation.`, invoice-detail pending-review `Pending · confidence %lld` / `Bank %@` (`Tx bank. %@`), and Review anomaly/engine format keys are catalogued; App Shortcut spoken phrases are in `AppShortcuts.xcstrings`; API role / settlement-kind wire enums stay English)

## Coverage matrix

| Area | Status |
|---|---|
| String Catalog `en` + `pl` for primary chrome | **Partial** |
| Overview / Invoices / Review / Banking / Operations / Settings primary chrome | **Partial** |
| Operations sync-health / dead-letters chrome | **Partial** |
| Settings privacy export / deletion chrome | **Partial** |
| Banking list / import chrome | **Partial** |
| Overview amount / freshness / due-soon rows | **Partial** |
| Settlement/recon primary chrome (split / combine / partial errors / overpayment consent / classify / FX banners) | **Partial** |
| Review suggestion-list / confirm-reject / empty-state chrome | **Partial** |
| Invoices list/detail filters / empty states / section titles | **Partial** |
| Reports aging / cash-flow chrome | **Partial** |
| Mac menu / CommandMenu / keyboard-shortcut titles + help footer | **Partial** |
| Settings disclaimer / secondary chrome paragraph | **Partial** |
| Widget / App Intent chrome | **Partial** |
| App Intent spoken phrases / synonyms (`AppShortcuts.xcstrings`) | **Partial** |
| Support-bundle UI chrome | **Partial** |
| Client policy / Spotlight privacy chrome | **Partial** |
| Organization Members UI chrome | **Partial** |
| Members role display + a11y combine | **Partial** |
| KSeF connections Settings chrome | **Partial** |
| LocalAuth prompts / biometric gate chrome | **Partial** |
| LocalAuthError closed cancel/failure copy | **Partial** |
| Split / combine / classify closed validation banners | **Partial** |
| AppEnvironment closed mutation capability / conflict / offline banners | **Partial** |
| AppEnvironment closed load-path session / capability banners | **Partial** |
| Enrollment / OIDC sign-in chrome | **Partial** |
| Organization picker chrome | **Partial** |
| Manual settlement editor chrome | **Partial** |
| Invoice detail actions / provenance + corrections / pair-exposure | **Partial** |
| Invoice detail field labels / advisory / local-note / pending-review | **Partial** |
| Invoice detail download status + template/FM summary body | **Partial** |
| Invoice detail download failure | **Partial** — catalog only (content `1819056`); system-LA free-form open |
| Split / combine secondary chrome | **Partial** |
| Review comparison field / evidence chip chrome | **Partial** |
| Review anomaly advisory + engine/version footer | **Partial** |
| Mac window scene titles (Invoice / Reconciliation detail; brand main unchanged) | **Partial** |
| LocalAuthError closed cancel/failure copy | **Partial** — catalog only; system-LA free-form **open** |
| Split / combine / classify closed validation banners | **Partial** — catalog only (content `f4556ed`) |
| AppEnvironment closed mutation capability / conflict / offline banners | **Partial** — catalog only (content `8d1eff6`); server/problem free-form open |
| AppEnvironment closed load-path session / capability banners | **Partial** — catalog only (content `a0a2a0e`); `String(describing:)` open |
| **Main-screen A11y hints EN/PL l10n wave** (Overview / Invoice detail / Review / Banking / Operations / Settings + Reports / Members hints + FX / ellipsis-free / refresh labels) | **Partial** — catalog only; walks empty — **not** VoiceOver Done / full l10n |
| **Shell deep-link unavailable EN/PL l10n wave** (bank-tx unavailable + synchronize-and-retry + Open Linked Invoice window) | **Partial** — catalog only (content `290313f`) — **not** full l10n Done |
| **Secondary-chrome EN/PL l10n wave** (invoice detail → Split/Combine → Review comparison/advisory → Mac titles → download failure) | **Partial** — catalog only (content `1819056`); guaranteed FM free-form **open** — **not** full l10n Done |
| **Closed-banner EN/PL l10n wave** (LocalAuthError → validation → mutation → load-path) | **Partial** — catalog only (content `a0a2a0e`); system-LA / problem.detail / `String(describing:)` free-form **open** — **not** full l10n Done |
| Secondary editors / Mac chrome beyond menus+window titles / guaranteed FM free-form / system-LA free-form | **Open** (English-first / best-effort) |
| Runtime locale UI test (device language PL) | **Open** |
| Spec matrix row (design system / a11y / l10n) | **Partial** |

Honest ceiling: enough for a Polish system language to show translated **tabs, sidebar, screen titles, primary actions**, **Operations sync-health / dead-letter chrome**, **Settings privacy export/deletion dialogs + footer**, **Settings / More independent-project disclaimer**, **Banking list / import chrome** (empty state, format help, import/reverse dialogs, available amount), **Overview amount / freshness / due-soon rows**, **settlement/recon primary banners + button titles**, **Review suggestion-list / confirm-reject / empty-state chrome**, **Review comparison field / evidence chip chrome** (panel field labels + closed chip labels + evidence empty/a11y + Mac Open invoice window), **Review anomaly advisory + engine/version footer** (closed scorer messages + `Advisory: %@` + `engine %@ · v%@`), **Invoices list/detail filters / empty states / section titles**, **invoice detail actions / provenance + corrections / pair-exposure** (download source, reverse settlement, record/allocate links, settlement kind labels, pair-exposure section, relation role labels), **invoice detail field labels / advisory / local-note / pending-review** (Number/Gross/Open/…, Generate/Show template summary, local-note draft/save/queued, pending confidence/bank), **invoice detail download success + template summary body** (`Saved %@` / format keys; FM body best-effort PL only), **invoice detail download failure** (closed LocalAuth/session/capability + generic fallback), and **Reports aging / cash-flow chrome** (headers, metadata, buckets, empty/refresh, footers), **Mac menu / CommandMenu / keyboard-shortcut titles + Settings shortcut help footer**, **Mac window scene titles** (Invoice / Reconciliation detail `WindowGroup` → Faktura / Rozliczenie; main brand KSeFolio unchanged), **Widget / App Intent chrome** (configuration titles/descriptions/body labels, intent titles/descriptions/shortcut short titles, overdue-summary dialogs, App Shortcut spoken phrases/synonyms), **Support-bundle UI chrome** (Settings link + nav title, disclosure, generate/review/share/copy, blocked format), **Client policy / Spotlight privacy chrome** (Spotlight off-by-default indexing note + policy labels/save), **Organization Members UI chrome** (list/empty/role footers + Role/No-email + role display labels + a11y combine/picker), **KSeF connections Settings chrome** (nav/empty/capability/section/footer + status-until), **LocalAuth prompts / biometric gate chrome** (Face ID / Touch ID `localizedReason` per sensitive action + Simulator skip notice), **LocalAuthError closed cancel/failure copy** (`cancelled` + unavailable-device/platform + generic-fail fallbacks; system-LA free-form still open), **Split / combine / classify closed validation banners** (draft `ValidationError.description` + classify reason labels), **AppEnvironment closed mutation capability / conflict / offline banners** (capability / conflict / queued-offline / review-failed closed; not problem.detail free-form), **AppEnvironment closed load-path session / capability banners** (not-enrolled / session-revoked / no-org-selected / organization.manage closed; not String(describing:) free-form), **Enrollment / OIDC sign-in chrome** (server/IdP/token path + full `OIDCUserMessage` error path), **Organization picker chrome** (nav/empty/NIP/footer), **Manual settlement editor chrome** (nav/sections/methods/validation/confirm/footers; `Cash payment` distinct from widget `Cash`), and **Split / combine secondary chrome** (section/field/footer labels + confirm/picker/avail format keys). Not a complete product localization — invoice detail download failure is catalog-closed (LocalAuth/session/capability + generic fallback; system-LA free-form on `LocalAuthError.failed` open); guaranteed FM free-form prose, LocalAuth system-LA free-form failure strings, non-OIDC enroll `error.localizedDescription`, and Mac chrome beyond menus/shortcuts/window scene titles remain English-first.
