#!/usr/bin/env bash
# Engineering OIDC smoke against community Compose Keycloak (--profile oidc).
# NOT live IdP UX e2e, NOT Apple PKCE proof, NOT a CI gate.
#
# Default path (stock ksefolio realm): issuer reachable → OIDC discovery → JWKS.
# Optional token grants only when explicitly requested AND the realm enables them
# (stock import has serviceAccountsEnabled=false and directAccessGrantsEnabled=false
# on both clients — Authorization Code + PKCE is the documented path).
#
# Usage (Keycloak must already be up):
#   docker compose --profile oidc up -d   # from deploy/compose
#   ./scripts/oidc-smoke.sh
#   ./scripts/oidc-smoke.sh --issuer http://127.0.0.1:8081/realms/ksefolio
#   ./scripts/oidc-smoke.sh --with-token-client-credentials
#   ./scripts/oidc-smoke.sh --with-token-password
#
# Env:
#   KSEFOLIO_OIDC_ISSUER / KSEFOLIO_OIDC_SMOKE_ISSUER
#     (default http://127.0.0.1:8081/realms/ksefolio)
#   KSEFOLIO_OIDC_CLIENT_ID          (default ksefolio-server for CC; ksefolio-native for ROPC)
#   KSEFOLIO_OIDC_CLIENT_SECRET      (required for --with-token-client-credentials)
#   KSEFOLIO_OIDC_SMOKE_USERNAME     (default demo — realm test user)
#   KSEFOLIO_OIDC_SMOKE_PASSWORD     (required for --with-token-password; never commit)
#
# Exit: 0 = discovery+JWKS ok (and optional token ok if requested);
#       1 = Keycloak down / discovery/JWKS/token failure / usage error.
set -euo pipefail

ISSUER="${KSEFOLIO_OIDC_SMOKE_ISSUER:-${KSEFOLIO_OIDC_ISSUER:-http://127.0.0.1:8081/realms/ksefolio}}"
CLIENT_ID="${KSEFOLIO_OIDC_CLIENT_ID:-}"
CLIENT_SECRET="${KSEFOLIO_OIDC_CLIENT_SECRET:-}"
SMOKE_USER="${KSEFOLIO_OIDC_SMOKE_USERNAME:-demo}"
SMOKE_PASS="${KSEFOLIO_OIDC_SMOKE_PASSWORD:-}"
WITH_CC=0
WITH_ROPC=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --issuer) ISSUER="$2"; shift 2 ;;
    --with-token-client-credentials) WITH_CC=1; shift ;;
    --with-token-password) WITH_ROPC=1; shift ;;
    -h|--help)
      sed -n '2,28p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 1
      ;;
  esac
done

ISSUER="${ISSUER%/}"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: $1 not found on PATH" >&2
    exit 1
  fi
}

need curl
need python3

# No redirect following (matches server OIDC SSRF guard).
curl_get() {
  local url="$1"
  local out
  if ! out="$(curl -fsS --max-redirs 0 --max-time 10 "$url" 2>&1)"; then
    echo "error: GET failed for $url" >&2
    echo "$out" >&2
    echo "hint: is Keycloak up? (cd deploy/compose && docker compose --profile oidc up -d)" >&2
    echo "hint: stock issuer is http://127.0.0.1:8081/realms/ksefolio" >&2
    return 1
  fi
  printf '%s' "$out"
}

json_get() {
  local json="$1"
  local expr="$2"
  python3 -c "import json,sys; d=json.loads(sys.argv[1]); print($expr)" "$json"
}

post_token() {
  # Args after endpoint are curl -d / --data-urlencode fragments.
  local endpoint="$1"
  shift
  local body
  body="$(mktemp)"
  # ponytail: token body lands in a temp file and is deleted; never echoed.
  local code
  code="$(curl -sS --max-redirs 0 --max-time 10 \
    -o "$body" \
    -w '%{http_code}' \
    -X POST "$endpoint" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    "$@" || true)"
  if [[ "$code" != "200" ]]; then
    echo "error: token request HTTP $code" >&2
    python3 -c "import json,sys
try:
  d=json.load(open(sys.argv[1]))
  print('  error=', d.get('error'), ' desc=', (d.get('error_description') or '')[:200], sep='')
except Exception as e:
  print('  body_parse_failed=', e, sep='')
" "$body" >&2 || true
    rm -f "$body"
    return 1
  fi
  local has
  has="$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(1 if d.get('access_token') else 0)" "$body")"
  rm -f "$body"
  if [[ "$has" != "1" ]]; then
    echo "error: token response missing access_token" >&2
    return 1
  fi
  return 0
}

