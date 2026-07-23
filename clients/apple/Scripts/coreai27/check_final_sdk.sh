#!/usr/bin/env bash
# Final Xcode 27 / Core AI production gate (Plan 06 Task 1).
# Honest: exits non-zero until final (non-beta) Xcode 27 is installed and
# XCODE_27_PATH points at it. Success is not permission to ship Core AI —
# isolation, parity, and release-decision gates still apply.
set -euo pipefail

if [[ -z "${XCODE_27_PATH:-}" ]]; then
  echo "Core AI production gate requires final Xcode 27." >&2
  echo "Set XCODE_27_PATH to the final Xcode 27.app bundle (not beta / RC)." >&2
  echo "Blocked: final Xcode 27 / iOS 27 / macOS 27 SDKs are not available." >&2
  exit 1
fi

if [[ ! -d "$XCODE_27_PATH/Contents/Developer" ]]; then
  echo "XCODE_27_PATH is not a valid Xcode app bundle: $XCODE_27_PATH" >&2
  exit 1
fi

version=$(DEVELOPER_DIR="$XCODE_27_PATH/Contents/Developer" xcodebuild -version)
echo "$version"
if ! echo "$version" | grep -Fq 'Xcode 27.'; then
  echo "Core AI production gate requires Xcode 27.x; got:" >&2
  echo "$version" >&2
  exit 1
fi
if echo "$version" | grep -Eiq 'beta|release candidate|\brc\b'; then
  echo "Core AI production gate requires final Xcode (not beta/RC)" >&2
  exit 1
fi

iphone_sdk=$(DEVELOPER_DIR="$XCODE_27_PATH/Contents/Developer" xcrun --sdk iphoneos --show-sdk-version)
if ! echo "$iphone_sdk" | grep -Eq '^27\.'; then
  echo "Core AI production gate requires iPhoneOS SDK 27.x; got: $iphone_sdk" >&2
  exit 1
fi

DEVELOPER_DIR="$XCODE_27_PATH/Contents/Developer" \
  swift -e 'import CoreAI; print(AIModel.deviceArchitectureName)'
echo "final-sdk gate: ok"
