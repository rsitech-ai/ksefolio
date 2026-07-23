# ADR 0002: Single SPM manifest for Phase 0 Swift modules

**Status:** Accepted — 2026-07-21

## Decision

Phase 0 ships one Swift package, `clients/apple/Packages/KSeFKit`, containing
separate library targets (`KSeFDomain`, `KSeFIntelligence`, `KSeFSync`,
`KSeFTestSupport`). Module boundaries and dependency direction follow the
Apple-client design (section 13.1). `KSeFCoreAI27` keeps its own package
manifest and is never referenced by `KSeFKit` or the stable workspace, as
mandated by the design.

## Rationale

Target-level boundaries enforce the same import rules as separate packages
while avoiding a dozen manifests and cross-package version pinning during the
foundation phase. Targets can be promoted to standalone packages later without
changing any import statement.

## Consequences

- `swift test` in one directory covers all Phase 0 modules.
- Splitting a target out later is mechanical (move directory, add manifest).
- The isolation requirement for Core AI is unaffected because it was never in
  this package.
