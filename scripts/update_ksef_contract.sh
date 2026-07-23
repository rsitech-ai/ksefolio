#!/usr/bin/env bash
# Update pinned KSeF OpenAPI (+ optional schema refresh notes).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version=2.6.1
base="$root/server/openapi/ksef/$version"
mkdir -p "$base"
curl --fail --location --proto '=https' --tlsv1.2 \
  https://api.ksef.mf.gov.pl/docs/v2/openapi.json \
  --output "$base/openapi.json.new"
if command -v jq >/dev/null; then
  jq --sort-keys . "$base/openapi.json.new" > "$base/openapi.json"
else
  python3 -c "import json,sys; json.dump(json.load(open(sys.argv[1])), open(sys.argv[2],'w'), sort_keys=True, indent=2)" \
    "$base/openapi.json.new" "$base/openapi.json"
fi
rm -f "$base/openapi.json.new"
(
  cd "$base"
  shasum -a 256 openapi.json | awk '{print $1"  openapi.json"}' > SHA256SUMS
)
echo "Pinned OpenAPI at $base (see docs/operations/ksef-contract-update.md for XSD refresh)."
