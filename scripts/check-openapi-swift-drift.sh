#!/usr/bin/env bash
# Local gate: committed Swift OpenAPI Types/Client must match regenerate-from-contract.
#
# Regenerates into a temp dir with the pinned CLI (scripts/generate-swift-openapi.sh
# inputs) and fails on a Types.swift / Client.swift diff. GENERATED.md is provenance
# only (timestamp) and is not compared.
#
# Not a required PR CI check. Full façade swap still open.
#
# Usage (repo root; needs Swift + once-resolved KSeFOpenAPITool/.build):
#   ./scripts/check-openapi-swift-drift.sh
#
# Refresh committed output after an intentional contract change:
#   ./scripts/generate-swift-openapi.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTRACT="${ROOT}/contracts/public-api.openapi.yaml"
KIT_OPENAPI="${ROOT}/clients/apple/Packages/KSeFKit/OpenAPI"
CONFIG="${KIT_OPENAPI}/openapi-generator-config.yaml"
STAGED="${KIT_OPENAPI}/openapi.yaml"
COMMITTED="${KIT_OPENAPI}/Generated"
TOOL_PKG="${ROOT}/clients/apple/Packages/KSeFOpenAPITool"
GENERATOR_VERSION="1.13.0"
GENERATOR_CHECKOUT="${TOOL_PKG}/.build/checkouts/swift-openapi-generator"

sha256() {
  shasum -a 256 "$1" | awk '{print $1}'
}

LEGACY_NULLABLE_PATTERN='nullable[[:space:]]*:'

verify_nullable_guard() {
  local fixture
  for fixture in \
    'nullable: true' \
    'revokedAt: { type: string, nullable: true }'; do
    if ! printf '%s\n' "${fixture}" | rg -q "${LEGACY_NULLABLE_PATTERN}"; then
      echo "check-openapi-swift-drift: ERROR nullable guard rejected its fixture" >&2
      exit 1
    fi
  done
  if printf '%s\n' 'revokedAt: { type: [string, "null"] }' \
    | rg -q "${LEGACY_NULLABLE_PATTERN}"; then
    echo "check-openapi-swift-drift: ERROR nullable guard matched valid OpenAPI 3.1" >&2
    exit 1
  fi
}

verify_nullable_guard

for path in "${CONTRACT}" "${CONFIG}" "${STAGED}" \
  "${COMMITTED}/Types.swift" "${COMMITTED}/Client.swift"; do
  if [[ ! -f "${path}" ]]; then
    echo "check-openapi-swift-drift: ERROR missing ${path}" >&2
    exit 1
  fi
done

contract_sha="$(sha256 "${CONTRACT}")"
staged_sha="$(sha256 "${STAGED}")"
if [[ "${contract_sha}" != "${staged_sha}" ]]; then
  echo "check-openapi-swift-drift: FAILED staged openapi.yaml ≠ contract" >&2
  echo "  contract: ${contract_sha}" >&2
  echo "  staged:   ${staged_sha}" >&2
  echo "  → run ./scripts/generate-swift-openapi.sh" >&2
  exit 1
fi

legacy_nullable="$(rg -n "${LEGACY_NULLABLE_PATTERN}" "${CONTRACT}" || true)"
if [[ -n "${legacy_nullable}" ]]; then
  echo "check-openapi-swift-drift: FAILED OpenAPI 3.1 contract uses legacy nullable" >&2
  echo "${legacy_nullable}" >&2
  echo '  → use JSON Schema null types, for example type: [string, "null"]' >&2
  exit 1
fi

if [[ ! -d "${GENERATOR_CHECKOUT}" ]]; then
  echo "check-openapi-swift-drift: ERROR missing generator checkout at" >&2
  echo "  ${GENERATOR_CHECKOUT}" >&2
  echo "  → run ./scripts/generate-swift-openapi.sh once (network) to populate SPM cache" >&2
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/ksef-openapi-swift-drift.XXXXXX")"
cleanup() { rm -rf "${TMP}"; }
trap cleanup EXIT

echo "check-openapi-swift-drift: regenerating with swift-openapi-generator@${GENERATOR_VERSION}…"
# Same inputs as generate-swift-openapi.sh; write only to TMP (no working-tree writes).
if ! swift run \
  --package-path "${GENERATOR_CHECKOUT}" \
  --scratch-path "${TOOL_PKG}/.build/generator-cli" \
  swift-openapi-generator generate \
  --config "${CONFIG}" \
  --output-directory "${TMP}" \
  "${CONTRACT}" \
  >"${TMP}/generate.log" 2>&1; then
  echo "check-openapi-swift-drift: ERROR generator failed:" >&2
  cat "${TMP}/generate.log" >&2
  exit 1
fi
if rg -n 'warning:' "${TMP}/generate.log" >&2; then
  echo "check-openapi-swift-drift: FAILED generator emitted warnings" >&2
  exit 1
fi

failed=0
for name in Types.swift Client.swift; do
  if ! diff -u "${COMMITTED}/${name}" "${TMP}/${name}" >/dev/null; then
    echo "check-openapi-swift-drift: FAILED ${name} differs from regenerate" >&2
    diff -u "${COMMITTED}/${name}" "${TMP}/${name}" | head -n 80 >&2 || true
    failed=1
  fi
done

if [[ "${failed}" -ne 0 ]]; then
  echo "  contract sha256: ${contract_sha}" >&2
  echo "  → run ./scripts/generate-swift-openapi.sh and commit OpenAPI/Generated" >&2
  exit 1
fi

echo "check-openapi-swift-drift: ok (contract=${contract_sha:0:12}… Types+Client match regenerate)"
