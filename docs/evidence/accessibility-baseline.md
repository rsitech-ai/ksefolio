# Accessibility baseline (Apple UI)

**Status:** production-hardening baseline only — **not** a Gate §40.4 pass and **not** a completed VoiceOver / l10n audit.

| Field | Value |
|---|---|
| Branch | `feat/andrzej_apple-clients-phase0` |
| Implementation SHA | `01df890` (Members A11y foundation; prior Reports `a39bd18`) |
| Built atop | Reports A11y foundation `a39bd18`; Settings A11y foundation `4e335f3`; Operations A11y foundation `25619d9`; Deep-link polish tip `ed0aff4a95705ae791503009c52954021f3b938e` (feature `2d023be`); Gate C evidence pack `63c94c8` |
| Scope | Key screens: Overview, Invoices (+ invoice detail primary actions), Review/recon, Banking, Operations, Reports, Settings, Members (+ enrollment entry) |
| Automated checks | Package-level `A11yID` contract tests (`A11yIDTests`) — **not** XCUITest / VoiceOver UI harness |
| VoiceOver audit checklist | **Ready** — [voiceover-audit.md](voiceover-audit.md) (primary + invoice detail + Banking + Review + Overview + Operations + Reports + Settings + Members rows; empty Pass/Fail/Notes) |
| Invoice detail VoiceOver | **Partial** — A11yID/labels/hints + checklist rows; walks **open** |
| Banking VoiceOver | **Partial** — list/import A11yID/labels/hints + checklist rows; walks **open** |
| Review VoiceOver | **Partial** — inbox/detail A11yID/labels/hints + checklist rows; walks **open** |
| Overview VoiceOver | **Partial** — refresh/switch-org A11yID/labels/hints + freshness combine + checklist rows; walks **open** |
| Operations VoiceOver | **Partial** — refresh/trigger/requeue/degraded A11yID/labels/hints + freshness combine + checklist rows; walks **open** |
| Reports VoiceOver | **Partial** — refresh/summary A11yID/labels/hints + checklist rows; walks **open** |
| Settings VoiceOver | **Partial** — privacy toggles/export/deletion A11yID/labels/hints + checklist rows; walks **open** |
| Members VoiceOver | **Partial** — refresh/row/role-picker A11yID/labels/hints + checklist rows; walks **open** |
| Full VoiceOver walk | **Open** (no iPhone / Mac run recorded) |
| Full Dynamic Type audit | **Open** (cheap money / primary-label scaling applied on listed surfaces) |
| Full Polish / English l10n | **Not done** (see below) |

Related: [VoiceOver audit checklist](voiceover-audit.md), [accessibility checklist](../apple/accessibility-checklist.md), [spec coverage matrix](../architecture/spec-coverage-matrix.md).

## Main-screen A11y foundation wave (honest)

Wave closed for **code foundation only** through Members (content `01df890`; prior Reports `a39bd18`; prior Settings `4e335f3`). Checklist Pass/Fail cells remain empty — **not** VoiceOver Done / §40.4. Scannable matrix: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#main-screen-a11y-foundation-wave-2026-07-22).

| Surface | Content SHA | Foundation | Walks |
|---|---|---|---|
| Invoice detail primary actions | `b17f176` | **Partial** | **Open** |
| Banking list/import | `e3763b4` | **Partial** | **Open** |
| Review inbox/detail | `3b65013` | **Partial** | **Open** |
| Overview refresh/switch-org + freshness | `c553efe` | **Partial** | **Open** |
| Operations refresh/trigger/requeue/degraded + freshness | `25619d9` | **Partial** | **Open** |
| Settings privacy toggles / export / deletion | `4e335f3` | **Partial** | **Open** |
| Reports refresh / aging + cash-flow summaries | `a39bd18` | **Partial** | **Open** |
| Members refresh / row / role picker | `01df890` | **Partial** | **Open** |

Automated: `A11yIDTests` only (stable ID constants; no XCUITest attach proof).

## Covered screens (A11yID + labels)

