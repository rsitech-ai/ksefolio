# Security Policy

Please report vulnerabilities privately through GitHub Security Advisories
("Report a vulnerability" on the repository Security tab). If private
advisories are unavailable, email `info@rsitech.ai` with the subject
`KSeFolio security report`. Do not open public issues for vulnerabilities.

RSI Tech aims to acknowledge reports within 72 hours. Coordinated disclosure
is preferred; we will credit reporters unless anonymity is requested. Never
send production KSeF tokens, certificates with private keys, taxpayer data, or
unredacted invoice/bank records. Use synthetic reproduction data and arrange a
secure transfer channel if sensitive evidence is essential.

## Supported versions

Security fixes are applied to the latest released `0.1.x` build and `main`.
Pre-release snapshots and older preview builds are not guaranteed to receive
backports.

Scope includes the Rust backend, the Apple clients, the OpenAPI contract,
model manifests, and release/build tooling in this repository.

Threat priorities and code-mapped mitigations:
[docs/security/threat-model.md](docs/security/threat-model.md).

Independent review orientation (Gate C evidence pack — review slot empty, not a pass):
[docs/security/reviewer-brief.md](docs/security/reviewer-brief.md),
[docs/evidence/gate-c-security-review.md](docs/evidence/gate-c-security-review.md).

Privacy field map (purpose, storage, retention, roles, sync, telemetry/AI,
export/deletion) — engineering inventory only, not legal advice:
[docs/privacy/data-inventory.md](docs/privacy/data-inventory.md).
