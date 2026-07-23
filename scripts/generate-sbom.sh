#!/usr/bin/env bash
# Generate a server-side Software Bill of Materials (SBOM).
#
# Prefers `cargo cyclonedx` when installed and the workspace resolves.
# Falls back to `cargo sbom`, then `cargo metadata`, then a Cargo.lock
# SPDX-ish list so operators still get an artifact during WIP breakage.
#
# Apple / Swift SBOM: ./scripts/generate-apple-sbom.sh (Package.resolved).
#
# Usage:
#   ./scripts/generate-sbom.sh
#   ./scripts/generate-sbom.sh --output /tmp/ksefolio-sbom
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_DIR="$ROOT/server"
OUT_DIR="${ROOT}/artifacts/sbom"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output|-o)
      OUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '2,15p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REV="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
DEST_BASE="ksefolio-server-${STAMP}-${REV}"
SPDX_JSON="$OUT_DIR/${DEST_BASE}.spdx-lite.json"

echo "server dir: $SERVER_DIR"
echo "output:     $OUT_DIR"
echo "revision:   $REV"

write_spdx_from_packages() {
  local source_note="$1"
  local tmp
  tmp="$(mktemp)"
  cat >"$tmp"
  python3 - "$SPDX_JSON" "$REV" "$source_note" "$tmp" <<'PY'
import json, sys, datetime
out_path, rev, source_note, pkgs_path = sys.argv[1:5]
packages = json.load(open(pkgs_path))
doc = {
    "spdxVersion": "SPDX-2.3",
    "dataLicense": "CC0-1.0",
    "SPDXID": "SPDXRef-DOCUMENT",
    "name": "ksefolio-server",
    "documentNamespace": f"https://github.com/rsitech-ai/ksefolio/sbom/server/{rev}",
    "creationInfo": {
        "created": datetime.datetime.now(datetime.timezone.utc)
            .replace(microsecond=0)
            .isoformat()
            .replace("+00:00", "Z"),
        "creators": ["Tool: scripts/generate-sbom.sh", f"Organization: git@{rev}"],
        "comment": (
            f"{source_note}. Prefer cargo cyclonedx when the workspace resolves. "
            "Apple SBOM: scripts/generate-apple-sbom.sh."
        ),
    },
    "packages": packages,
}
json.dump(doc, open(out_path, "w"), indent=2)
print(f"packages: {len(packages)}")
PY
  rm -f "$tmp"
  echo "wrote $SPDX_JSON"
  echo "note: Apple client SBOM: ./scripts/generate-apple-sbom.sh"
}

emit_lockfile_fallback() {
  local lock="$SERVER_DIR/Cargo.lock"
  if [[ ! -f "$lock" ]]; then
    echo "error: no Cargo.lock at $lock and cargo tools failed" >&2
    exit 1
  fi
  echo "method:     Cargo.lock SPDX-ish fallback"
  python3 - "$lock" <<'PY' | write_spdx_from_packages "SPDX-ish fallback from Cargo.lock (workspace metadata unavailable)"
import json, sys, re
text = open(sys.argv[1]).read()
# Cargo.lock v3/v4: [[package]] blocks with name = "..." / version = "..."
pkgs = []
seen = set()
for block in re.split(r"\n\[\[package\]\]\n", text):
    name_m = re.search(r'(?m)^name = "([^"]+)"', block)
    ver_m = re.search(r'(?m)^version = "([^"]+)"', block)
    if not name_m or not ver_m:
        continue
    name, version = name_m.group(1), ver_m.group(1)
    key = (name, version)
    if key in seen:
        continue
    seen.add(key)
    pkgs.append({
        "SPDXID": f"SPDXRef-Package-{name}-{version}".replace("+", "-"),
        "name": name,
        "versionInfo": version,
        "downloadLocation": "NOASSERTION",
        "licenseConcluded": "NOASSERTION",
        "externalRefs": [
            {
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": f"pkg:cargo/{name}@{version}",
            }
        ],
    })
json.dump(pkgs, sys.stdout)
PY
}

if command -v cargo >/dev/null 2>&1 && cargo cyclonedx --help >/dev/null 2>&1; then
  echo "method:     cargo cyclonedx (--describe binaries)"
  if (
    cd "$SERVER_DIR"
    cargo cyclonedx \
      --manifest-path Cargo.toml \
      --format json \
      --all-features \
      --describe binaries
  ); then
    shopt -s nullglob
    matches=("$SERVER_DIR"/apps/server/*.cdx.json)
    if [[ ${#matches[@]} -gt 0 ]]; then
      for f in "${matches[@]}"; do
        dest="$OUT_DIR/${DEST_BASE}.cdx.json"
        mv -f "$f" "$dest"
        echo "wrote $dest"
      done
      {
        echo "tool=cargo-cyclonedx"
        echo "describe=binaries"
        echo "revision=$REV"
        echo "generated_utc=$STAMP"
        echo "apple_sbom=scripts/generate-apple-sbom.sh"
      } >"$OUT_DIR/${DEST_BASE}.txt"
      ls -la "$OUT_DIR/${DEST_BASE}".*
      exit 0
    fi
    echo "warn: cyclonedx succeeded but no apps/server/*.cdx.json; falling back" >&2
  else
    echo "warn: cargo cyclonedx failed (workspace may not resolve); falling back" >&2
  fi
fi

if command -v cargo >/dev/null 2>&1 && cargo sbom --help >/dev/null 2>&1; then
  echo "method:     cargo sbom"
  if (cd "$SERVER_DIR" && cargo sbom >"$OUT_DIR/${DEST_BASE}.spdx.json"); then
    echo "wrote $OUT_DIR/${DEST_BASE}.spdx.json"
    exit 0
  fi
  echo "warn: cargo sbom failed; falling back" >&2
fi

if command -v cargo >/dev/null 2>&1; then
  echo "method:     cargo metadata fallback (SPDX-ish package list)"
  META_JSON="$OUT_DIR/${DEST_BASE}.cargo-metadata.json"
  if (cd "$SERVER_DIR" && cargo metadata --format-version 1 --all-features >"$META_JSON"); then
    python3 - "$META_JSON" <<'PY' | write_spdx_from_packages "SPDX-ish fallback from cargo metadata"
import json, sys
meta = json.load(open(sys.argv[1]))
packages = []
for p in meta.get("packages", []):
    packages.append({
        "SPDXID": f"SPDXRef-Package-{p['name']}-{p['version']}".replace("+", "-"),
        "name": p["name"],
        "versionInfo": p["version"],
        "downloadLocation": p.get("source") or "NOASSERTION",
        "licenseConcluded": (p.get("license") or "NOASSERTION"),
        "externalRefs": [
            {
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": f"pkg:cargo/{p['name']}@{p['version']}",
            }
        ],
    })
json.dump(packages, sys.stdout)
PY
    echo "raw metadata: $META_JSON"
    exit 0
  fi
  echo "warn: cargo metadata failed; falling back to Cargo.lock" >&2
  rm -f "$META_JSON"
fi

emit_lockfile_fallback
