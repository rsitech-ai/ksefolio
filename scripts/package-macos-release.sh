#!/usr/bin/env bash
# Build the signed KSeFolio macOS archive and ZIP from an exact clean commit.
# This command does not submit to Apple, notarize, staple, or publish anything.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="$ROOT/artifacts/release"

usage() {
  cat <<'EOF'
Build a signed KSeFolio macOS release ZIP from an exact clean Git commit.

Usage: scripts/package-macos-release.sh [--output-dir DIR]

Options:
  --output-dir DIR  Write the xcarchive and ZIP under DIR.
  -h, --help        Show this help.

The command refuses a dirty tree or an existing output path. It does not
notarize, staple, or publish the resulting artifact.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir)
      [[ $# -ge 2 ]] || { echo 'missing value for --output-dir' >&2; exit 2; }
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

for tool in git xcodegen xcodebuild ditto shasum; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "required tool not found: $tool" >&2
    exit 1
  }
done

if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then
  echo 'release build requires a clean Git working tree' >&2
  exit 1
fi

SOURCE_SHA="$(git -C "$ROOT" rev-parse HEAD)"
APPLE_ROOT="$ROOT/clients/apple"
PROJECT="$APPLE_ROOT/KSeFolio.xcodeproj"
VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)"/\1/p' "$APPLE_ROOT/project.yml" | head -n 1)"
[[ -n "$VERSION" ]] || { echo 'MARKETING_VERSION not found in project.yml' >&2; exit 1; }

ARCHIVE="$OUTPUT_DIR/KSeFolio-$VERSION.xcarchive"
ZIP="$OUTPUT_DIR/KSeFolio-$VERSION-macOS.zip"
[[ ! -e "$ARCHIVE" ]] || { echo "output already exists: $ARCHIVE" >&2; exit 1; }
[[ ! -e "$ZIP" ]] || { echo "output already exists: $ZIP" >&2; exit 1; }

mkdir -p "$OUTPUT_DIR"
(
  cd "$APPLE_ROOT"
  xcodegen generate --spec project.yml
  xcodebuild \
    -project "$PROJECT" \
    -scheme KSeFoliomacOS \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" \
    clean archive
)

APP="$ARCHIVE/Products/Applications/KSeFolio.app"
[[ -d "$APP" ]] || { echo "archived app not found: $APP" >&2; exit 1; }

ditto -c -k --keepParent "$APP" "$ZIP"
DIGEST="$(shasum -a 256 "$ZIP" | awk '{print $1}')"

printf 'source_sha=%s\n' "$SOURCE_SHA"
printf 'archive=%s\n' "$ARCHIVE"
printf 'zip=%s\n' "$ZIP"
printf 'sha256=%s\n' "$DIGEST"
printf 'notarized=no\n'
