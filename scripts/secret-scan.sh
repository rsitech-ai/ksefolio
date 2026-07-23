#!/usr/bin/env bash
# Scan the working tree for likely secrets (design §26 hygiene).
#
# Patterns: PEM private keys, AWS access key IDs, Apple .p8 / PKCS#8 material,
# connection strings that embed non-placeholder passwords.
#
# Exit 1 on any hit. Excludes .git, target, .build, Generated, fuzz corpus,
# and this script (pattern examples would self-match).
#
# Usage:
#   ./scripts/secret-scan.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v rg >/dev/null 2>&1; then
  echo "ERROR: ripgrep (rg) is required for secret-scan." >&2
  echo "  install: brew install ripgrep" >&2
  exit 1
fi

EXCLUDES=(
  --glob '!.git/**'
  --glob '!**/target/**'
  --glob '!**/.build/**'
  --glob '!**/Generated/**'
  --glob '!**/fuzz/corpus/**'
  --glob '!**/fuzz/artifacts/**'
  --glob '!scripts/secret-scan.sh'
)

# name|regex — placeholder passwords (ksefolio, password, …, <token>) are ignored
# via negative lookahead so local docs/compose examples stay clean.
PATTERNS=(
  'pem-private-key|-----BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----'
  'aws-access-key-id|AKIA[0-9A-Z]{16}'
  'connstr-password|(?i)(postgres(ql)?|mysql|mongodb(\+srv)?|redis|amqp|mssql)://[^/\s:]+:(?!(?:ksefolio|development-only-password|password|pass|p|\.{2,3}|…|PASS(?:WORD)?|<[^>]+>)@)[^@\s]+@'
  'jdbc-password|(?i)jdbc:[a-z0-9]+:[^;\s]*[Pp]assword=(?!(?:ksefolio|development-only-password|password|pass|changeme)[;\s"'\''])'
)

hits=0
tmpdir=
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

for entry in "${PATTERNS[@]}"; do
  name="${entry%%|*}"
  pattern="${entry#*|}"
  out="$tmpdir/$name.txt"
  if rg -n --hidden --no-messages -P -e "$pattern" "${EXCLUDES[@]}" . >"$out" 2>/dev/null; then
    :
  fi
  if [[ -s "$out" ]]; then
    echo "SECRET-SCAN HIT [$name]:" >&2
    cat "$out" >&2
    echo >&2
    hits=$((hits + 1))
  fi
done

if [[ "$hits" -gt 0 ]]; then
  echo "secret-scan: $hits pattern group(s) matched. Remove secrets or adjust fixtures." >&2
  exit 1
fi

echo "secret-scan: clean"
