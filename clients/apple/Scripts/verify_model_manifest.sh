#!/usr/bin/env bash
# Verify models/manifests/*.json against artifact SHA-256 and SPDX fields.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
MANIFEST_DIR="$ROOT/models/manifests"
failed=0

if [[ ! -d "$MANIFEST_DIR" ]]; then
  echo "missing $MANIFEST_DIR" >&2
  exit 1
fi

shopt -s nullglob
manifests=("$MANIFEST_DIR"/*.json)
if [[ ${#manifests[@]} -eq 0 ]]; then
  echo "no manifests in $MANIFEST_DIR" >&2
  exit 1
fi

for manifest in "${manifests[@]}"; do
  echo "checking $(basename "$manifest")"
  python3 - "$ROOT" "$manifest" <<'PY' || failed=1
import hashlib, json, sys
from pathlib import Path
root = Path(sys.argv[1])
doc = json.loads(Path(sys.argv[2]).read_text())
required = ["model_id", "version", "framework", "sha256", "licenseSPDX", "artifactPath"]
for key in required:
    if not doc.get(key):
        print(f"missing {key}", file=sys.stderr)
        sys.exit(1)
sha = doc["sha256"].lower()
if len(sha) != 64 or any(c not in "0123456789abcdef" for c in sha):
    print("sha256 must be 64 hex chars", file=sys.stderr)
    sys.exit(1)
artifact = root / doc["artifactPath"]
if not artifact.is_file():
    print(f"artifact missing: {artifact}", file=sys.stderr)
    sys.exit(1)
data = artifact.read_bytes()
digest = hashlib.sha256(data).hexdigest()
if digest != sha:
    print(f"hash mismatch: expected {sha} got {digest}", file=sys.stderr)
    sys.exit(1)
size = doc.get("artifactSizeBytes")
if size is not None and int(size) != len(data):
    print(f"size mismatch: expected {size} got {len(data)}", file=sys.stderr)
    sys.exit(1)
if not doc.get("evaluationDatasetVersion"):
    print("evaluationDatasetVersion required", file=sys.stderr)
    sys.exit(1)
print(f"  ok {doc['model_id']}@{doc['version']} ({len(data)} bytes)")
PY
done

if [[ "$failed" -ne 0 ]]; then
  echo "manifest verification failed" >&2
  exit 1
fi
echo "all manifests verified"
