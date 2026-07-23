#!/usr/bin/env bash
# Verify Apache-2.0 / REUSE annotations for the public source tree.
#
# Lightweight gate: requires the canonical license text, NOTICE, and a
# tree-level REUSE.toml declaration. Does not rewrite every source file.
# If the `reuse` CLI is installed, also runs `reuse lint` (non-blocking WARN on
# missing CLI — same pattern as cargo-deny-check.sh).
#
# Usage:
#   ./scripts/license-headers-check.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

err=0

require_file() {
  local path="$1"
  if [[ ! -f "$path" ]]; then
    echo "ERROR: missing required file: $path" >&2
    err=1
  fi
}

require_file "LICENSES/Apache-2.0.txt"
require_file "LICENSES/MIT.txt"
require_file "LICENSE"
require_file "NOTICE"
require_file "REUSE.toml"

if [[ -f REUSE.toml ]]; then
  if ! grep -qE '^path[[:space:]]*=[[:space:]]*"\*\*"[[:space:]]*$' REUSE.toml; then
    echo "ERROR: REUSE.toml must annotate the public tree with path = \"**\"" >&2
    err=1
  fi
  if ! grep -qE '^SPDX-License-Identifier[[:space:]]*=[[:space:]]*"Apache-2\.0"[[:space:]]*$' REUSE.toml; then
    echo "ERROR: REUSE.toml must declare Apache-2.0 for the project tree" >&2
    err=1
  fi
  if ! grep -qE '^SPDX-FileCopyrightText[[:space:]]*=[[:space:]]*"2026 Rafal Sikora"[[:space:]]*$' REUSE.toml; then
    echo "ERROR: REUSE.toml must name the project copyright owner" >&2
    err=1
  fi
  if ! grep -qE '^SPDX-License-Identifier[[:space:]]*=[[:space:]]*"MIT"[[:space:]]*$' REUSE.toml; then
    echo "ERROR: REUSE.toml must preserve the pinned KSeF contract license" >&2
    err=1
  fi
fi

for dir in server clients/apple; do
  if [[ ! -d "$dir" ]]; then
    echo "ERROR: expected source root missing: $dir" >&2
    err=1
  fi
done

if [[ "$err" -ne 0 ]]; then
  echo "license-headers-check: FAILED" >&2
  exit 1
fi

echo "license-headers-check: OK (Apache-2.0 project + MIT contract pins + NOTICE + REUSE.toml)"

if command -v reuse >/dev/null 2>&1; then
  echo "Running reuse lint…"
  reuse lint
else
  echo "WARN: reuse CLI not installed; skipped full REUSE lint." >&2
  echo "  install: brew install reuse / pipx install reuse" >&2
  echo "  docs:    https://reuse.software/" >&2
fi
