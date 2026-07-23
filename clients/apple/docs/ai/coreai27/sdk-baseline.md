# Core AI 27 SDK Baseline

**Status:** Blocked on final Xcode 27
**Date:** 2026-07-22
**Package:** `clients/apple/Packages/KSeFolioCoreAI27` (stub only)
**Stable link:** none — optional `project-coreai27.yml` only

## Gate

Production Core AI adoption requires **final** (non-beta, non-RC) Xcode 27 with
iOS 27 / macOS 27 SDKs. Until then:

| Check | Command | Expected today |
|---|---|---|
| Final SDK | `bash clients/apple/Scripts/coreai27/check_final_sdk.sh` | **Fails** with an explicit final-SDK requirement |
| Stable isolation | `bash clients/apple/Scripts/coreai27/check_isolation.sh` | **Passes** |
| Stable imports | `bash clients/apple/Scripts/check_stable_imports.sh` | **Passes** |
| Stub package | `swift test --package-path clients/apple/Packages/KSeFolioCoreAI27` | **Passes** on Xcode 26 via `#if canImport(CoreAI)` stubs |

No production enablement. `CoreAIAvailability.isProductionEnabled` is always
`false` in this scaffold.

## Recorded toolchain (to fill when final ships)

| Field | Value |
|---|---|
| Xcode version / build | *blocked — set when final Xcode 27 is installed* |
| Swift version | *blocked* |
| iPhoneOS SDK | *blocked — require 27.x* |
| macOS SDK | *blocked — require 27.x* |
| Core AI framework version (SDK) | *blocked* |
| Supported device matrix | *blocked* |
| Final API documentation | <https://developer.apple.com/documentation/coreai/> |
| Deviations from July 2026 beta API | *none recorded — no beta production path* |

Fill every row in the same commit that flips `check_final_sdk.sh` green. Do not
leave unresolved filler markers in a commit that claims production readiness.

## Isolation boundary

- Stable `project.yml` lists only `KSeFKit`.
- `Apps/` and `Packages/` (except `Packages/KSeFolioCoreAI27/`) must never
  `import CoreAI` or reference `KSeFolioCoreAI27` / `project-coreai27`.
- Opt-in targets: `KSeFolioiOSCoreAI27`, `KSeFoliomacOSCoreAI27` in
  `project-coreai27.yml` only.
- `Scripts/generate-projects.sh` generates from `project.yml` alone.

## Honest adoption state

| Area | State |
|---|---|
| Isolation scripts + stub package | **Partial** (this scaffold) |
| Model conversion / manifest | Not-started |
| Runtime registry / specialization | Stub fail-closed only |
| Embedding / reranking providers | Not-started |
| Numerical / behavioral parity | Not-started |
| Performance / energy gate | Not-started |
| Policy routing / kill switch | Not-started |
| Release decision | Blocked on final SDK |

See the Core AI 27 item in the repository
[`ROADMAP.md`](../../../../../ROADMAP.md).
