#!/usr/bin/env bash
# Engineering chaos smoke stub against community Compose.
# NOT Gate E chaos evidence, NOT a contractual SLO, NOT a CI gate.
#
# Flow: check /health/ready → restart (or SIGTERM) the API container →
# wait until ready again → print elapsed recovery time. Optional worker restart.
#
# Usage (Compose stack must already be up):
#   ./scripts/chaos-smoke.sh
#   ./scripts/chaos-smoke.sh --kill-term
#   ./scripts/chaos-smoke.sh --with-worker
#   ./scripts/chaos-smoke.sh --base-url http://127.0.0.1:8080 --timeout-secs 120
#
# Env:
#   KSEFOLIO_BASE_URL          (default http://127.0.0.1:8080)
#   KSEFOLIO_COMPOSE_DIR       (default <repo>/deploy/compose)
#   KSEFOLIO_CHAOS_TIMEOUT_SECS (default 120)
#
# Exit: 0 = recovery observed (local smoke only); 1 = infra/usage failure
# (Docker daemon down, Compose project missing, ready never returns).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE_URL="${KSEFOLIO_BASE_URL:-http://127.0.0.1:8080}"
COMPOSE_DIR="${KSEFOLIO_COMPOSE_DIR:-$ROOT/deploy/compose}"
TIMEOUT_SECS="${KSEFOLIO_CHAOS_TIMEOUT_SECS:-120}"
KILL_TERM=0
WITH_WORKER=0
API_SERVICE="ksefolio-api"
WORKER_SERVICE="ksefolio-worker"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url) BASE_URL="$2"; shift 2 ;;
    --compose-dir) COMPOSE_DIR="$2"; shift 2 ;;
    --timeout-secs) TIMEOUT_SECS="$2"; shift 2 ;;
    --kill-term) KILL_TERM=1; shift ;;
    --with-worker) WITH_WORKER=1; shift ;;
    -h|--help)
      sed -n '2,24p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 1
      ;;
  esac
done

BASE_URL="${BASE_URL%/}"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: $1 not found on PATH" >&2
    exit 1
  fi
}

need curl
need docker

if [[ ! -f "$COMPOSE_DIR/compose.yaml" ]]; then
  echo "error: compose file not found: $COMPOSE_DIR/compose.yaml" >&2
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "error: Docker daemon not reachable (is Docker Desktop / dockerd running?)" >&2
  exit 1
fi

compose() {
  # Prefer project-directory so .env from community Compose is picked up.
  docker compose --project-directory "$COMPOSE_DIR" -f "$COMPOSE_DIR/compose.yaml" "$@"
}

ready_ok() {
  curl -fsS --max-time 3 "$BASE_URL/health/ready" >/dev/null 2>&1
}

wait_ready() {
  local label="$1"
  local deadline=$((SECONDS + TIMEOUT_SECS))
  while (( SECONDS < deadline )); do
    if ready_ok; then
      return 0
    fi
    sleep 1
  done
  echo "error: $label — /health/ready not ready within ${TIMEOUT_SECS}s ($BASE_URL)" >&2
  return 1
}

container_id() {
  local service="$1"
  local cid
  cid="$(compose ps -q "$service" 2>/dev/null | head -n1 || true)"
  if [[ -z "$cid" ]]; then
    echo "error: no running container for Compose service '$service' in $COMPOSE_DIR" >&2
    echo "hint: (cd deploy/compose && docker compose up -d)" >&2
    exit 1
  fi
  printf '%s\n' "$cid"
}

echo "KSeFolio engineering chaos smoke stub (non-CI, non-contractual)"
echo "  baseUrl=$BASE_URL  composeDir=$COMPOSE_DIR  timeoutSecs=$TIMEOUT_SECS"
echo "  mode=$([ "$KILL_TERM" -eq 1 ] && echo kill-term || echo restart)  withWorker=$WITH_WORKER"
echo "  this run does NOT claim SLO pass or Gate E chaos completion"

echo "==> preflight: Docker + Compose project"
compose ps >/dev/null

echo "==> preflight: /health/ready"
wait_ready "initial ready check"

API_CID="$(container_id "$API_SERVICE")"
echo "==> disrupt api ($API_SERVICE id=${API_CID:0:12})"
START_SECS=$SECONDS
if [[ "$KILL_TERM" -eq 1 ]]; then
  # Compose restart policy should bring the container back; we only send TERM.
  docker kill --signal=TERM "$API_CID" >/dev/null
else
  compose restart "$API_SERVICE" >/dev/null
fi

if [[ "$WITH_WORKER" -eq 1 ]]; then
  WORKER_CID="$(container_id "$WORKER_SERVICE")"
  echo "==> disrupt worker ($WORKER_SERVICE id=${WORKER_CID:0:12})"
  if [[ "$KILL_TERM" -eq 1 ]]; then
    docker kill --signal=TERM "$WORKER_CID" >/dev/null
  else
    compose restart "$WORKER_SERVICE" >/dev/null
  fi
fi

echo "==> wait: /health/ready after disrupt"
wait_ready "post-disrupt recovery"
ELAPSED=$((SECONDS - START_SECS))

echo
echo "chaos_smoke_ok=1"
echo "  api_recovery_secs=$ELAPSED"
echo "  note=local Compose restart/TERM smoke only; not an SLO / Gate E claim"
echo "Done. Related: docs/operations/runbook.md § Engineering chaos smoke stub"
echo "claim: none (Gate E load/chaos still open)"
