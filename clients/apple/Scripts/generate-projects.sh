#!/bin/sh
# Regenerates KSeFolio.xcodeproj from project.yml. The .xcodeproj is not committed.
# Never uses project-coreai27.yml (Plan 06 isolation — Core AI is opt-in only).
set -eu
cd "$(dirname "$0")/.."
xcodegen generate --spec project.yml
echo "Generated $(pwd)/KSeFolio.xcodeproj"
