#!/usr/bin/env bash
# Emit an *unsigned* local provenance stub in in-toto Statement / SLSA
# provenance v1 *shape* for operator review.
#
# This is intentionally incomplete:
#   - no Sigstore / cosign signature
#   - no CI builder identity (OIDC certificate)
#   - no hermetic / reproducible-build proof
#   - not SLSA Level 1+ and not Gate F / signed-RC evidence
#
# Usage:
#   ./scripts/release-provenance-stub.sh
#   ./scripts/release-provenance-stub.sh --manifest artifacts/release/RELEASE_MANIFEST.json
#   ./scripts/release-provenance-stub.sh --output /tmp/provenance.stub.json
#
# Defaults:
#   manifest: artifacts/release/RELEASE_MANIFEST.json (run release-manifest.sh first)
#   output:   artifacts/release/provenance.stub.json
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT}/artifacts/release/RELEASE_MANIFEST.json"
OUT_FILE="${ROOT}/artifacts/release/provenance.stub.json"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --manifest)
      MANIFEST="$2"
      shift 2
      ;;
    --output|-o)
      OUT_FILE="$2"
      shift 2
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

if [[ ! -f "$MANIFEST" ]]; then
  echo "error: manifest not found: $MANIFEST" >&2
  echo "  run: ./scripts/release-manifest.sh" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_FILE")"
GENERATED_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 - "$MANIFEST" "$OUT_FILE" "$GENERATED_UTC" "$ROOT" <<'PY'
import json, sys, os, platform

manifest_path, out_path, generated_utc, root = sys.argv[1:5]
manifest = json.load(open(manifest_path, encoding="utf-8"))
source = manifest.get("source") or {}
git_sha = source.get("git_sha") or "unknown"

subjects = []
for art in manifest.get("artifacts") or []:
    name = art.get("name")
    digest = art.get("sha256")
    if not name or not digest:
        continue
    subjects.append({
        "name": name,
        "digest": {"sha256": digest},
    })

if not subjects:
    print("error: manifest has no artifacts", file=sys.stderr)
    sys.exit(1)

# Shape follows in-toto Statement + SLSA Provenance v1 field names so a future
# CI path can swap builder.id and sign. This file is unsigned.
statement = {
    "_type": "https://in-toto.io/Statement/v1",
    "subject": subjects,
    "predicateType": "https://slsa.dev/provenance/v1",
    "predicate": {
        "buildDefinition": {
            "buildType": "https://ksefolio.local/buildTypes/operator-local/v1",
            "externalParameters": {
                "repository": "https://github.com/rsitech-ai/ksefolio",
                "git_sha": git_sha,
                "git_tree": source.get("git_tree"),
            },
            "internalParameters": {
                "host": {
                    "system": platform.system(),
                    "machine": platform.machine(),
                    "python": platform.python_version(),
                },
                "workspace_root_basename": os.path.basename(os.path.abspath(root)),
            },
            "resolvedDependencies": [
                {
                    "uri": f"git+https://github.com/rsitech-ai/ksefolio@{git_sha}",
                    "digest": {"gitCommit": git_sha},
                }
            ],
        },
        "runDetails": {
            "builder": {
                # Explicitly non-CI. Consumers must reject this for SLSA claims.
                "id": "https://ksefolio.local/builders/unsigned-operator-laptop/v1",
            },
            "metadata": {
                "invocationId": f"local-{git_sha}-{generated_utc}",
                "startedOn": generated_utc,
                "finishedOn": generated_utc,
            },
        },
    },
    "_ksefolio": {
        "status": "unsigned_stub",
        "disclaimer": (
            "NOT a verified SLSA attestation. No signature, no CI identity, "
            "no hermetic build proof. Do not claim SLSA Level 1+ or Gate F."
        ),
        "manifest": os.path.relpath(manifest_path, root) if manifest_path.startswith(root) else manifest_path,
        "next_steps": [
            "scripts/release-signing-checklist.md",
            "docs/operations/release-provenance.md#github-attestations-planned",
            "docs/evidence/slsa-signed-rc.md",
        ],
    },
}

with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(statement, fh, indent=2)
    fh.write("\n")
print(f"wrote {out_path}")
print(f"subjects: {len(subjects)}")
print("note: unsigned stub — not SLSA; see docs/operations/release-provenance.md")
PY

# ponytail: stub only (no signature / builder OIDC). Ceiling = SLSA L0-ish
# paperwork. Upgrade path = GitHub Actions attest-build-provenance (or
# slsa-github-generator) + cosign attest on release tags for rsitech-ai/ksefolio.
