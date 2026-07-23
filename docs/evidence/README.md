# Verification and release evidence

This directory separates current proof, repeatable checklists, and external
production gates. A checklist is not a pass. Empty result fields mean the gate
is still open.

Start with the
[current specification status](../specification/status.md) and the
[end-to-end audit](e2e-audit-2026-07-23.md).

## Current local evidence

| Area | Evidence | Status |
|---|---|---|
| End-to-end implementation audit | [e2e-audit-2026-07-23.md](e2e-audit-2026-07-23.md) | Local runtime and test baseline; production gates remain open |
| iOS product screens | [screenshot manifest](../assets/screenshots/README.md) | Synthetic local data only |
| Rust dependency policy | [cargo-deny.md](cargo-deny.md) | Local check; not Gate F |
| Secret scanning | [secret-scan.md](secret-scan.md) | Local check; repeat on the curated public history |
| Accessibility | [accessibility-baseline.md](accessibility-baseline.md), [VoiceOver checklist](voiceover-audit.md) | Foundations present; full audit open |
| Localization | [localization-baseline.md](localization-baseline.md) | Partial EN/PL baseline |

## External and release gates

| Gate | Evidence slot | Current status |
|---|---|---|
| Live KSeF TEST | [gate-a-ksef-test.md](gate-a-ksef-test.md) | Open: requires user-controlled TEST credential and archived Ministry response |
| Independent security review | [gate-c-security-review.md](gate-c-security-review.md) | Open |
| Production backup/restore | [gate-d-backup-restore.md](gate-d-backup-restore.md) | Local drill only; production RPO/RTO open |
| Release supply chain | [gate-f-release.md](gate-f-release.md) | Open |
| Signed RC / provenance | [slsa-signed-rc.md](slsa-signed-rc.md) | Open |
| Release manifest | [release-manifest.md](release-manifest.md) | Fresh public release-candidate result pending |
| Cosign verification | [cosign.md](cosign.md) | Signed server artifact pending |
| OpenSSF Scorecard | [scorecard.md](scorecard.md) | Public default-branch run pending |
| Action pin audit | [actions-pinning.md](actions-pinning.md) | Public release PR audit pending |

Other integration evidence slots remain deliberately empty until the required
external credentials or infrastructure are available:

- [APNs live delivery](apns-live-delivery.md)
- [Associated Domains / AASA](associated-domains-aasa.md)
- [OIDC smoke](oidc-smoke.md)
- [Certificate-expiry alerting](cert-expiry-alerting.md)
- [KSeF certificate expiry](cert-expiry-alerting.md)
- [Chaos smoke](gate-e-chaos-smoke.md)

For a release candidate, record the public commit, UTC time, exact command,
tool version, redacted output, artifact SHA-256, and reviewer. Store bulky
generated outputs with the release assets or in a dedicated redacted
`release-evidence/` bundle instead of committing private workstation dumps.
