#!/usr/bin/env bash
# Emit SHA-256 checksums for the ksefolio-server binary and SBOM outputs.
#
# Partial supply-chain helper (Plan 05 Task 8 slice). Does NOT produce SLSA
# provenance, Sigstore attestations, or a production-ready / Gate F-complete
# claim. Signing steps: scripts/release-sign-notes.md
#
# Usage:
#   ./scripts/release-checksums.sh
#   ./scripts/release-checksums.sh --binary path/to/ksefolio-server
#   ./scripts/release-checksums.sh --sbom-dir /tmp/sbom --output /tmp/SHA256SUMS
#
# Defaults:
#   binary:   server/target/release/ksefolio-server (else debug, else PATH)
#   sbom-dir: artifacts/sbom
#   output:   artifacts/release/SHA256SUMS
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BINARY=""
SBOM_DIR="${ROOT}/artifacts/sbom"
OUT_FILE="${ROOT}/artifacts/release/SHA256SUMS"
REQUIRE_BINARY=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary)
      BINARY="$2"
      shift 2
      ;;
    --sbom-dir)
      SBOM_DIR="$2"
      shift 2
      ;;
    --output|-o)
      OUT_FILE="$2"
      shift 2
      ;;
    --allow-missing-binary)
      REQUIRE_BINARY=0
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

resolve_binary() {
  if [[ -n "$BINARY" ]]; then
    printf '%s\n' "$BINARY"
    return
  fi
  # Release manifest prefers the release binary only.
  if [[ -x "$ROOT/server/target/release/ksefolio-server" ]]; then
    printf '%s\n' "$ROOT/server/target/release/ksefolio-server"
    return
  fi
  # Debug / PATH fallback is for required-binary runs (dev convenience).
  # --allow-missing-binary must not hash a debug build as "ksefolio-server".
  if [[ "$REQUIRE_BINARY" -eq 0 ]]; then
    return 1
  fi
  if [[ -x "$ROOT/server/target/debug/ksefolio-server" ]]; then
    printf '%s\n' "$ROOT/server/target/debug/ksefolio-server"
    return
  fi
  if command -v ksefolio-server >/dev/null 2>&1; then
    command -v ksefolio-server
    return
  fi
  return 1
}

sha256_file() {
  local path="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    # Prefer GNU-style "hash  path" (two spaces). Normalize basename for the
    # published SUMS file so paths are release-relative, not machine-absolute.
    local hash
    hash="$(sha256sum -- "$path" | awk '{print $1}')"
    printf '%s  %s\n' "$hash" "$(basename -- "$path")"
  else
    local hash
    hash="$(shasum -a 256 -- "$path" | awk '{print $1}')"
    printf '%s  %s\n' "$hash" "$(basename -- "$path")"
  fi
}

BIN_PATH=""
if BIN_PATH="$(resolve_binary)"; then
  if [[ ! -f "$BIN_PATH" || ! -x "$BIN_PATH" ]]; then
    echo "error: binary not executable: $BIN_PATH" >&2
    exit 1
  fi
elif [[ "$REQUIRE_BINARY" -eq 1 ]]; then
  echo "error: ksefolio-server binary not found" >&2
  echo "  build: (cd server && cargo build -p ksefolio-server --release)" >&2
  echo "  or pass --binary /path/to/ksefolio-server" >&2
  echo "  or --allow-missing-binary to hash SBOM files only" >&2
  exit 1
else
  echo "note: skipping binary (--allow-missing-binary)" >&2
fi

FILES=()
if [[ -n "$BIN_PATH" ]]; then
  FILES+=("$BIN_PATH")
fi

if [[ -d "$SBOM_DIR" ]]; then
  while IFS= read -r -d '' f; do
    FILES+=("$f")
  done < <(find "$SBOM_DIR" -type f \( \
    -name '*.spdx-lite.json' -o \
    -name '*.spdx.json' -o \
    -name '*.cdx.json' -o \
    -name '*.cyclonedx.json' -o \
    -name '*.json' -o \
    -name '*.xml' -o \
    -name '*.tar.gz' -o \
    -name '*.sbom' \
  \) -print0 | sort -z)
else
  echo "note: SBOM dir missing ($SBOM_DIR); hash binary only" >&2
  echo "  generate first: ./scripts/generate-sbom.sh && ./scripts/generate-apple-sbom.sh" >&2
fi

if [[ ${#FILES[@]} -eq 0 ]]; then
  echo "error: nothing to hash (no binary, no SBOM files under $SBOM_DIR)" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_FILE")"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

{
  echo "# KSeFolio release SHA-256 checksums"
  echo "# revision: $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "# generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# note: partial supply-chain artifact — not SLSA provenance"
  for f in "${FILES[@]}"; do
    sha256_file "$f"
  done
} >"$TMP"

mv "$TMP" "$OUT_FILE"
trap - EXIT

echo "wrote $OUT_FILE"
echo "files hashed: ${#FILES[@]}"
# ponytail: listing only; upgrade path = scripts/release/verify_release_bundle.sh (Plan 05)
while IFS= read -r line; do
  [[ "$line" == \#* ]] && continue
  [[ -z "$line" ]] && continue
  echo "  $line"
done <"$OUT_FILE"
