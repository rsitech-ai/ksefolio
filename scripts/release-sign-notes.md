# Release signing notes (community)

Partial Plan 05 supply-chain documentation. These steps help community
operators **sign and verify** release binaries and SBOM checksums. They do
**not** claim SLSA provenance, Scorecard, or a Gate F / production-ready
release.

**No secrets belong in this repository.** Signing keys, tokens, and OIDC
credentials stay in your local keyring, CI secret store, or Sigstore
identity — never commit them.

## Prerequisites

1. Build the server binary (release preferred):

   ```bash
   (cd server && cargo build -p ksefolio-server --release)
   ```

2. Generate SBOMs:

   ```bash
   ./scripts/generate-sbom.sh
   ./scripts/generate-apple-sbom.sh
   ```

3. Emit checksum manifest:

   ```bash
   ./scripts/release-manifest.sh
   # → artifacts/release/SHA256SUMS + RELEASE_MANIFEST.json
   ```

4. Optional unsigned provenance stub (paperwork only — **not** SLSA):

   ```bash
   ./scripts/release-provenance-stub.sh
   # → artifacts/release/provenance.stub.json
   ```

Operator checklist: [release-signing-checklist.md](release-signing-checklist.md).

## Preferred: cosign keyless (OIDC) when available

Full local recipe (keyless + key-based + image examples):
[docs/operations/cosign.md](../docs/operations/cosign.md).
Evidence slot (empty = not passed): [docs/evidence/cosign.md](../docs/evidence/cosign.md).
Stub helper: `./scripts/cosign-verify-example.sh` (prints instructions + unsigned
archive blocked-path probe; exits 1 if `cosign` is missing — does not sign).

Use [Sigstore](https://www.sigstore.dev/) / `cosign` with **keyless OIDC**
(GitHub Actions, Google, Microsoft, etc.) so there is no long-lived private
key in the repo or on a laptop.

Install cosign from upstream releases (pin the version you trust). Examples
below assume `cosign` is on `PATH` and you already authenticated to an OIDC
issuer that Sigstore accepts.

```bash
# Sign a blob (binary or SHA256SUMS). Cosign records the certificate in
# Rekor; you do not store a private key in-tree.
cosign sign-blob \
  --yes \
  --bundle artifacts/release/ksefolio-server.cosign.bundle \
  server/target/release/ksefolio-server

cosign sign-blob \
  --yes \
  --bundle artifacts/release/SHA256SUMS.cosign.bundle \
  artifacts/release/SHA256SUMS
```

Verify (community / consumers):

```bash
cosign verify-blob \
  --bundle artifacts/release/ksefolio-server.cosign.bundle \
  --certificate-identity-regexp 'https://github.com/.+' \
  --certificate-oidc-issuer-regexp 'https://token.actions.githubusercontent.com|https://accounts.google.com|https://login.microsoftonline.com/.+' \
  server/target/release/ksefolio-server
```

Tighten `--certificate-identity` / issuer flags to your exact org, workflow,
and ref before calling a release “signed for production.” Until CI publishes
stable identity anchors, treat keyless signing as **operator practice**, not
a completed SLSA level.

OCI images (when a release image exists):

```bash
# Example only — image name/tag are operator-owned.
cosign sign --yes ghcr.io/EXAMPLE/ksefolio-server:VERSION
cosign verify ghcr.io/EXAMPLE/ksefolio-server:VERSION
```

## Fallback: detached GPG signatures

When OIDC keyless signing is unavailable (air-gapped build, no Sigstore
connectivity), use a personal or community GPG key **you already manage**:

```bash
gpg --detach-sign --armor \
  -o artifacts/release/SHA256SUMS.asc \
  artifacts/release/SHA256SUMS

gpg --detach-sign --armor \
  -o artifacts/release/ksefolio-server.asc \
  server/target/release/ksefolio-server
```

Verify:

```bash
gpg --verify artifacts/release/SHA256SUMS.asc artifacts/release/SHA256SUMS
shasum -a 256 -c artifacts/release/SHA256SUMS   # or: sha256sum -c
```

Publish only the public key fingerprint and the `.asc` / cosign bundles
alongside release assets. Never publish private keys or passphrases.

## What this does *not* cover yet

| Gap | Status |
|---|---|
| SLSA provenance / in-toto attestations | Local **unsigned** stub only — **do not claim**; see [release-provenance.md](../docs/operations/release-provenance.md) |
| Automated `cosign` in GitHub Actions | **Not started** — local sketch only: [cosign.md](../docs/operations/cosign.md) |
| Scorecard / pinned Actions SHA policy | **Partial** sketch — [openssf-scorecard.md](../docs/operations/openssf-scorecard.md); pass still open |
| Reproducible build bit-for-bit CI | Incomplete |
| Apple archive notarization signing | Outside this script set (Plan 05 Task 7) |

See also: [release signing checklist](release-signing-checklist.md),
[release provenance (SLSA-ish)](../docs/operations/release-provenance.md),
[SLSA / signed RC evidence slot](../docs/evidence/slsa-signed-rc.md),
[operations runbook](../docs/operations/runbook.md), server SBOM
`scripts/generate-sbom.sh`, Apple SBOM `scripts/generate-apple-sbom.sh`,
checksum manifest `scripts/release-manifest.sh`.
