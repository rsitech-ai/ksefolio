# Specification status

**Reviewed:** 2026-07-23
**Target version:** 0.1.0 engineering preview

This is the concise public status of the approved KSeFolio backend and native
Apple-client specifications. “Implemented” means the behavior exists and has
local automated or runtime evidence. It does not imply Ministry of Finance,
Apple distribution, legal, or production approval.

## Coverage

| Area | Status | Evidence and remaining work |
| --- | --- | --- |
| Rust service architecture | Implemented locally | API, worker, migrations, doctor, readiness, graceful shutdown, bounded requests, structured tracing, PostgreSQL, and S3-compatible object storage pass the local audit. |
| Tenancy and authorization | Implemented locally | PostgreSQL FORCE RLS, role/capability checks, cross-organization negative tests, requester-bound exports, and tenant-scoped idempotency are covered. |
| Exact financial core | Implemented locally | Decimal money, immutable settlements, reversals, split/combine allocations, partial payment, overpayment consent, and cross-currency rejection are tested. |
| KSeF XAdES authentication | Implemented offline | Challenge, signed request, status polling, JWT redemption, certificate validation, and protected local-key provisioning are fixture-tested. Real TEST/DEMO/PRD acceptance is still open. |
| KSeF token authentication | Not implemented | The alternative `/auth/ksef-token` flow is documented by MF but this version supports XAdES only. |
| Certificate algorithms | Partial | The worker currently accepts matching RSA 2048 Authentication certificates. Official EC P-256 KSeF certificates are not supported yet. |
| KSeF encrypted exports and HWM sync | Implemented offline | RSA-OAEP-SHA256 wrapping, AES-256-CBC payloads, ordered multipart download, archive limits, quarantine, and checkpoint retention are tested. Live MF evidence is still open. |
| Production key custody | Not ready | The sealed software-key provider is limited to TEST/controlled self-hosting. Non-exportable PKCS#11/HSM or reviewed KMS custody, rotation, revocation, and live evidence remain required. |
| Bank imports and reconciliation | Implemented locally | CAMT.053, MT940, CSV, bounded archives, deterministic matching features, review, classify, and append-only settlement flows are covered. |
| Public REST/OpenAPI contract | Implemented | Contract-first endpoints, generated Swift types/client surface, drift checking, and pre-1.0 compatibility checking pass locally. Full generated-client cutover remains incremental. |
| Native iPhone application | Runtime-proven locally | Enrollment, Overview, invoices, banking, Review, reports, settings, operations, outage/recovery, and organization switching were exercised with synthetic data. |
| Native macOS application | Partial runtime evidence | Clean builds and first-run/relaunch behavior are proven. A final signed/notarized full-flow runtime and clean-log pass is required for public binary release. |
| Widgets | Source-only preview | Privacy-minimized iOS/macOS widget targets compile, but they are not embedded in distributable apps until a shared App Group is provisioned for each host/extension pair and a signed cross-process snapshot smoke passes. |
| Local data protection | Implemented locally | Keychain secrets, SQLCipher cache, file protection, privacy mode, support-bundle redaction, and local-auth gates have focused tests. |
| OIDC production identity | Partial | OIDC/PKCE/JWKS logic and local smoke tooling exist; a real production IdP login/rotation/revocation evidence run is open. |
| Notifications, Associated Domains, APNs | Partial | Privacy-minimized event envelopes and bounded delivery behavior are implemented. Live APNs and universal-link credentials/domain evidence are open. |
| Accessibility and localization | Partial | Identifiers, Dynamic Type foundations, and English/Polish primary surfaces exist. Full manual VoiceOver and complete free-form/error localization audits remain open. |
| Advisory intelligence | Partial by design | Deterministic and on-device advisory paths are non-authoritative. Trained customer-data models and final Core AI 27 adoption are not claimed. |
| Operations and resilience | Locally exercised | Backup/restore, load, chaos, certificate-expiry, object reconciliation, and health tooling have local evidence; production SLO/RPO/RTO evidence remains open. |
| Supply chain and OSS release | In progress | Apache-2.0 metadata, DCO, pinned Actions, secret/license checks, SBOM/checksum tooling, and release runbooks exist. Public history, PR, notarized artifact, fresh-download verification, and signed provenance are release gates. |

## Release-blocking gaps

The following are deliberately not represented as complete:

1. A redacted live KSeF TEST run proving XAdES acceptance, encrypted export,
   multi-part processing, and checkpoint continuation.
2. Production-grade non-exportable private-key custody and rotation/revocation
   evidence.
3. A production OIDC identity-provider flow.
4. A Developer ID-signed, notarized, stapled, Gatekeeper-verified macOS build
   launched from a fresh public download.
5. Full manual VoiceOver/localization coverage and live APNs/Associated Domains
   proof.
6. Hosted provenance/attestation and independent external security assessment.

## Normative detail

- [System design index](../architecture/system-design-index.md)
- [Full specification coverage matrix](../architecture/spec-coverage-matrix.md)
- [End-to-end audit](../evidence/e2e-audit-2026-07-23.md)
- [Roadmap](../../ROADMAP.md)
- [KSeF authentication](../operations/ksef-authentication.md)
- [Threat model](../security/threat-model.md)
