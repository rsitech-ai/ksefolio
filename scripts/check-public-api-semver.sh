#!/usr/bin/env bash
# Local SemVer / stability gate for contracts/public-api.openapi.yaml.
#
# Fails when:
#   - info.version is missing or empty
#   - a baseline path+method was removed (breaking-change heuristic)
#
# Additive paths/operations are allowed (MINOR intent). Updating the committed
# baseline after an intentional MAJOR break:
#   ./scripts/check-public-api-semver.sh --update-baseline
#
# Not a required PR CI check. Full compatibility suite remains open.
#
# Usage:
#   ./scripts/check-public-api-semver.sh
#   ./scripts/check-public-api-semver.sh --update-baseline
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OPENAPI="$ROOT/contracts/public-api.openapi.yaml"
BASELINE="$ROOT/contracts/public-api.baseline.json"
UPDATE=0

if [[ "${1:-}" == "--update-baseline" ]]; then
  UPDATE=1
elif [[ $# -gt 0 ]]; then
  echo "Usage: $0 [--update-baseline]" >&2
  exit 2
fi

if [[ ! -f "$OPENAPI" ]]; then
  echo "ERROR: missing OpenAPI contract: $OPENAPI" >&2
  exit 1
fi

# ponytail: line-oriented OpenAPI scrape (no PyYAML). Ceiling: nested YAML
# oddities / path-level $ref. Upgrade: real OpenAPI parser when full suite lands.
extract_current() {
  python3 - "$OPENAPI" <<'PY'
import json
import re
import sys
from pathlib import Path

METHODS = frozenset(
    {"get", "post", "put", "patch", "delete", "head", "options", "trace"}
)

text = Path(sys.argv[1]).read_text(encoding="utf-8")

version = None
in_info = False
for line in text.splitlines():
    if re.match(r"^info:\s*$", line):
        in_info = True
        continue
    if in_info:
        if re.match(r"^[A-Za-z0-9_-]+:\s*$", line) and not line.startswith(" "):
            in_info = False
        else:
            m = re.match(r"^  version:\s*(.+?)\s*$", line)
            if m:
                version = m.group(1).strip().strip("\"'")
                if " #" in version:
                    version = version.split(" #", 1)[0].rstrip()
                break

ops: list[str] = []
in_paths = False
current_path = None
for line in text.splitlines():
    if re.match(r"^paths:\s*$", line):
        in_paths = True
        current_path = None
        continue
    if not in_paths:
        continue
    if re.match(r"^[A-Za-z0-9_-]+:\s*$", line) and not line.startswith(" "):
        break
    pm = re.match(r"^  (/[^:]+):\s*$", line)
    if pm:
        current_path = pm.group(1)
        continue
    if current_path is None:
        continue
    mm = re.match(r"^    ([A-Za-z]+):\s*$", line)
    if mm and mm.group(1).lower() in METHODS:
        ops.append(f"{mm.group(1).upper()} {current_path}")

print(
    json.dumps(
        {
            "source": "contracts/public-api.openapi.yaml",
            "infoVersion": version,
            "operations": sorted(ops),
        }
    )
)
PY
}

CURRENT_JSON="$(extract_current)"

if [[ "$UPDATE" -eq 1 ]]; then
  python3 -c '
import json, sys
data = json.loads(sys.argv[1])
path = sys.argv[2]
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
print(len(data["operations"]))
' "$CURRENT_JSON" "$BASELINE" >/dev/null
  count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["operations"]))' "$BASELINE")"
  echo "check-public-api-semver: wrote baseline ($count operations) → $BASELINE"
  exit 0
fi

if [[ ! -f "$BASELINE" ]]; then
  echo "ERROR: missing baseline $BASELINE" >&2
  echo "  create with: $0 --update-baseline" >&2
  exit 1
fi

python3 -c '
import json, sys

current = json.loads(sys.argv[1])
baseline_path = sys.argv[2]
with open(baseline_path, encoding="utf-8") as f:
    baseline = json.load(f)

version = current.get("infoVersion")
errors = []

if not version:
    errors.append(
        "info.version is missing or empty in contracts/public-api.openapi.yaml"
    )

base_ops = set(baseline.get("operations") or [])
cur_ops = set(current.get("operations") or [])
removed = sorted(base_ops - cur_ops)
if removed:
    errors.append(
        "breaking-change heuristic: removed path/operation(s) vs baseline "
        f"({baseline_path}):"
    )
    errors.extend(f"  - {op}" for op in removed)
    errors.append(
        "  → bump info.version MAJOR, document the break, then re-run with "
        "--update-baseline"
    )

added = sorted(cur_ops - base_ops)
if errors:
    print("check-public-api-semver: FAILED", file=sys.stderr)
    for line in errors:
        print(line, file=sys.stderr)
    sys.exit(1)

print(
    f"check-public-api-semver: ok (version={version}, "
    f"ops={len(cur_ops)}, baseline={len(base_ops)}, additive={len(added)})"
)
if added:
    print(
        "  note: additive operations not yet in baseline "
        "(MINOR intent; refresh baseline when shipping):"
    )
    for op in added:
        print(f"    + {op}")
' "$CURRENT_JSON" "$BASELINE"
