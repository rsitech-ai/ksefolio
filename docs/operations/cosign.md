# Cosign signing and verification

Cosign is used for server binaries, checksum manifests, and OCI artifacts. It
does not replace Apple Developer ID signing or Apple notarization for the
macOS app.

Official documentation:

- [Sigstore Cosign](https://docs.sigstore.dev/cosign/signing/signing_with_blobs/)
- [Cosign verification](https://docs.sigstore.dev/cosign/verifying/verify/)

## Sign a release blob

Prefer keyless signing from a protected hosted workflow. For a local release
candidate, this command starts an external identity flow and must be performed
only by an authorized release operator:

```bash
cosign sign-blob \
  --yes \
  --bundle artifacts/release/SHA256SUMS.cosign.bundle \
  artifacts/release/SHA256SUMS
```

Never commit private keys, OIDC tokens, or keychain exports.

## Verify

Pin the expected GitHub Actions workflow identity when CI signing exists:

```bash
cosign verify-blob \
  --bundle SHA256SUMS.cosign.bundle \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp \
    '^https://github.com/rsitech-ai/ksefolio/.github/workflows/release\\.yml@refs/tags/v[0-9].*$' \
  SHA256SUMS
```

For a manually signed candidate, publish and document the exact certificate
identity used. Do not loosen identity matching merely to make verification
pass.

Record the artifact digest, signature bundle, identity, command, redacted
output, and second verifier in [the evidence slot](../evidence/cosign.md).
Until those fields are filled from a public release candidate, signed-RC and
Gate F remain open.
