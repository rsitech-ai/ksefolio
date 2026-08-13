# Releasing KSeFolio

This runbook covers RSI Tech source and direct macOS releases. A build is not a
public release until every applicable check is recorded against the exact
merged commit and exact downloaded artifact.

## Identity

- Repository: `https://github.com/rsitech-ai/ksefolio`
- Maintainer: RSI Tech
- Copyright owner: Rafal Sikora
- Contact: `info@rsitech.ai`
- License: Apache-2.0
- macOS release bundle: `ai.rsitech.ksefolio.macos`
- Apple Developer team: `2NY8A789TN`

Signing certificates, notarization credentials, API keys, provisioning
profiles, and tokens stay outside Git and outside release archives.

## Source release gate

1. Start from a clean feature branch based on public `main`.
2. Run the complete local verification matrix from
   [CONTRIBUTING.md](../../CONTRIBUTING.md) and the dated audit checklist.
3. Run `./scripts/secret-scan.sh`, `./scripts/license-headers-check.sh`,
   `./scripts/cargo-deny-check.sh`, OpenAPI drift, and SemVer checks.
4. Confirm `git diff --check`, inspect every changed file, and review
   security-sensitive boundaries against `CODEOWNERS`.
5. Open a pull request. Record local evidence and all skipped/external gates.
6. Review the exact PR head. Merge only when findings are resolved.
7. Verify public `main` with a fresh anonymous clone before tagging.

## macOS direct-distribution gate

The official Release configuration uses Developer ID signing, hardened
runtime, App Sandbox, and the `ai.rsitech.ksefolio.macos` bundle identifier.
Widget targets are intentionally not embedded in `0.1.0`: embedding remains
blocked until the host and extension share a provisioned App Group and pass a
signed cross-process snapshot smoke.

From the exact clean commit intended for release, run:

```bash
./scripts/package-macos-release.sh
```

The command generates the Xcode project, creates the Developer ID archive,
packages the archived application as a ZIP under the ignored
`artifacts/release/` directory, and prints its SHA-256 digest. It refuses to
overwrite an existing archive or ZIP. It does **not** notarize, staple, or
publish the artifact; complete the remaining gates below against the exact
printed digest.

1. Generate the project from `clients/apple/project.yml`.
2. Archive the `KSeFoliomacOS` scheme in Release from the exact clean tag.
3. Inspect the app and every nested executable with `codesign --verify
   --deep --strict --verbose=4` and `codesign -d --entitlements :-`.
   Confirm that no widget extension is embedded while the App Group gate is
   open.
4. Package the app as a ZIP or DMG without altering the signed bundle.
5. Record the git SHA, version/build, bundle identifier, signing identity,
   SHA-256, and package path.
6. Obtain artifact-specific authorization before the first Apple notarization
   upload.
7. Submit with `xcrun notarytool`, wait for `Accepted`, and archive the result
   and log without credentials.
8. Staple the ticket and run `xcrun stapler validate`.
9. Run `spctl --assess --type execute --verbose=4` on the app.
10. Generate SBOMs, `SHA256SUMS`, release manifest, and release notes.
11. Tag the exact merged commit and upload the notarized package and evidence.
12. Download the public asset into a fresh directory. Re-check SHA-256,
    signature, entitlements, Gatekeeper, stapling, launch, and runtime logs.

Do not upload an unnotarized archive as the official download. A source tag and
a notarized application release are separate deliverables and may be published
at different times.

## Release contents

- `KSeFolio-<version>-macOS.zip` or `.dmg`
- `SHA256SUMS`
- `RELEASE_MANIFEST.json`
- Rust and Apple SBOMs
- concise release notes with exact commit and known limitations
- notarization submission identifier/status and verification summary (never
  credentials)
- Apache-2.0 `LICENSE` and `NOTICE` inside or alongside the distribution

## Rollback

Git tags and release assets are immutable evidence. If a release is defective,
mark it as withdrawn, publish a replacement version, and document the reason.
Do not silently replace an asset under the same filename or tag. Keep the
private pre-publication Git bundle until the first public source and binary
release have both been independently verified.
