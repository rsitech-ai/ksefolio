#!/usr/bin/env bash
# Run cargo-deny against server/ (design §26 supply-chain slice).
#
# Local engineering tool — not a required CI check yet. If cargo-deny is not
# installed, prints a WARN + install hint and exits 0 so contributor scripts
# stay non-blocking.
#
# Usage:
#   ./scripts/cargo-deny-check.sh
#   ./scripts/cargo-deny-check.sh advisories licenses
#
# Config: server/deny.toml
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_DIR="$ROOT/server"

if ! command -v cargo-deny >/dev/null 2>&1 && ! cargo deny --version >/dev/null 2>&1; then
  echo "WARN: cargo-deny not installed; skipping dependency policy check." >&2
  echo "  install: cargo install --locked cargo-deny" >&2
  echo "  docs:    https://embarkstudios.github.io/cargo-deny/" >&2
  exit 0
fi

cd "$SERVER_DIR"
if [[ $# -gt 0 ]]; then
  exec cargo deny check "$@"
fi
exec cargo deny check