| Screen | Critical `A11yID` present | Labels / notes |
|---|---|---|
| **Enrollment** | `enrollment.serverURL`, `enrollment.token`, `enrollment.submit`, `enrollment.oidc`, `enrollment.oidc.issuer`, `enrollment.oidc.error`, `enrollment.oidc.retry` | Busy `ProgressView` paths labeled; org IdP button + issuer/error/retry labeled |
| **Overview** | `overview.refresh`, `overview.switchOrganization` | Refresh + switch-org labeled + cheap hints; amount rows combine title + money; sync freshness rows combine title + value; money uses `ksefMoneyLabel()` — **Partial** foundation, **not** VoiceOver audited |
| **Invoices** | `invoices.search`, `invoices.synchronize`, `invoices.clearFilters` | Filter chips / “Linked” / clear filters labeled; row combines counterparty, number, amount, payment state |
| **Invoice detail** | `invoiceDetail.downloadSource`, `invoiceDetail.reverseSettlement`, `invoiceDetail.generateSummary`, `invoiceDetail.saveLocalNote`, `invoiceDetail.recordManualSettlement` | Primary actions labeled + cheap hints; summary Gross/Open use `ksefMoneyLabel()`; Dynamic Type cap on list — **Partial** foundation, **not** VoiceOver audited |
| **Review / recon** | `review.refresh`, `review.confirm`, `review.reject`, `review.fxMismatch`, `review.anomalyBadge` | Refresh/confirm/reject labeled + cheap hints on inbox **and** detail; FX mismatch + anomaly badges labeled (not color-only); proposed amount labeled; detail classify labeled + hint — **Partial** foundation, **not** VoiceOver audited |
| **Banking** | `bank.refresh`, `bank.classify`, `bank.classify.submit`, `bank.import.chooseFile`, `bank.import.reverse` | Row combines counterparty + amount; Dynamic Type cap on list; refresh/classify/import labeled + cheap hints — **Partial** foundation, **not** VoiceOver audited |
| **Operations** | `operations.refresh`, `operations.triggerSync`, `operations.degradedSync`, `operations.requeue` | Refresh/trigger/requeue/degraded labeled + cheap hints; dashboard freshness rows combine title + value — **Partial** foundation, **not** VoiceOver audited |
| **Reports** | `reports.refresh`, `reports.summary`, `reports.cashFlowSummary` | Refresh + aging/cash-flow summaries labeled + cheap hints; side sections combine totals — **Partial** foundation, **not** VoiceOver audited |
| **Settings** | `settings.privacyMode`, `settings.requireLocalAuth`, `settings.anomalyIndicators`, `settings.export`, `settings.deletion` | Privacy toggles + export/deletion labeled + cheap hints — **Partial** foundation, **not** VoiceOver audited |
| **Members** | `members.refresh`, `members.row`, `members.rolePicker` | Refresh + row combine + role-picker labeled + cheap hints — **Partial** foundation, **not** VoiceOver audited |
| **Tabs (iOS)** | `tab.overview`, `tab.invoices`, `tab.review`, `tab.more` | Pre-existing |

Org-scoped deep links (`ksef://…/reconciliation/{id}`, `…/banking/{id}`) land on the same Review / Banking surfaces above — no separate a11y contract.

Shared helpers:

- `A11yID` — `clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/A11yID.swift`
- `ksefDynamicTypeFriendly()` / `ksefMoneyLabel()` — `clients/apple/Apps/Shared/Sources/AccessibilitySupport.swift`

## Coverage matrix (honest)

| Item | Status |
|---|---|
| A11yID + labels on key screens (this baseline) | **Partial** (Done-baseline) |
| **Main-screen A11y foundation wave** (Invoice detail / Banking / Review / Overview / Operations / Settings / Reports / Members) | **Partial** — foundation only (Members `01df890`; Reports `a39bd18`; Settings `4e335f3`); walks **open** — **not** VoiceOver Done |
| Invoice detail A11yID + primary-action labels | **Partial** (foundation only) |
| Banking list/import A11yID + primary-action labels/hints | **Partial** (foundation only) |
| Review inbox/detail A11yID + primary-action labels/hints | **Partial** (foundation only) |
| Overview refresh/switch-org A11yID + labels/hints | **Partial** (foundation only) |
| Operations refresh/trigger/requeue/degraded A11yID + labels/hints | **Partial** (foundation only) |
| Settings privacy toggles/export/deletion A11yID + labels/hints | **Partial** (foundation only) |
| Reports refresh/summary A11yID + labels/hints | **Partial** (foundation only) |
| Members refresh/row/role-picker A11yID + labels/hints | **Partial** (foundation only) |
| VoiceOver audit checklist | **Ready** — [voiceover-audit.md](voiceover-audit.md) (incl. invoice detail + Banking + Review + Overview + Operations + Reports + Settings + Members rows) |
| Full VoiceOver audit (iPhone + Mac walks filled) | **Open** |
| Gate §40.4 accessibility | **Open** |

## Remaining gaps (honest)