echo "KSeFolio engineering OIDC smoke (non-CI; not live IdP UX e2e)"
echo "  issuer=$ISSUER"
echo "  tokenCC=$WITH_CC  tokenROPC=$WITH_ROPC"
echo "  this run does NOT claim live Keycloak Apple/PKCE e2e"

DISCOVERY_URL="${ISSUER}/.well-known/openid-configuration"
echo "==> discovery: $DISCOVERY_URL"
DISCOVERY="$(curl_get "$DISCOVERY_URL")" || exit 1

DISC_ISSUER="$(json_get "$DISCOVERY" "d.get('issuer','')")"
JWKS_URI="$(json_get "$DISCOVERY" "d.get('jwks_uri','')")"
TOKEN_EP="$(json_get "$DISCOVERY" "d.get('token_endpoint','')")"
AUTH_EP="$(json_get "$DISCOVERY" "d.get('authorization_endpoint','')")"

if [[ -z "$DISC_ISSUER" || -z "$JWKS_URI" || -z "$TOKEN_EP" || -z "$AUTH_EP" ]]; then
  echo "error: discovery missing issuer/jwks_uri/token_endpoint/authorization_endpoint" >&2
  exit 1
fi

echo "  discovery_issuer=$DISC_ISSUER"
echo "  jwks_uri=$JWKS_URI"
echo "  token_endpoint=$TOKEN_EP"
echo "  authorization_endpoint=$AUTH_EP"

echo "==> jwks: $JWKS_URI"
JWKS="$(curl_get "$JWKS_URI")" || exit 1
KEY_COUNT="$(json_get "$JWKS" "len(d.get('keys') or [])")"
if [[ "$KEY_COUNT" -lt 1 ]]; then
  echo "error: JWKS has no keys" >&2
  exit 1
fi
echo "  jwks_keys=$KEY_COUNT"

TOKEN_STATUS="skipped"
TOKEN_NOTE="stock realm uses Authorization Code+PKCE only (no service account / no direct grants)"

if [[ "$WITH_CC" -eq 1 ]]; then
  CID="${CLIENT_ID:-ksefolio-server}"
  if [[ -z "$CLIENT_SECRET" ]]; then
    echo "error: --with-token-client-credentials needs KSEFOLIO_OIDC_CLIENT_SECRET" >&2
    echo "hint: stock realm has serviceAccountsEnabled=false — CC will fail until enabled" >&2
    exit 1
  fi
  echo "==> token: client_credentials (client_id=$CID)"
  if ! post_token "$TOKEN_EP" \
    --data-urlencode "grant_type=client_credentials" \
    --data-urlencode "client_id=${CID}" \
    --data-urlencode "client_secret=${CLIENT_SECRET}"; then
    echo "hint: enable serviceAccountsEnabled on the confidential client, or omit --with-token-client-credentials" >&2
    exit 1
  fi
  TOKEN_STATUS="client_credentials_ok"
  TOKEN_NOTE="access_token received (body redacted)"
fi

if [[ "$WITH_ROPC" -eq 1 ]]; then
  CID="${CLIENT_ID:-ksefolio-native}"
  if [[ -z "$SMOKE_PASS" ]]; then
    echo "error: --with-token-password needs KSEFOLIO_OIDC_SMOKE_PASSWORD" >&2
    echo "hint: stock realm demo user exists but directAccessGrantsEnabled=false — ROPC will fail until enabled" >&2
    exit 1
  fi
  echo "==> token: resource-owner password (client_id=$CID user=$SMOKE_USER)"
  if ! post_token "$TOKEN_EP" \
    --data-urlencode "grant_type=password" \
    --data-urlencode "client_id=${CID}" \
    --data-urlencode "username=${SMOKE_USER}" \
    --data-urlencode "password=${SMOKE_PASS}"; then
    echo "hint: enable directAccessGrantsEnabled on a client, or omit --with-token-password" >&2
    exit 1
  fi
  TOKEN_STATUS="password_grant_ok"
  TOKEN_NOTE="access_token received (body redacted)"
fi

echo
echo "oidc_smoke_ok=1"
echo "  issuer=$DISC_ISSUER"
echo "  jwks_keys=$KEY_COUNT"
echo "  token=$TOKEN_STATUS"
echo "  note=$TOKEN_NOTE"
echo "Done. Related: docs/operations/community-compose.md § Optional Keycloak"
echo "claim: none (live IdP UX e2e still open; evidence docs/evidence/oidc-smoke.md)"
