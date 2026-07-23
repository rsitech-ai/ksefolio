#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if command -v rg >/dev/null; then
  if rg -n '\b(f32|f64)\b' \
    "$root/crates/domain" \
    "$root/crates/reconciliation" \
    "$root/crates/bank-import" \
    "$root/crates/invoice-parser"; then
    echo "binary floating point is forbidden in financial crates" >&2
    exit 1
  fi
else
  if grep -REn '\b(f32|f64)\b' \
    "$root/crates/domain" \
    "$root/crates/reconciliation" \
    "$root/crates/bank-import" \
    "$root/crates/invoice-parser"; then
    echo "binary floating point is forbidden in financial crates" >&2
    exit 1
  fi
fi
echo "financial float policy: ok"
