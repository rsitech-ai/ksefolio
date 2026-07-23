#!/usr/bin/env bash
# Stable-import policy for the Apple client (Plan 03 / Plan 06).
# Delegates Core AI isolation to Scripts/coreai27/check_isolation.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

bash Scripts/coreai27/check_isolation.sh

if command -v rg >/dev/null 2>&1; then
  if matches=$(rg -n '^import CoreAI\b|\bCoreAI\.' Apps Packages \
    --glob '*.swift' \
    --glob '!Packages/KSeFolioCoreAI27/**' \
    --glob '!**/.build/**' \
    2>/dev/null); then
    echo "stable OS 26 source imports or uses Core AI" >&2
    echo "$matches" >&2
    exit 1
  fi
fi

echo "stable imports: pass"