- **Main-screen A11y foundation wave** — code foundation **Partial** through Members (content `01df890`; prior Reports `a39bd18`); **walks not started** (do not claim VoiceOver Done).
- **VoiceOver full audit** (reading order, custom actions, rotor, Mac keyboard + VoiceOver) — checklist ready (incl. invoice detail + Banking + Review + Overview + Operations + Reports + Settings + Members); **walks not started**.
- **Dynamic Type** beyond money/primary labels (badges, multi-line footers, detail forms, charts) — **not verified** on device.
- **Contrast / Reduce Motion / touch targets / focus rings** — unchanged; see checklist.
- **Secondary surfaces** (support bundle; invoice detail secondary chrome beyond primary actions) — partial or string IDs only. **Members** now has A11y foundation Partial (refresh/row/role-picker). Manual settlement + Split / combine secondary chrome + Review comparison field / evidence chip chrome + Review anomaly advisory + engine/version footer + Mac window scene titles catalogued EN/PL (**Partial**).
- **UI test harness** — no XCUITest target; presence of identifiers on live views is **not** asserted in CI.

## Automated checks

| Check | Where | What it proves |
|---|---|---|
| `A11yIDTests.criticalIDsAreNonEmptyAndUnique` | `KSeFAppSupportTests` | Critical ID strings non-empty, no spaces, unique |
| `A11yIDTests.criticalFlowIDsMatchStableContract` | `KSeFAppSupportTests` | Stable string contract for primary flows |

These guard **identifier constants**, not that every view attaches them (no app UI test harness in tree).

## Manual checklist (until VoiceOver audit)

Use the per-screen tables in **[voiceover-audit.md](voiceover-audit.md)** (Overview, Invoices, **Invoice detail**, Review, Banking, Operations, Reports, Settings, enrollment; iPhone + Mac Pass/Fail/Notes). Quick smoke:

1. Enable VoiceOver; walk Overview → Invoices → **invoice detail** (summary / download / reverse / note) → Review confirm/reject → Bank classify → Operations sync/requeue → Reports refresh/summaries → Settings privacy/export → Members refresh/role.
2. Largest practical Dynamic Type: confirm money on Overview / invoice list / **invoice detail Gross·Open** / bank rows / review proposed amount does not clip.
3. Enrollment: server URL, token, enroll, and OIDC button announce correctly while idle and busy.
4. Optional: open a reconciliation / bank deep link and confirm detail actions still announce.
5. Record findings with build SHA in `voiceover-audit.md`; do not mark §40.4 complete from this file alone.

## Localization (Polish / English) — Partial baseline

See **[localization-baseline.md](localization-baseline.md)** for covered keys, remaining English-only screens, and honest coverage ceiling.

| Area | Status |
|---|---|
| `Localizable.xcstrings` + `AppShortcuts.xcstrings` | **Partial** — primary chrome + primary actions + Operations sync-health/dead-letters + Settings privacy export/deletion + Settings disclaimer / secondary chrome paragraph + Banking list/import + Overview amount/freshness/due-soon + Review suggestion-list/confirm-reject/empty-state + Invoices list/detail filters/empty/section-titles + invoice detail actions/provenance + corrections/pair-exposure + invoice detail field labels/advisory/local-note/pending-review + invoice detail download status + template/FM summary body + Split / combine secondary chrome + Review comparison field / evidence chip chrome + Review anomaly advisory + engine/version footer + Mac window scene titles (Invoice / Reconciliation detail; brand main unchanged) + LocalAuthError closed cancel/failure copy (system-LA free-form open) + Split/combine/classify closed validation banners + AppEnvironment closed mutation capability/conflict/offline banners + Reports aging/cash-flow + Mac menu/shortcut titles + Settings shortcut help footer + Widget / App Intent chrome + App Shortcut spoken phrases/synonyms + Support-bundle UI chrome + Client policy / Spotlight privacy chrome + Organization Members / KSeF connections Settings chrome + Members role display / a11y combine + LocalAuth prompts / biometric gate + Enrollment / OIDC sign-in + Organization picker + Manual settlement editor (`en` / `pl`; still Partial — not full l10n Done) |
| Overview / Invoices / Review / Banking / Operations / Settings | Primary titles/actions catalogued; Review comparison field/chip + anomaly advisory/engine footer + Mac window scene titles + invoice detail download failure catalogued (secondary-chrome wave); LocalAuthError closed cancel/failure + Split/combine/classify closed validation + AppEnvironment mutation banners + load-path session/capability banners catalogued (closed-banner wave); guaranteed FM free-form / system-LA / problem.detail / `String(describing:)` free-form **open** |
| Accessibility labels | **Partial** — main-screen foundation hints/labels catalogued EN/PL (this wave); walks empty; secondary surfaces mixed |
| Full bilingual a11y audit | **Open** |

Honest summary: English source strings remain the catalog keys; Polish system language gets translated **tabs / sidebar / screen titles / primary actions** on the six key surfaces. Not a complete product localization.
