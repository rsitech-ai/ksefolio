# Release signing checklist (community)

Use this checklist when producing a **community release candidate** for
supply-chain review. Completing every box is **operator practice** — it is
**not** SLSA Level 1+, not Gate F, and not a signed-RC archive pass.

Runbook: [docs/operations/release-provenance.md](../docs/operations/release-provenance.md)
Cosign sketch: [docs/operations/cosign.md](../docs/operations/cosign.md),
evidence [docs/evidence/cosign.md](../docs/evidence/cosign.md)
Evidence slot: [docs/evidence/slsa-signed-rc.md](../docs/evidence/slsa-signed-rc.md)

## Before signing

- [ ] Clean git tree (`git status` empty), or record `git_tree: dirty` deliberately
- [ ] Full commit SHA recorded (`git rev-parse HEAD`) in release notes
- [ ] `server/Cargo.lock` and Apple `Package.resolved` match the tagged tree
- [ ] Server SBOM: `./scripts/generate-sbom.sh`
- [ ] Apple SBOM: `./scripts/generate-apple-sbom.sh`
- [ ] Release build: `(cd server && cargo build -p ksefolio-server --release)`
- [ ] Checksum manifest: `./scripts/release-manifest.sh`
  - produces `artifacts/release/SHA256SUMS` and `RELEASE_MANIFEST.json`
- [ ] Provenance stub (local, unsigned): `./scripts/release-provenance-stub.sh`
  - produces `artifacts/release/provenance.stub.json`
  - **do not** present the stub as a signed SLSA attestation

## Signing (pick one path)

Preferred when OIDC is available — see [release-sign-notes.md](release-sign-notes.md)
and [docs/operations/cosign.md](../docs/operations/cosign.md):

- [ ] `cosign sign-blob` on `ksefolio-server` (bundle next to binary)
- [ ] `cosign sign-blob` on `SHA256SUMS` (and optionally `RELEASE_MANIFEST.json`)
- [ ] Rekor / bundle paths recorded for consumers
- [ ] Optional: `./scripts/cosign-verify-example.sh` (prints recipe + blocked-path probe; fails if cosign missing)

Fallback when OIDC is unavailable:

- [ ] Detached GPG `.asc` for binary and `SHA256SUMS`
- [ ] Public key fingerprint published with the release (never private keys)

## Verification (second machine / person)

- [ ] `sha256sum -c SHA256SUMS` (or `shasum -a 256 -c`) succeeds
- [ ] Cosign / GPG verify succeeds with **tightened** identity anchors when known
- [ ] Release notes state explicitly: **SLSA not claimed**; list open gaps

## Still required for true SLSA / Gate F

Do **not** check these until CI actually produces them:

- [ ] GitHub Actions release workflow on `rsitech-ai/ksefolio` with minimal permissions
- [ ] Build provenance attestation (`actions/attest-build-provenance` or
      `slsa-github-generator`) bound to the workflow identity
- [ ] Consumer verify via `gh attestation verify` / cosign with org+workflow+ref
- [ ] OpenSSF Scorecard **pass** archived in [scorecard.md](../docs/evidence/scorecard.md) + Actions pinned by full commit SHA
- [ ] Archived bundle under `release-evidence/` linked from
      [docs/evidence/slsa-signed-rc.md](../docs/evidence/slsa-signed-rc.md)

Until those land, matrix status stays **Partial** for SLSA / signed RC —
scaffolding only, **Gate F not passed**.
