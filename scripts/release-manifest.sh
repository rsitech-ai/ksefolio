#!/usr/bin/env bash
# Build a local release checksum manifest (SHA256SUMS + RELEASE_MANIFEST.json).
#
# Partial Plan 05 / SLSA-ish helper. Records what was hashed and from which
# git revision. Does NOT produce SLSA provenance, Sigstore attestations, or a
# Gate F / signed-RC pass.
#
# Usage:
#   ./scripts/release-manifest.sh
#   ./scripts/release-manifest.sh --binary path/to/ksefolio-server
#   ./scripts/release-manifest.sh --allow-missing-binary
#   ./scripts/release-manifest.sh --output-dir /tmp/release
#
# Defaults:
#   output-dir: artifacts/release
#   (also accepts release-checksums.sh flags: --binary, --sbom-dir, --allow-missing-binary)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT}/artifacts/release"
CHECKSUM_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir|-o)
      OUT_DIR="$2"
      shift 2
      ;;
    --binary|--sbom-dir)
      CHECKSUM_ARGS+=("$1" "$2")
      shift 2
      ;;
    --allow-missing-binary)
      CHECKSUM_ARGS+=("$1")
      shift
      ;;
    -h|--help)
      sed -n '2,18p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

SUMS_FILE="${OUT_DIR}/SHA256SUMS"
MANIFEST_FILE="${OUT_DIR}/RELEASE_MANIFEST.json"

mkdir -p "$OUT_DIR"

# Prefer the checksum helper so SUMS and manifest stay in lockstep.
if [[ ${#CHECKSUM_ARGS[@]} -gt 0 ]]; then
  "$ROOT/scripts/release-checksums.sh" --output "$SUMS_FILE" "${CHECKSUM_ARGS[@]}"
else
  "$ROOT/scripts/release-checksums.sh" --output "$SUMS_FILE"
fi

GIT_SHA="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
GIT_SHORT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
GIT_DIRTY="unknown"
if git -C "$ROOT" rev-parse HEAD >/dev/null 2>&1; then
  if git -C "$ROOT" status --porcelain | grep -q .; then
    GIT_DIRTY="dirty"
  else
    GIT_DIRTY="clean"
  fi
fi
GENERATED_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Hash lockfiles when present (inputs, not release binaries).
lockfile_digest() {
  local path="$1"
  if [[ ! -f "$path" ]]; then
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$path" | awk '{print $1}'
  else
    shasum -a 256 -- "$path" | awk '{print $1}'
  fi
}

CARGO_LOCK_SHA=""
if CARGO_LOCK_SHA="$(lockfile_digest "$ROOT/server/Cargo.lock")"; then
  :
else
  CARGO_LOCK_SHA="missing"
fi

APPLE_RESOLVED="$ROOT/clients/apple/Packages/KSeFKit/Package.resolved"
APPLE_RESOLVED_SHA=""
if APPLE_RESOLVED_SHA="$(lockfile_digest "$APPLE_RESOLVED")"; then
  :
else
  APPLE_RESOLVED_SHA="missing"
fi

python3 - "$MANIFEST_FILE" "$SUMS_FILE" "$GIT_SHA" "$GIT_SHORT" "$GIT_DIRTY" \
  "$GENERATED_UTC" "$CARGO_LOCK_SHA" "$APPLE_RESOLVED_SHA" <<'PY'
import json, sys
(
    out_path,
    sums_path,
    git_sha,
    git_short,
    git_dirty,
    generated_utc,
    cargo_lock_sha,
    apple_resolved_sha,
) = sys.argv[1:9]

artifacts = []
with open(sums_path, encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        # GNU "hash  name" (two spaces) or single-space variants.
        parts = line.split(None, 1)
        if len(parts) != 2:
            continue
        digest, name = parts
        artifacts.append({"name": name, "sha256": digest})

manifest = {
    "schema": "ksefolio.release-manifest/v1",
    "disclaimer": (
        "Local checksum manifest only. Not SLSA provenance, not a signed "
        "attestation, and not Gate F / signed-RC evidence."
    ),
    "generated_utc": generated_utc,
    "source": {
        "git_sha": git_sha,
        "git_short": git_short,
        "git_tree": git_dirty,
    },
    "inputs": {
        "server_cargo_lock_sha256": cargo_lock_sha,
        "apple_package_resolved_sha256": apple_resolved_sha,
    },
    "checksums_file": "SHA256SUMS",
    "artifacts": artifacts,
    "signing": {
        "status": "not_included",
        "see": "scripts/release-sign-notes.md",
        "checklist": "scripts/release-signing-checklist.md",
    },
    "provenance": {
        "status": "stub_only",
        "see": "scripts/release-provenance-stub.sh",
        "runbook": "docs/operations/release-provenance.md",
    },
}
with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(manifest, fh, indent=2)
    fh.write("\n")
print(f"wrote {out_path}")
print(f"artifacts: {len(artifacts)}")
PY

echo "manifest: $MANIFEST_FILE"
echo "sums:     $SUMS_FILE"
# ponytail: manifest is operator-local metadata; ceiling = no builder identity /
# hermeticity. Upgrade path = CI release workflow + signed provenance (SLSA L1+).
