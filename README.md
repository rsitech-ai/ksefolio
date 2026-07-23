# KSeFolio

Open-source KSeF invoice and settlement intelligence for Polish businesses.

[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Rust](https://img.shields.io/badge/backend-Rust-000000.svg)](server/)
[![Swift](https://img.shields.io/badge/clients-SwiftUI-F05138.svg)](clients/apple/)
[![Maintained by RSI Tech](https://img.shields.io/badge/maintainer-RSI%20Tech-635BFF.svg)](https://rsitech.ai)

![KSeFolio overview on iPhone](docs/assets/screenshots/overview-ios.png)

KSeFolio synchronizes invoices from Poland’s Krajowy System e-Faktur,
preserves immutable source evidence, imports bank statements, and supports
reviewable settlement reconciliation. A Rust server remains the sole financial
authority; native iPhone and macOS clients provide encrypted local caching,
offline reading, review workflows, and advisory on-device intelligence.

> KSeFolio is an independent open-source project maintained by RSI Tech. It is
> not affiliated with or endorsed by the Polish Ministry of Finance or the
> National Revenue Administration.

## Current status

KSeFolio `0.1.x` is an engineering preview. The local synthetic-data stack,
Rust workspace, Apple package, iOS application flow, and Developer ID-signed
macOS archive have passed the repository’s local end-to-end audit. The macOS
archive is not an approved download until notarization and fresh-download
verification pass. Real KSeF TEST, DEMO, and production acceptance still
require operator credentials and have not been claimed.

- Local runtime: verified with synthetic data.
- KSeF XAdES authentication: implemented and fixture-tested.
- Real Ministry of Finance environment acceptance: not yet evidenced.
- Production private-key custody: not ready; the local sealed-key provider is
  for TEST and controlled self-hosted evaluation.
- Direct macOS distribution: only artifacts marked as Developer ID signed,
  notarized, stapled, and Gatekeeper-verified are approved downloads.

See the concise [specification status](docs/specification/status.md), detailed
[coverage matrix](docs/architecture/spec-coverage-matrix.md), and dated
[audit report](docs/evidence/e2e-audit-2026-07-23.md).

## What is included

- Pure-Rust KSeF 2.0 XAdES authentication and encrypted-export processing.
- Immutable FA(3) source storage, parsing, quarantine, and high-water-mark sync.
- CAMT.053, MT940, and CSV bank statement imports.
- Exact-decimal settlement ledger, reversal, split/combine allocation, and
  human-reviewed reconciliation.
- Organization isolation with PostgreSQL row-level security and audit trails.
- Native SwiftUI iPhone and macOS clients with Keychain/SQLCipher protection.
- OpenAPI contract, generated Swift surface, Docker Compose, operational
  runbooks, SBOM/checksum helpers, and security documentation.

## Download

When available, verified macOS builds are published on the
[GitHub Releases](https://github.com/rsitech-ai/ksefolio/releases) page. Check
the release notes and `SHA256SUMS` before opening an archive. No public binary
is currently claimed; until a release is listed, use the source tree only for
development and evaluation.

The iPhone application is currently built from source; no App Store release is
claimed.

## Authenticate KSeF

KSeFolio app enrollment and Ministry of Finance authorization are separate:

1. Enroll the Apple app into your KSeFolio server using OIDC or the one-time
   `ksefen_…` token printed by the server.
2. Obtain a KSeF certificate with purpose **Authentication** in the official
   KSeF taxpayer application. An **Offline** certificate cannot authenticate.
3. Provision the certificate and matching private key on the server. The Apple
   apps never import or store the KSeF private key.
4. Start the worker for the same KSeF environment in which the certificate,
   permissions, and public encryption keys were created.

Follow the complete, security-conscious
[KSeF authentication guide](docs/operations/ksef-authentication.md). It links
the current official Ministry of Finance documentation and clearly marks the
RSA-only and production-custody limitations of this release.

![KSeF connection status in KSeFolio](docs/assets/screenshots/ksef-connections-ios.png)

## Quick start

Prerequisites: Docker Desktop (or compatible Compose), Rust `1.85+`, and Xcode
26 for Apple development.

```bash
cp deploy/compose/.env.example deploy/compose/.env
docker compose --env-file deploy/compose/.env \
  -f deploy/compose/compose.yaml up --build -d

curl --fail http://127.0.0.1:8080/health/ready
KSEFOLIO_DATABASE_URL='postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio' \
  cargo run --manifest-path server/Cargo.toml --bin ksefolio-server -- doctor
```

Create a synthetic local organization and one-time app enrollment token:

```bash
KSEFOLIO_DATABASE_URL='postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio' \
  cargo run --manifest-path server/Cargo.toml --bin ksefolio-server -- \
    bootstrap \
    --org-name 'KSeFolio Demo' \
    --owner-subject 'synthetic-demo-owner' \
    --owner-name 'Demo Owner'
```

For detailed setup, environment variables, health checks, shutdown, backup,
and recovery, use the [Community Compose guide](docs/operations/community-compose.md)
and [operations runbook](docs/operations/runbook.md).

## Build and test

```bash
cargo fmt --manifest-path server/Cargo.toml --all -- --check
cargo clippy --manifest-path server/Cargo.toml \
  --workspace --all-targets --all-features -- -D warnings
cargo test --manifest-path server/Cargo.toml --workspace --all-features

swift test --package-path clients/apple/Packages/KSeFKit --parallel

./scripts/check-openapi-swift-drift.sh
./scripts/check-public-api-semver.sh
./scripts/license-headers-check.sh
./scripts/secret-scan.sh
./scripts/cargo-deny-check.sh
```

Database-backed integration tests require an explicitly dedicated database
whose name ends in `_test`. See [CONTRIBUTING.md](CONTRIBUTING.md) for the
complete contributor setup and test-safety rules.

## Architecture and documentation

- [System design index](docs/architecture/system-design-index.md)
- [OpenAPI contract](contracts/public-api.openapi.yaml)
- [Specification status](docs/specification/status.md)
- [Roadmap](ROADMAP.md)
- [KSeF authentication](docs/operations/ksef-authentication.md)
- [Threat model](docs/security/threat-model.md)
- [Privacy data inventory](docs/privacy/data-inventory.md)
- [Security reporting](SECURITY.md)
- [Support](SUPPORT.md)
- [Contributing](CONTRIBUTING.md)
- [Release process](docs/operations/releasing.md)
- [Open-source project guide](docs/OPEN_SOURCE.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

## Open-source project

Copyright 2026 Rafal Sikora. Publicly maintained by
[RSI Tech](https://rsitech.ai) and licensed under the
[Apache License 2.0](LICENSE). See [NOTICE](NOTICE) and
[MAINTAINERS.md](MAINTAINERS.md).

- Public and confidential project contact: [info@rsitech.ai](mailto:info@rsitech.ai)
- Issues and feature requests: [GitHub Issues](https://github.com/rsitech-ai/ksefolio/issues)
- Security vulnerabilities: follow [SECURITY.md](SECURITY.md); do not disclose
  them in public issues.
