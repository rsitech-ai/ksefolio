# Open-source project guide

KSeFolio is an Apache-2.0 monorepo maintained by
[RSI Tech](https://rsitech.ai). The copyright owner is Rafal Sikora. Public and
confidential project contact: `info@rsitech.ai`.

## Repository map

| Path | Purpose |
| --- | --- |
| `server/` | Rust API, worker, CLI, domain, persistence, KSeF, financial, notification, and operations crates |
| `clients/apple/` | Native SwiftUI iPhone/macOS applications, widgets, shared packages, and generated OpenAPI surface |
| `contracts/` | Versioned public OpenAPI contract and compatibility baseline |
| `deploy/compose/` | Preferred local/self-hosted development profile |
| `deploy/kubernetes/` | Non-production deployment sketch; not an HA claim |
| `models/` | Model manifests and synthetic placeholder assets |
| `docs/` | Architecture, operations, security, privacy, status, and evidence |
| `scripts/` | Reproducible local policy, contract, SBOM, checksum, and smoke checks |

## License and contributions

- Project source and documentation: [Apache-2.0](../LICENSE).
- Attribution: [NOTICE](../NOTICE).
- Tree-level REUSE metadata: [`REUSE.toml`](../REUSE.toml).
- Contributions require Developer Certificate of Origin sign-off (`git
  commit -s`); no broad CLA is required.
- Source-library dependencies are not vendored. Their licenses remain their
  own and are inventoried from lockfiles in release SBOMs.
- Three pinned Ministry of Finance KSeF contract artifacts are retained for
  offline interoperability tests under the upstream MIT License; see
  [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Read [CONTRIBUTING.md](../CONTRIBUTING.md), [GOVERNANCE.md](../GOVERNANCE.md),
[MAINTAINERS.md](../MAINTAINERS.md), and [CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md)
before opening a pull request.

## Security and private data

Only synthetic fixtures belong in the repository. Never commit or attach real
KSeF tokens, private keys, passwords, taxpayer identifiers, invoice XML, bank
statements, signing credentials, or production logs.

Report vulnerabilities through a private GitHub Security Advisory or the
fallback in [SECURITY.md](../SECURITY.md). Public support and confidential
project contact share `info@rsitech.ai`, but secrets and production records
must never be sent by ordinary email.

## Development and verification

The README provides the short build path. The complete acceptance surface is:

1. Rust format, Clippy with warnings denied, workspace tests, and rustdoc.
2. Dedicated-database integration tests and live local S3 roundtrip.
3. Swift package tests and clean iOS/macOS builds.
4. OpenAPI regeneration/drift and SemVer checks.
5. License, secret, dependency, action-pin, and generated-file checks.
6. Local Compose start/readiness/doctor, interaction smoke, restart/recovery,
   and clean-log inspection.

The dated [end-to-end audit](evidence/e2e-audit-2026-07-23.md) records the
baseline. New releases must record evidence for the exact merged commit; old
evidence is not transferable.

## Release honesty

The following labels are intentionally distinct:

- **source-ready** — public tree/history/metadata verified.
- **runtime-proven locally** — realistic local app/service flows exercised.
- **download-ready** — exact macOS artifact Developer ID signed, notarized,
  stapled, Gatekeeper/checksum verified after a fresh public download.
- **production-ready** — live KSeF, production identity/key custody,
  resilience, monitoring, accessibility, security, and operational gates all
  independently evidenced.

KSeFolio `0.1.x` is not represented as production-ready. See
[specification status](specification/status.md) and
[releasing](operations/releasing.md).
