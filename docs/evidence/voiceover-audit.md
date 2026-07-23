# VoiceOver audit checklist (Apple UI)

**Status:** checklist pack ready for manual runs — **not** a completed audit and **not** a Gate §40.4 pass.

| Field | Value |
|---|---|
| Branch | `feat/andrzej_apple-clients-phase0` |
| Checklist pack | Ready (empty Pass / Fail / Notes — fill during device runs) |
| Invoice detail rows | **Partial** — checklist + A11yID foundation; walks **not** recorded |
| Banking rows | **Partial** — checklist + list/import A11yID foundation; walks **not** recorded |
| Review rows | **Partial** — checklist + inbox/detail A11yID foundation; walks **not** recorded |
| Overview rows | **Partial** — checklist + refresh/switch-org A11yID foundation; walks **not** recorded |
| Operations rows | **Partial** — checklist + refresh/trigger/requeue/degraded A11yID foundation; walks **not** recorded |
| Reports rows | **Partial** — checklist + refresh/summary A11yID foundation; walks **not** recorded |
| Settings rows | **Partial** — checklist + privacy toggles/export/deletion A11yID foundation; walks **not** recorded |
| Members rows | **Partial** — checklist + refresh/row/role-picker A11yID foundation; walks **not** recorded |
| Full VoiceOver audit | **Open** — no iPhone or Mac walk recorded yet |
| Platforms | iPhone (VoiceOver) + Mac (VoiceOver; keyboard order optional notes) |
| Related baseline | [accessibility-baseline.md](accessibility-baseline.md) |
| Verification map | [accessibility checklist](../apple/accessibility-checklist.md) |

Do **not** mark this file (or §40.4) complete until every primary-screen row has a dated result and build SHA. Empty cells mean **not run**.

