#!/usr/bin/env bash
# Stable Xcode 26 isolation gate (Plan 06 Task 1).
# Guarantees project.yml / Apps / Packages (except KSeFolioCoreAI27) never
# reference Core AI or the optional CoreAI27 project fragment.
#
# Always-runnable: the rg check is sufficient for CI/local. Optional XcodeGen
# and xcodebuild steps run only when tools / XCODE_26_PATH are available.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

if ! command -v rg >/dev/null 2>&1; then
  echo "rg (ripgrep) is required for Core AI isolation checks" >&2
  exit 1
fi

# Fail if stable surfaces mention the isolated package, fragment, or CoreAI import.
if matches=$(rg -n 'KSeFolioCoreAI27|project-coreai27|import CoreAI' \
  project.yml Apps Packages \
  --glob '!Packages/KSeFolioCoreAI27/**' \
  --glob '!**/.build/**' \
  2>/dev/null); then
  echo "stable OS 26 surface references Core AI / KSeFolioCoreAI27:" >&2
  echo "$matches" >&2
  exit 1
fi

if rg -n 'KSeFolioCoreAI27|project-coreai27|import CoreAI' project.yml; then
  echo "stable project.yml must not reference Core AI 27" >&2
  exit 1
fi

echo "coreai27 isolation: rg ok (stable project.yml / Apps / Packages)"

if command -v xcodegen >/dev/null 2>&1; then
  gen_dir="${TMPDIR:-/tmp}/ksefolio-stable-isolation-$$"
  mkdir -p "$gen_dir"
  cleanup() { rm -rf "$gen_dir"; }
  trap cleanup EXIT
  xcodegen generate --spec project.yml --project "$gen_dir"
  if rg -n 'KSeFolioCoreAI27|import CoreAI|project-coreai27' "$gen_dir" \
    --glob '*.pbxproj' --glob '*.xcscheme'; then
    echo "generated stable project references Core AI" >&2
    exit 1
  fi
  echo "coreai27 isolation: xcodegen stable project ok"

  if [[ -n "${XCODE_26_PATH:-}" ]]; then
    if [[ ! -d "$XCODE_26_PATH/Contents/Developer" ]]; then
      echo "XCODE_26_PATH is not a valid Xcode app bundle: $XCODE_26_PATH" >&2
      exit 1
    fi
    DEVELOPER_DIR="$XCODE_26_PATH/Contents/Developer" \
      xcodebuild -project "$gen_dir/KSeFolio.xcodeproj" -scheme KSeFolioiOS \
      -showBuildSettings >/dev/null
    echo "coreai27 isolation: stable xcodebuild showBuildSettings ok"
  else
    echo "coreai27 isolation: skip xcodebuild (set XCODE_26_PATH to enable)"
  fi
else
  echo "coreai27 isolation: skip xcodegen (not installed)"
fi

echo "coreai27 isolation: pass"
