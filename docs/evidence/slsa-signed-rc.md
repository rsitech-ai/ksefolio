# SLSA / signed RC evidence

**Status:** scaffolding only — **Gate F / SLSA not passed**

Template for the matrix row **SLSA / signed RC evidence**. Operators may fill
the results table when a community RC is published. Empty fields mean **no
archived pass**. Local scripts and an unsigned provenance stub are **not**
SLSA Level 1+ and **not** a signed-RC archive. A local **unsigned** manifest
run (SBOMs only, no release binary) is recorded at
[release-manifest.md](release-manifest.md) — still **not** this gate.

| Related | Path |
|---|---|
| Runbook | [release-provenance.md](../operations/release-provenance.md) |
| Cosign | [runbook](../operations/cosign.md), [evidence slot](cosign.md) (signed public RC pending) |
| Signing checklist | [release-signing-checklist.md](../../scripts/release-signing-checklist.md) |
| Signing notes | [release-sign-notes.md](../../scripts/release-sign-notes.md) |
| Gate F overview | [gate-f-release.md](gate-f-release.md) |

## Local assembly (not SLSA)

```bash
git rev-parse HEAD
./scripts/generate-sbom.sh
./scripts/generate-apple-sbom.sh
(cd server && cargo build -p ksefolio-server --release)
./scripts/release-manifest.sh
./scripts/release-provenance-stub.sh
# then cosign/GPG per scripts/release-signing-checklist.md
```

Typical outputs under `artifacts/release/` (gitignored):

| Artifact | Script | Notes |
|---|---|---|
| `SHA256SUMS` | `release-checksums.sh` / `release-manifest.sh` | Digests only |
| `RELEASE_MANIFEST.json` | `release-manifest.sh` | Local metadata + lockfile digests |
| `provenance.stub.json` | `release-provenance-stub.sh` | **Unsigned** SLSA-shaped stub |
| `*.cosign.bundle` / `*.asc` | operator ([cosign.md](../operations/cosign.md)) | Ad-hoc until CI; **do not commit** |

## Archive checklist (fill only from a real RC)

- [ ] Git SHA / tag recorded
- [ ] Server + Apple SBOMs published next to artifacts
- [ ] `SHA256SUMS` + `RELEASE_MANIFEST.json` published
- [ ] Second-party checksum verification recorded
- [ ] Cosign keyless **or** GPG signatures linked (Rekor / `.asc`)
- [ ] **Signed** provenance attestation verified (`gh attestation verify` or
      cosign) — **not** the local `provenance.stub.json` alone
- [ ] Bundle copied under `release-evidence/` (or equivalent) and linked below
- [ ] Release notes state: **SLSA not claimed** unless Level criteria met

## Results

| Field | Value |
|---|---|
| RC / release id | _empty_ |
| Git SHA | _empty_ |
| SBOM paths | _empty_ |
| `SHA256SUMS` / manifest paths | _empty_ |
| Signature / Rekor link | _empty_ — see also [cosign.md](cosign.md) |
| Provenance attestation link | _empty_ (stub alone is insufficient) |
| `gh attestation verify` / cosign output (redacted) | _empty_ |
| Scorecard snapshot link | _empty_ — see [scorecard.md](scorecard.md) (sketch only; pass still open) |
| Actions pin audit link | [actions-pinning.md](actions-pinning.md) fresh public audit pending (**not** Gate F / SLSA L3) |
| Local unsigned manifest (not this gate) | [release-manifest.md](release-manifest.md) — tip `45f332a`, SBOMs only, **unsigned** |
| `release-evidence/` path | _empty_ |
| Operator / second verifier | _empty_ |
| Claimed SLSA level | **none** — do not fill until Level criteria met |

## Remaining for true SLSA Level X

| Level (SLSA v1.0 intent) | What would be required here | Status |
|---|---|---|
| **L1** | Consistent build process documented; provenance generated (even if unsigned) | **Partial** — local stub + runbook only; not CI-generated |
| **L2** | Hosted build platform; signed provenance; identity-bound builder | **Not started** — no release workflow attestations on `rsitech-ai/ksefolio` |
| **L3** | Hardened isolated builder; non-falsifiable provenance; Scorecard **pass** + pinned Actions SHA | **Not started** — pinning inventory Partial only ([actions-pinning.md](actions-pinning.md)); Scorecard pass open |

**Do not mark this gate complete** and **do not claim Gate F or any SLSA level**
until the Results table is filled from verified, archived attestations — not
from local stubs alone.
