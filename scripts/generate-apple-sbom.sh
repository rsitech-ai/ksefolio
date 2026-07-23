#!/usr/bin/env bash
# Generate an Apple / Swift Package Manager SBOM from Package.resolved.
#
# Emits SPDX-2.3-lite JSON (no CycloneDX CLI required). If syft is on PATH
# and can read the package directory, a CycloneDX JSON is written as well.
#
# Usage:
#   ./scripts/generate-apple-sbom.sh
#   ./scripts/generate-apple-sbom.sh --output /tmp/ksefolio-apple-sbom
#   ./scripts/generate-apple-sbom.sh --resolved path/to/Package.resolved
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RESOLVED="$ROOT/clients/apple/Packages/KSeFKit/Package.resolved"
PKG_DIR="$ROOT/clients/apple/Packages/KSeFKit"
OUT_DIR="${ROOT}/artifacts/sbom"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output|-o)
      OUT_DIR="$2"
      shift 2
      ;;
    --resolved)
      RESOLVED="$2"
      PKG_DIR="$(cd "$(dirname "$RESOLVED")" && pwd)"
      shift 2
      ;;
    -h|--help)
      sed -n '2,12p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

if [[ ! -f "$RESOLVED" ]]; then
  echo "error: Package.resolved not found at $RESOLVED" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REV="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
DEST_BASE="ksefolio-apple-${STAMP}-${REV}"
SPDX_JSON="$OUT_DIR/${DEST_BASE}.spdx-lite.json"

echo "resolved:   $RESOLVED"
echo "output:     $OUT_DIR"
echo "revision:   $REV"

python3 - "$RESOLVED" "$SPDX_JSON" "$REV" <<'PY'
import json, sys, datetime, urllib.parse

resolved_path, out_path, rev = sys.argv[1:4]
data = json.load(open(resolved_path))
pins = data.get("pins") or []
packages = [{
    "SPDXID": "SPDXRef-Package-KSeFKit",
    "name": "KSeFKit",
    "versionInfo": rev,
    "downloadLocation": "NOASSERTION",
    "licenseConcluded": "NOASSERTION",
    "comment": f"from {resolved_path}",
}]
for pin in pins:
    identity = pin.get("identity") or "unknown"
    location = pin.get("location") or "NOASSERTION"
    state = pin.get("state") or {}
    version = state.get("version") or state.get("branch") or state.get("revision") or "NOASSERTION"
    revision = state.get("revision")
    spdx_id = f"SPDXRef-Package-{identity}-{version}".replace("+", "-").replace("/", "-")
    purl = (
        f"pkg:swift/{urllib.parse.quote(identity, safe='.-_')}"
        f"@{urllib.parse.quote(str(version), safe='.-_')}"
    )
    if location and location != "NOASSERTION":
        purl += f"?repository_url={urllib.parse.quote(location, safe='')}"
    pkg = {
        "SPDXID": spdx_id,
        "name": identity,
        "versionInfo": str(version),
        "downloadLocation": location,
        "licenseConcluded": "NOASSERTION",
        "externalRefs": [{
            "referenceCategory": "PACKAGE-MANAGER",
            "referenceType": "purl",
            "referenceLocator": purl,
        }],
    }
    if revision:
        pkg["comment"] = f"git revision {revision}"
    packages.append(pkg)

doc = {
    "spdxVersion": "SPDX-2.3",
    "dataLicense": "CC0-1.0",
    "SPDXID": "SPDXRef-DOCUMENT",
    "name": "ksefolio-apple",
    "documentNamespace": f"https://github.com/rsitech-ai/ksefolio/sbom/apple/{rev}",
    "creationInfo": {
        "created": datetime.datetime.now(datetime.timezone.utc)
            .replace(microsecond=0)
            .isoformat()
            .replace("+00:00", "Z"),
        "creators": ["Tool: scripts/generate-apple-sbom.sh", f"Organization: git@{rev}"],
        "comment": "SPDX-lite inventory from Package.resolved pins. Not a signed release attestation.",
    },
    "packages": packages,
}
json.dump(doc, open(out_path, "w"), indent=2)
print(f"packages: {len(packages)} (including root KSeFKit)")
print(f"wrote {out_path}")
PY

META_TXT="$OUT_DIR/${DEST_BASE}.txt"
{
  echo "tool=scripts/generate-apple-sbom.sh"
  echo "source=$RESOLVED"
  echo "revision=$REV"
  echo "generated_utc=$STAMP"
  echo "format=spdx-lite-json"
} >"$META_TXT"
echo "wrote $META_TXT"

if command -v syft >/dev/null 2>&1; then
  CDX="$OUT_DIR/${DEST_BASE}.cdx.json"
  echo "method:     syft CycloneDX (optional)"
  if syft "dir:${PKG_DIR}" -o cyclonedx-json="$CDX" >/dev/null 2>&1; then
    echo "wrote $CDX"
  else
    echo "warn: syft present but failed; SPDX-lite is the primary artifact" >&2
    rm -f "$CDX"
  fi
fi

ls -la "$OUT_DIR/${DEST_BASE}".*
