# Release provenance

KSeFolio publishes source, server artifacts, and Apple applications through
different trust chains:

- server binaries and OCI artifacts: SHA-256, SBOM, manifest, and
  Sigstore/GitHub attestations;
- macOS: Developer ID signature, hardened runtime, Apple notarization, and a
  stapled ticket;
- iOS: App Store Connect signing and review.

Checksums or an unsigned provenance stub alone do not prove builder identity
and are not a SLSA claim.

Official references:

- [GitHub artifact attestations](https://docs.github.com/en/actions/security-for-github-actions/using-artifact-attestations)
- [Verify attestations with GitHub CLI](https://cli.github.com/manual/gh_attestation_verify)
- [SLSA specification](https://slsa.dev/spec/)
- [Sigstore Cosign](https://docs.sigstore.dev/cosign/signing/signing_with_blobs/)
- [Apple notarization workflow](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Local candidate assembly

Run from a clean public commit:

```bash
git rev-parse HEAD
./scripts/generate-sbom.sh
./scripts/generate-apple-sbom.sh
(cd server && cargo build -p ksefolio-server --release --locked)
./scripts/release-manifest.sh
./scripts/release-provenance-stub.sh
```

Outputs under `artifacts/` are ignored by Git. Publish release assets together:

- server binary or OCI digest;
- server and Apple SBOMs;
- `SHA256SUMS`;
- `RELEASE_MANIFEST.json`;
- a signature or attestation bundle;
- the unsigned stub only when explicitly labelled `unsigned`.

## Hosted attestation target

The future release workflow should build from an immutable tag, use
least-privilege permissions, and publish GitHub artifact attestations. Consumer
verification will use the public repository identity:

```bash
gh attestation verify path/to/ksefolio-server \
  --owner rsitech-ai \
  --repo ksefolio
```

Do not claim a SLSA level until the generated predicate and builder satisfy
that level's current specification. Record release proof in
[Gate F](../evidence/gate-f-release.md),
[the manifest slot](../evidence/release-manifest.md), and
[the signed-RC slot](../evidence/slsa-signed-rc.md).

For the macOS package, follow
[the release runbook](releasing.md); the GitHub release must not expose an
unnotarized build as the official download.
