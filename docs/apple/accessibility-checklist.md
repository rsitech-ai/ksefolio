# Apple accessibility checklist (design §11)

Maps [design §11 Accessibility](../superpowers/specs/2026-07-21-ksef-apple-clients-design.md#11-accessibility) and the [§40.4 Accessibility gate](../superpowers/specs/2026-07-21-ksef-apple-clients-design.md#404-accessibility-gate) to verification methods.

**Status:** foundations only. This document is a **verification map**, not evidence that the gate passed. Do **not** treat any row as “pass” until the Evidence column has an archived result (or an explicit automated green check named here). M3 baseline audit and M4 independent accessibility review remain **open**.

Related: [ROADMAP M3/M4](../../ROADMAP.md), [spec coverage matrix](../architecture/spec-coverage-matrix.md) (design system / a11y row), and [current specification status](../specification/status.md).

## Legend

| Tag | Meaning |
|---|---|
| **Auto** | Covered (or partially covered) by an automated check that exists today |
| **Planned auto** | Specified in plans (e.g. Plan 03/04 AccessibilityTests) but **not implemented** |
| **Manual** | Requires human / device verification; not claimed by CI |

## §11 acceptance → verification

| §11 item | How we verify | Auto / Manual | Current evidence |
|---|---|---|---|
| VoiceOver labels, values, and action descriptions | Device/simulator: enable VoiceOver; walk Overview (refresh/switch-org) → Invoices → invoice detail → Review (inbox/detail) → Banking (list/import) → Operations (refresh/trigger/requeue/degraded) → Reports (refresh/summaries) → Settings (privacy toggles/export/deletion) → Members (refresh/row/role). Confirm labels, values, and custom actions (confirm/reject/FX/anomaly, sync, requeue, download/reverse/summary/note on detail; classify/import on Banking; Overview refresh/switch-org; Operations refresh/trigger/requeue/degraded; Reports refresh/summaries; Settings privacy/export; Members refresh/role). | **Manual**. **Planned auto:** UI VoiceOver smoke (§34.5) — not in tree. | Partial labels/IDs on critical controls (`A11yID`, some `.accessibilityLabel`). Checklist pack: [voiceover-audit.md](../evidence/voiceover-audit.md) (**ready**, incl. invoice detail + Banking + Review + Overview + Operations + Reports + Settings + Members rows; empty results). Invoice detail + Banking + Review + Overview + Operations + Reports + Settings + Members A11yID foundation **Partial**. **Not audited.** No VoiceOver UI tests in CI. |
| Dynamic Type on iPhone without clipped amounts or actions | iPhone Settings → Display & Text Size → larger accessibility sizes; exercise invoice amounts, badges, toolbar actions. Also Xcode Accessibility Inspector preview. | **Manual**. Cap helper `.ksefDynamicTypeFriendly()` (`.xSmall`…`.accessibility3`) on some lists — **not** a pass proof. **Planned auto:** `DynamicTypeTests` — not in tree. | Applied on Overview / Invoices / Review / Operations. **Clipping not verified.** No Dynamic Type snapshot/UI tests. |
| Full keyboard access on macOS | System Settings → Keyboard → Keyboard navigation / Full Keyboard Access; tab through split views, menus, confirm/reject, detail windows. Exercise menu shortcuts (⌘K, ⌘R, ⇧⌘R, ⌥⌘I where wired). | **Manual**. Menu shortcuts are code-present; that is **not** keyboard-access coverage. **Planned auto:** `KeyboardCoverageTests` — not in tree. | Shortcuts exist for a subset of §8.8. **Full keyboard path not verified.** |
| Visible focus indicators | Keyboard-only Mac + Full Keyboard Access; confirm focus ring / selection is visible in light and dark. | **Manual** | **Not verified.** Relies on system defaults; no custom focus audit. |
| Sufficient contrast (light, dark, increased contrast) | Exercise light/dark and Increase Contrast; spot-check status colors vs text. Prefer Accessibility Inspector contrast hints where available. | **Manual**. No contrast CI. | **Not verified.** Status badges use color + text label (see color-only row). |
| Reduced-motion behavior | Enable Reduce Motion; confirm no essential information is motion-only; decorative animation disabled or equivalent static state. | **Manual**. **Planned auto:** reduced-motion UI cases (§34.5) — not in tree. | **Not verified.** No `accessibilityReduceMotion` branches audited. |
| No reliance on red/green alone | Code review + VoiceOver: payment/status meaning must remain in text (or icon + text), not hue alone. | **Manual** (spot check). Badge text exists beside color (`PaymentStateBadge`). | Text labels present for payment states. **Not a formal audit;** other surfaces may still be color-heavy. |
| Accessible chart alternatives and data tables | VoiceOver on Reports aging / cash-flow; confirm textual summary is spoken and visible. | **Auto (partial):** unit tests assert `accessibilitySummary` content for aging/cash-flow DTOs (`DTODecodingTests`, `KSeFAPIClientTests`). **Manual:** Reports UI with VoiceOver. | DTO summaries tested. UI wiring uses those summaries. **Broader charts/tables not covered.** |
| Logical reading order | VoiceOver swipe order on each primary screen; Mac VoiceOver rotor / keyboard order. | **Manual**. **Planned auto:** `VoiceOverOrderTests` — not in tree. | **Not verified.** |
| Minimum touch targets | Accessibility Inspector hit targets on iPhone primary actions (≥ 44×44 pt where interactive). | **Manual** | **Not verified.** |
| Localized accessibility text | String Catalog `pl` + `en`; VoiceOver in both languages for critical flows (§12). | **Manual** for spoken a11y strings. Catalog has `en`/`pl` entries for a **subset** of product chrome — not a complete a11y string audit. | Localization **incomplete** for full product; a11y-specific strings not separately audited. Screenshots/a11y tests in both langs **not** running in CI. |
| Automation identifiers for critical flows | Stable IDs via `A11yID` / `.accessibilityIdentifier` on enrollment, tabs, overview refresh, invoice search/sync, review confirm/reject, operations, reports, members. | **Auto (partial):** IDs compile into the app; unit package does **not** enforce ID presence. Plan 03 `check_accessibility_identifiers.sh` — **not in tree**. | IDs exist for named critical controls. **No scripted completeness gate.** Gaps likely on detail/banking/settings edges. |

## §40.4 gate (release) — do not claim

| Gate criterion | Mapped verification | Claim status |
|---|---|---|
| Critical flows complete with VoiceOver and keyboard | Manual rows above + device evidence archive | **Open** |
| Dynamic Type and contrast pass | Manual Dynamic Type + contrast | **Open** |
| Charts have textual equivalents | Partial auto on report DTO summaries + manual Reports VO | **Partial foundation only** |
| Polish and English accessibility labels complete | Catalog + manual VO in `pl`/`en` | **Open** |

Independent accessibility review (Plan 05 / M4) is a separate evidence artifact under `docs/reviews/` / `release-evidence/` — **not started**.

## What CI actually runs today

From [docs/operations/ci.md](../operations/ci.md):

- `apple.yml`: `swift test` in `clients/apple/Packages/KSeFKit` only.
- Relevant a11y-related asserts: `accessibilitySummary` string checks in API/DTO tests.
- **Not** in required CI: app UI tests, VoiceOver, Dynamic Type snapshots, keyboard coverage, contrast, reduced motion, identifier completeness script, localized a11y screenshot diffs.

Unsigned `xcodebuild` for app schemes is explicitly **not** a required CI gate.

## Suggested manual smoke (when auditing)

1. iPhone: VoiceOver + largest practical Dynamic Type on Overview → invoice detail (download / reverse / summary / note) → review confirm/reject → operations sync.
2. Mac: Full Keyboard Access + VoiceOver through sidebar, invoice list, review, and a detail window; confirm menu shortcuts do not trap focus.
3. Appearance: light, dark, Increase Contrast; Reduce Motion on/off.
4. Languages: repeat critical path with device language Polish, then English.
5. Record findings with build SHA; link from M4 evidence — do not update this checklist to “pass” without that archive.

## Implementation pointers (not claims)

| Asset | Role |
|---|---|
| `clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/A11yID.swift` | `A11yID` constants (package-tested contract) |
| `clients/apple/Apps/Shared/Sources/AccessibilitySupport.swift` | Dynamic Type size cap + `ksefMoneyLabel()` |
| `docs/evidence/accessibility-baseline.md` | Screen inventory + remaining gaps (not a gate pass) |
| `docs/evidence/voiceover-audit.md` | Per-screen VoiceOver checklist (iPhone + Mac); empty until walks run |
| `clients/apple/Packages/KSeFKit/Sources/KSeFAPI/DTOs.swift` | `AgingReportDTO` / `CashFlowReportDTO.accessibilitySummary` |
| `clients/apple/Apps/Shared/Sources/ReportsView.swift` | Surfaces report summaries to VoiceOver |
| `clients/apple/Apps/Shared/Resources/Localizable.xcstrings` | `en` / `pl` catalog — primary chrome **Partial**; see [localization-baseline.md](../evidence/localization-baseline.md) |

When adding automated coverage, prefer the Plan 04 AccessibilityTests locations and a small identifier lint over ad-hoc asserts scattered in UI code.
