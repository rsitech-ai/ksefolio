# Gate F — release / supply-chain evidence

**Status:** checklist only — **no archived release-evidence bundle**; **Gate F not passed**

SBOM, checksum manifest, signing, and provenance steps for a community RC or
tagged release. Completing local scripts does **not** equal SLSA or Gate F until
attestations are produced, verified, and archived. A local unsigned manifest
run is archived at [release-manifest.md](release-manifest.md) — **still not** a
published RC or Gate F pass.

| Related | Path |
|---|---|
| Runbook | [release-provenance.md](../operations/release-provenance.md) |
| Cosign | [runbook](../operations/cosign.md), [evidence slot](cosign.md) (signed public RC pending) |
| Scorecard | [runbook](../operations/openssf-scorecard.md), [evidence slot](scorecard.md), [remediation](../operations/scorecard-remediation.md) (public `main` run pending) |
| Actions pinning | [policy](../operations/actions-pinning.md), [evidence slot](actions-pinning.md) (fresh public audit pending) |
| SLSA / signed RC slot | [slsa-signed-rc.md](slsa-signed-rc.md) (empty results = not passed) |
| Local unsigned manifest archive | [release-manifest.md](release-manifest.md) (SBOMs only; **no** signatures) |
| Signing checklist | [release-signing-checklist.md](../../scripts/release-signing-checklist.md) |

## Scripts to run (operator)

| Step | Command / doc | Output (typical) |
|---|---|---|
| Server SBOM | `./scripts/generate-sbom.sh` | `artifacts/sbom/` |
| Apple SBOM | `./scripts/generate-apple-sbom.sh` | `artifacts/sbom/` |
| Checksum manifest | `./scripts/release-manifest.sh` | `artifacts/release/SHA256SUMS` + `RELEASE_MANIFEST.json` |
| Provenance stub | `./scripts/release-provenance-stub.sh` | `artifacts/release/provenance.stub.json` (**unsigned**) |
| Cosign | [cosign.md](../operations/cosign.md), `./scripts/cosign-verify-example.sh` | No signed public release candidate; record fresh verification in [cosign.md](cosign.md) |
| Signing practice | [release-signing-checklist.md](../../scripts/release-signing-checklist.md) | cosign/GPG bundle (ad-hoc until CI) |

Example local assembly (not SLSA):

```bash
git rev-parse HEAD
./scripts/generate-sbom.sh
./scripts/generate-apple-sbom.sh
(cd server && cargo build -p ksefolio-server --release)
./scripts/release-manifest.sh
./scripts/release-provenance-stub.sh
# then cosign/GPG per scripts/release-signing-checklist.md
```

## Archive checklist (fill when publishing)

- [ ] Git SHA / tag recorded
- [ ] Server + Apple SBOM published next to artifacts
- [ ] `SHA256SUMS` + `RELEASE_MANIFEST.json` published and verified by a second party
- [ ] Signature or attestation bundle linked (Rekor / `.asc`)
- [ ] **Signed** provenance attestation verified (`gh attestation verify` / cosign)
      — **not** the local unsigned stub alone
- [ ] Bundle copied under `release-evidence/` (or equivalent) and indexed from M5
- [ ] Results filled in [slsa-signed-rc.md](slsa-signed-rc.md)

## Results

| Field | Value |
|---|---|
| Release / RC id | _empty_ |
| Git SHA | _empty_ |
| SBOM paths | _empty_ |
| Checksums / manifest paths | _empty_ |
| Signature / provenance link | _empty_ |
| `release-evidence/` path | _empty_ |

**Do not mark Gate F complete** until the archive checklist is filled and
Scorecard **pass** / CI cosign gaps called out in release-provenance are closed
or explicitly deferred with an owner. Scorecard sketch, cosign sketch, and
Actions pinning sketch docs alone are **not** a pass. **Do not claim any SLSA
level** from local stubs alone.