**Main-screen A11y foundation wave** (Invoice detail / Banking / Review / Overview / Operations / Settings / Reports / Members) is **Partial** for code + checklist rows only (Members content `01df890`; Reports content `a39bd18`; prior Settings `4e335f3`). Pass/Fail cells below remain empty — **not** VoiceOver Done. Scannable honesty: [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md#main-screen-a11y-foundation-wave-2026-07-22), [accessibility-baseline.md](accessibility-baseline.md).

## How to run

1. Build/install the app from the commit under test; record **Build SHA** and **UTC date** in the run header below.
2. Enable VoiceOver (iPhone Settings → Accessibility → VoiceOver; Mac System Settings → Accessibility → VoiceOver).
3. For each screen, walk focus order (swipe / VO+arrows), exercise primary actions, and fill **Pass** / **Fail** / **Notes**.
4. Prefer English first; optional second pass with Polish system language (l10n of spoken labels is separate — see [localization-baseline.md](localization-baseline.md)).
5. Secondary surfaces (split/combine/manual settlement **editor bodies**, support bundle) are **out of scope** for this checklist unless you add rows. **Invoice detail**, **Banking** (list + import), **Review** (inbox + detail), **Overview** (refresh / switch-org / freshness), **Operations** (refresh / trigger / requeue / degraded / freshness), **Reports** (refresh / aging + cash-flow summaries), **Settings** (privacy toggles / export / deletion), and **Members** (refresh / row / role picker) have their own sections below (A11yID foundation Partial — walks still empty).

## Run header (fill once per audit session)

| Field | iPhone | Mac |
|---|---|---|
| Build SHA | | |
| UTC date | | |
| App / scheme | | |
| Device / OS | | |
| Language | | |
| Auditor | | |

## Per-screen checklist

Mark **Pass** only when labels, values, and primary actions announce correctly and reading order is usable. Leave blank until exercised.

### Overview

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on refresh/switch-org (`overview.refresh` / `overview.switchOrganization`) + amount rows combine title + money + sync freshness rows combine title + value — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / tab or sidebar entry announced | | | | | | |
| Money / summary rows: title + amount spoken together | | | | | | |
| Sync freshness rows: title + value spoken together | | | | | | |
| Refresh overview: label + hint; activates | | | | | | |
| Switch organization (if shown): label + hint; activates | | | | | | |
| Focus order logical top → content → toolbar | | | | | | |

### Invoices

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / tab or sidebar entry announced | | | | | | |
| Search field reachable and labeled | | | | | | |
| Synchronize action labeled and activates | | | | | | |
| Filter chips / Linked / clear filters announce and activate | | | | | | |
| Row: counterparty, number, amount, payment state spoken | | | | | | |
| Focus order list → filters → toolbar | | | | | | |

### Invoice detail

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on primary actions (`invoiceDetail.downloadSource` / `reverseSettlement` / `generateSummary` / `saveLocalNote` / `recordManualSettlement`) + Dynamic Type money cap on summary Gross/Open — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Navigation title (invoice number) announced | | | | | | |
| Summary Gross / Open amounts readable (not clipped at large Dynamic Type) | | | | | | |
| Generate / Show template summary: label + advisory hint; activates | | | | | | |
| Record manual settlement link labeled and activates | | | | | | |
| Reverse settlement (when shown): label + hint; confirm dialog usable | | | | | | |
| Save local note: label + queued-draft hint; activates when non-empty | | | | | | |
| Download source (when permitted): label + encrypted-save hint; activates | | | | | | |
| Focus order sections → primary actions → source/audit | | | | | | |

### Review (reconciliation inbox + detail)

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on refresh/confirm/reject (`review.refresh` / `review.confirm` / `review.reject`) + FX mismatch / anomaly badges (`review.fxMismatch` / `review.anomalyBadge`) + detail classify (`bank.classify`) — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / tab or sidebar entry announced | | | | | | |
| Refresh review inbox: label + hint; activates | | | | | | |
| Suggestion confidence / proposed amount / advisories spoken | | | | | | |
| Confirm suggestion: label + hint; action posts / queues correctly | | | | | | |
| Reject suggestion: label + hint; reason path usable | | | | | | |
| FX-mismatch / anomaly badges announced (not color-only) | | | | | | |
| Detail: evidence chips / comparison readable | | | | | | |
| Detail classify (when shown): label + hint; opens sheet | | | | | | |
| Focus order list → actions → detail | | | | | | |

### Banking

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on list refresh/classify/submit (`bank.refresh` / `bank.classify` / `bank.classify.submit`) + import choose/reverse (`bank.import.chooseFile` / `bank.import.reverse`) — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / navigation entry announced | | | | | | |
| Refresh bank transactions: label + hint; activates | | | | | | |
| Row: counterparty + amount spoken | | | | | | |
| Classify swipe/entry: label + hint; opens sheet | | | | | | |
| Classify submit: label + unmatched-pool hint; activates | | | | | | |
| Bank import Choose file: label + format hint; activates | | | | | | |
| Reverse import (when shown): label + confirm hint; dialog usable | | | | | | |
| Focus order list → classify → toolbar / import | | | | | | |

### Operations

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on refresh/trigger/requeue/degraded (`operations.refresh` / `operations.triggerSync` / `operations.requeue` / `operations.degradedSync`) + dashboard freshness rows combine title + value — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / navigation entry announced | | | | | | |
| Refresh operations: label + hint; activates | | | | | | |
| Trigger KSeF sync: label + hint; activates | | | | | | |
| Dashboard freshness rows: title + value spoken together | | | | | | |
| Degraded-sync affordance: label + hint when present | | | | | | |
| Requeue dead-letter job: label + hint; activates | | | | | | |
| Focus order status → actions → job list | | | | | | |

### Reports

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on refresh + aging/cash-flow summaries (`reports.refresh` / `reports.summary` / `reports.cashFlowSummary`) — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / navigation entry announced | | | | | | |
| Refresh reports: label + hint; activates | | | | | | |
| Aging summary: label + hint; privacy-masked copy when enabled | | | | | | |
| Cash-flow summary: label + hint; privacy-masked copy when enabled | | | | | | |
| Bucket / side sections: totals spoken with amounts (or masked) | | | | | | |
| Focus order summaries → sides → toolbar refresh | | | | | | |

### Settings

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on privacy mode / require local auth / anomaly indicators / export / deletion (`settings.privacyMode` / `settings.requireLocalAuth` / `settings.anomalyIndicators` / `settings.export` / `settings.deletion`) — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / navigation entry announced | | | | | | |
| Privacy mode toggle: label + hint; state spoken | | | | | | |
| Require local auth toggle: label + hint; state spoken | | | | | | |
| Anomaly indicators toggle: label + hint; state spoken | | | | | | |
| Export organization data: label + hint; activates | | | | | | |
| Request account deletion: label + hint; activates | | | | | | |
| Focus order sections → toggles → actions | | | | | | |

### Members

Checklist rows ready; **Pass cells empty** until a device walk. Code foundation: A11yIDs + labels/hints on refresh / row / role picker (`members.refresh` / `members.row` / `members.rolePicker`) — **Partial**, **not** a VoiceOver Done claim.

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Screen title / navigation entry announced | | | | | | |
| Refresh members: label + hint; activates | | | | | | |
| Member row: name + email + role spoken together | | | | | | |
| Role picker (when organization.manage): label + hint; changes role | | | | | | |
| Read-only role text when manage capability absent | | | | | | |
| Focus order list → role controls → toolbar refresh | | | | | | |

### Enrollment

| Check | iPhone Pass | iPhone Fail | iPhone Notes | Mac Pass | Mac Fail | Mac Notes |
|---|---|---|---|---|---|---|
| Server URL field labeled | | | | | | |
| Token field labeled | | | | | | |
| Enroll this device: idle label; busy “Enrolling” announced | | | | | | |
| Org IdP sign-in: idle label; busy “Signing in” announced | | | | | | |
| OIDC issuer / error / retry announced when present | | | | | | |
| Focus order fields → primary enroll / IdP actions | | | | | | |

## Coverage matrix (honest)

| Item | Status |
|---|---|
| VoiceOver audit checklist (this file) | **Ready** |
| Invoice detail checklist rows + A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels wired — **not** audited) |
| Banking checklist rows + list/import A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Review checklist rows + inbox/detail A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Overview checklist rows + refresh/switch-org A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Operations checklist rows + refresh/trigger/requeue/degraded A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Reports checklist rows + refresh/summary A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Settings checklist rows + privacy toggles/export/deletion A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| Members checklist rows + refresh/row/role-picker A11yID foundation | **Partial** (rows ready; Pass/Fail empty; IDs/labels/hints wired — **not** audited) |
| iPhone VoiceOver full walk recorded | **Open** |
| Mac VoiceOver full walk recorded | **Open** |
| Gate §40.4 critical flows with VoiceOver | **Open** |
| XCUITest / VoiceOver UI harness in CI | **Not in tree** |

## After a real run

1. Fill Pass / Fail / Notes (and run header SHA + date).
2. Link any screenshots or screen recordings from an archived `release-evidence/` bundle (redact tokens / org data).
3. Update [accessibility-baseline.md](accessibility-baseline.md) matrix only when the walk is complete; keep Fail rows visible — do not collapse to a pass claim.
4. Independent M4 accessibility review remains a separate artifact.
