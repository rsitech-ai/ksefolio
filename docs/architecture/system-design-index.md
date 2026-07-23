# KSeFolio System Design Index

**Date:** 2026-07-21
**Status:** Backend and Apple-client designs approved; implementation is an
engineering preview with explicit release gaps.

## Product boundary

The product consists of two independently buildable but contract-coordinated systems:

1. A Rust-only server that owns KSeF integration, immutable source records, financial state, settlement events, authorization, audit, notifications, and public APIs.
2. Native Swift/SwiftUI iPhone and macOS clients that provide local encrypted caching, platform-native workflows, offline reading, review commands, system integrations, and progressively enhanced on-device intelligence.

The Rust server is the sole financial authority. Apple clients may cache projections and queue user intent, but no local or AI-generated result becomes authoritative before the server accepts it.

## Normative design and delivery documents

- [Project name ADR: KSeFolio](../adr/0001-project-name-ksefolio.md)
- [Rust backend production and open-source design](../superpowers/specs/2026-07-21-ksef-rust-backend-design.md)
- [Native Apple clients production and open-source design](../superpowers/specs/2026-07-21-ksef-apple-clients-design.md)
- [Concise implementation status](../specification/status.md)
- [Roadmap](../../ROADMAP.md)
- [Specification coverage matrix](spec-coverage-matrix.md)
- [Public API SemVer policy](public-api-semver.md)

## Shared contract decisions

- Versioned REST/JSON API described by OpenAPI ([SemVer policy](public-api-semver.md); local path-baseline gate).
- Swift client generated from the server contract.
- Exact decimal strings for monetary amounts.
- Cursor pagination and durable client change cursors.
- Server-Sent Events as wake-up hints, not an independent source of truth.
- Idempotency keys and resource versions for review mutations.
- Generic OIDC with native Authorization Code and PKCE.
- Device-bound rotating refresh-token families.
- Opaque APNs event identifiers.
- Public backend/client compatibility matrix.

## Deployment profiles

### Community

- Self-hosted Rust server.
- PostgreSQL and S3-compatible object storage.
- Community OIDC provider.
- Community-built Apple apps using independent bundle IDs, signing, Associated Domains, and APNs credentials.

### Official hosted

- Managed Rust backend.
- Official App Store/TestFlight iPhone app.
- Mac App Store and/or signed/notarized direct Mac build.
- Same open-source financial workflow as the community profile.

## Production-readiness rule

Architecture approval is not a production-readiness claim. Each system must pass its documented correctness, security, privacy, resilience, accessibility, performance, distribution, supply-chain, and open-source release gates before a stable production designation.
