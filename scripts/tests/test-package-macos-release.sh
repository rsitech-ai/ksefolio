#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/scripts/package-macos-release.sh"

help="$($SCRIPT --help)"
grep -Fq 'Build a signed KSeFolio macOS release ZIP from an exact clean Git commit.' <<<"$help"
grep -Fq -- '--output-dir DIR' <<<"$help"

set +e
error="$($SCRIPT --not-a-real-option 2>&1)"
status=$?
set -e
[[ $status -eq 2 ]]
grep -Fq 'unknown argument: --not-a-real-option' <<<"$error"

echo 'package-macos-release CLI tests: pass'
