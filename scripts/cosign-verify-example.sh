#!/usr/bin/env bash
# Print a local cosign verify recipe for community release artifacts.
#
# This is intentionally a stub:
#   - does NOT sign anything
#   - does NOT embed or invent signatures / bundles
#   - does NOT read signing secrets or private keys
#   - not Gate F / signed-RC / SLSA evidence by itself
#
# Also probes the unsigned release-manifest archive vs missing cosign
# bundles and prints an honest BLOCKED-ON-NO-SIGNED-RC note when verify
# cannot proceed. That probe is paperwork honesty only — not a pass.
#
# Exit codes:
#   0 — cosign found on PATH; recipe (+ blocked-path probe) printed
#   1 — cosign missing (recipe + probe still printed)
#   2 — usage error
#
# Usage:
#   ./scripts/cosign-verify-example.sh
#   ./scripts/cosign-verify-example.sh --help
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UNSIGNED_ARCHIVE="${ROOT}/docs/evidence/artifacts/release-manifest-2026-07-22"
OPERATOR_RELEASE="${ROOT}/artifacts/release"

usage() {
  sed -n '2,22p' "$0"
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi
if [[ $# -gt 0 ]]; then
  echo "unknown arg: $1" >&2
  usage >&2
  exit 2
fi

cat <<'EOF'
# KSeFolio cosign verify example (local sketch — not Gate F)

Runbook:  docs/operations/cosign.md
Evidence: docs/evidence/cosign.md   (snapshot ≠ signed RC pass)
Unsigned: docs/evidence/release-manifest.md  (paperwork only)
Checklist: scripts/release-signing-checklist.md

1) Assemble artifacts (unsigned provenance stub is paperwork only):
     ./scripts/release-manifest.sh
     ./scripts/release-provenance-stub.sh

2) Preferred — keyless verify (tighten identity anchors for real RCs):
     cosign verify-blob \
       --bundle artifacts/release/ksefolio-server.cosign.bundle \
       --certificate-identity-regexp 'https://github.com/.+' \
       --certificate-oidc-issuer-regexp 'https://token.actions.githubusercontent.com|https://accounts.google.com|https://login.microsoftonline.com/.+' \
       server/target/release/ksefolio-server

3) Fallback — key-based verify (public key only; never commit cosign.key):
     cosign verify-blob \
       --key cosign.pub \
       --bundle artifacts/release/ksefolio-server.cosign.bundle \
       server/target/release/ksefolio-server

4) Optional — OCI image (operator-owned registry/tag):
     cosign verify ghcr.io/EXAMPLE/ksefolio-server:VERSION

5) Always re-check digests:
     sha256sum -c artifacts/release/SHA256SUMS   # or: shasum -a 256 -c

Do not commit bundles, private keys, or fake signatures.
EOF

# --- Honesty probe: unsigned paperwork vs missing signed RC -------------
# ponytail: local path probes only; ceiling = no network / no gh release
# list. Upgrade: wire real verify when a published bundle exists.
echo
echo "## blocked-path probe (unsigned ≠ signed RC)"

unsigned_present=0
if [[ -f "${UNSIGNED_ARCHIVE}/RELEASE_MANIFEST.json" \
   && -f "${UNSIGNED_ARCHIVE}/provenance.stub.json" \
   && -f "${UNSIGNED_ARCHIVE}/SHA256SUMS" ]]; then
  unsigned_present=1
  echo "unsigned_archive: PRESENT  ${UNSIGNED_ARCHIVE/#$ROOT\//}"
  echo "  (RELEASE_MANIFEST.json + provenance.stub.json + SHA256SUMS — unsigned)"
else
  echo "unsigned_archive: ABSENT   ${UNSIGNED_ARCHIVE/#$ROOT\//}"
fi

bundle_count=0
if [[ -d "${OPERATOR_RELEASE}" ]]; then
  shopt -s nullglob
  bundles=("${OPERATOR_RELEASE}"/*.cosign.bundle)
  bundle_count="${#bundles[@]}"
  shopt -u nullglob
fi
sig_count=0
if [[ -d "${UNSIGNED_ARCHIVE}" ]]; then
  shopt -s nullglob
  sigs=(
    "${UNSIGNED_ARCHIVE}"/*.cosign.bundle
    "${UNSIGNED_ARCHIVE}"/*.sig
    "${UNSIGNED_ARCHIVE}"/*.crt
  )
  sig_count="${#sigs[@]}"
  shopt -u nullglob
fi

echo "operator_release_bundles: ${bundle_count} under artifacts/release/ (gitignored)"
echo "committed_archive_sigs:   ${sig_count} under unsigned archive (expect 0)"

if [[ "${unsigned_present}" -eq 1 && "${bundle_count}" -eq 0 && "${sig_count}" -eq 0 ]]; then
  echo "status: BLOCKED-ON-NO-SIGNED-RC"
  echo "  Unsigned release-manifest paperwork exists; no cosign bundles / sigs."
  echo "  Do not claim Gate F / signed RC / SLSA from this probe."
  echo "  See: docs/evidence/release-manifest.md → docs/evidence/cosign.md"
else
  echo "status: probe inconclusive (unexpected layout) — still not a Gate F pass"
fi

if ! command -v cosign >/dev/null 2>&1; then
  echo >&2
  echo "error: cosign not found on PATH" >&2
  echo "  install a pinned release from https://github.com/sigstore/cosign/releases" >&2
  echo "  then re-run: ${ROOT}/scripts/cosign-verify-example.sh" >&2
  exit 1
fi

echo
echo "ok: cosign on PATH — $(command -v cosign)"
cosign version 2>&1 | head -n 5 || true
echo "note: this script did not verify any artifact; see docs/operations/cosign.md"
exit 0
