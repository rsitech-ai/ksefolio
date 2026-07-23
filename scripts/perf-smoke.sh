#!/usr/bin/env bash
# Engineering performance / load smoke for local/dev API (design: backend §23
# service targets; Apple clients §32 is separate). NOT a contractual SLO, NOT a
# CI gate, NOT Gate E load-test or chaos evidence.
#
# Always runs concurrent GET /health/ready (auth-free) and reports
# p50/p95/fail count. With a token, also times sequential GET
# /v1/invoices?limit=100 and GET /v1/dashboard against the §23 engineering
# p95 target (300 ms). Optional SQL seed when DATABASE_URL + org id are set.
#
# Usage (API must already be up — Compose or local binary):
#   ./scripts/perf-smoke.sh
#   ./scripts/perf-smoke.sh --concurrency 16 --requests 64
#   KSEFOLIO_ACCESS_TOKEN=... ./scripts/perf-smoke.sh
#   ./scripts/perf-smoke.sh --base-url http://127.0.0.1:8080 --token "$TOKEN"
#   ./scripts/perf-smoke.sh --enrollment-token "$ENROLL" --seed 200 --org "$ORG_ID"
#
# Env:
#   KSEFOLIO_BASE_URL / KSEFOLIO_ACCESS_TOKEN / KSEFOLIO_ORGANIZATION_ID
#   KSEFOLIO_DATABASE_URL (for --seed)
#   KSEFOLIO_PERF_REQUESTS (default 32)  KSEFOLIO_PERF_CONCURRENCY (default 8)
#   KSEFOLIO_PERF_WARMUP (default 2)     KSEFOLIO_PERF_TARGET_P95_MS (default 300)
#
# Exit: 0 = harness completed (even if over target / some HTTP fails on load
# phase); 1 = usage/infra failure (API down, bad args, auth rejected when token
# was supplied). Target misses print WARN only — do not wire into required CI.
set -euo pipefail

BASE_URL="${KSEFOLIO_BASE_URL:-http://127.0.0.1:8080}"
TOKEN="${KSEFOLIO_ACCESS_TOKEN:-}"
ENROLLMENT_TOKEN=""
ORG_ID="${KSEFOLIO_ORGANIZATION_ID:-}"
DATABASE_URL="${KSEFOLIO_DATABASE_URL:-${DATABASE_URL:-}}"
SEED_N=0
REQUESTS="${KSEFOLIO_PERF_REQUESTS:-32}"
CONCURRENCY="${KSEFOLIO_PERF_CONCURRENCY:-8}"
WARMUP="${KSEFOLIO_PERF_WARMUP:-2}"
TARGET_P95_MS="${KSEFOLIO_PERF_TARGET_P95_MS:-300}"
RUN_AUTH=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url) BASE_URL="$2"; shift 2 ;;
    --token) TOKEN="$2"; shift 2 ;;
    --enrollment-token) ENROLLMENT_TOKEN="$2"; shift 2 ;;
    --org) ORG_ID="$2"; shift 2 ;;
    --seed) SEED_N="$2"; shift 2 ;;
    --requests) REQUESTS="$2"; shift 2 ;;
    --concurrency) CONCURRENCY="$2"; shift 2 ;;
    --warmup) WARMUP="$2"; shift 2 ;;
    --target-p95-ms) TARGET_P95_MS="$2"; shift 2 ;;
    --database-url) DATABASE_URL="$2"; shift 2 ;;
    -h|--help)
      sed -n "2,32p" "$0"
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
need python3

echo "KSeFolio engineering perf/load smoke (non-CI, non-contractual)"
echo "  baseUrl=$BASE_URL  requests=$REQUESTS  concurrency=$CONCURRENCY  warmup=$WARMUP"
echo "  design: backend §23 API p95 < ${TARGET_P95_MS}ms at reference workload (engineering target only)"
echo "  this run does NOT claim SLO pass, Gate E load-test, or chaos completion"

if ! curl -fsS --max-time 5 "$BASE_URL/health/live" >/dev/null; then
  echo "error: API not reachable at $BASE_URL/health/live" >&2
  echo "  start Compose (docs/operations/community-compose.md) or point --base-url at a running instance" >&2
  exit 1
fi

# --- Auth-free concurrent load: GET /health/ready ---
echo
python3 - "$BASE_URL" "/health/ready" "$REQUESTS" "$CONCURRENCY" "$WARMUP" <<'PY'
import json, statistics, sys, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

base, path, n, concurrency, warmup = sys.argv[1:6]
n, concurrency, warmup = int(n), int(concurrency), int(warmup)
concurrency = max(1, concurrency)
url = base.rstrip("/") + path


def one():
    t0 = time.perf_counter()
    code = 0
    err = ""
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            code = resp.getcode()
            resp.read(256)
    except urllib.error.HTTPError as e:
        code = e.code
        err = str(e)
    except Exception as e:  # noqa: BLE001 — smoke: count any transport failure
        code = 0
        err = str(e)
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return elapsed_ms, code, err


for _ in range(warmup):
    one()

ok_ms = []
fails = 0
fail_codes = {}
with ThreadPoolExecutor(max_workers=concurrency) as pool:
    futures = [pool.submit(one) for _ in range(n)]
    for fut in as_completed(futures):
        ms, code, _err = fut.result()
        if code == 200:
            ok_ms.append(ms)
        else:
            fails += 1
            fail_codes[code] = fail_codes.get(code, 0) + 1

ok_ms.sort()


def pct(samples, p):
    if not samples:
        return None
    k = max(1, int(round(p * len(samples))))
    return samples[min(k, len(samples)) - 1]


p50 = pct(ok_ms, 0.50)
p95 = pct(ok_ms, 0.95)
mean = statistics.fmean(ok_ms) if ok_ms else None

print("health_ready_load")
print(f"  path={path}  n={n}  concurrency={concurrency}  warmup={warmup}")
if ok_ms:
    print(
        f"  p50={p50:.1f}ms  p95={p95:.1f}ms  mean={mean:.1f}ms"
        f"  min={ok_ms[0]:.1f}ms  max={ok_ms[-1]:.1f}ms"
    )
else:
    print("  p50=n/a  p95=n/a  mean=n/a  (no successful samples)")
print(f"  ok={len(ok_ms)}  fails={fails}  failCodes={fail_codes or '{}'}")
print("  note=local load smoke only; not an SLO / Gate E claim")
print(
    json.dumps(
        {
            "label": "health_ready_load",
            "path": path,
            "n": n,
            "concurrency": concurrency,
            "ok": len(ok_ms),
            "fails": fails,
            "failCodes": {str(k): v for k, v in fail_codes.items()},
            "p50Ms": None if p50 is None else round(p50, 2),
            "p95Ms": None if p95 is None else round(p95, 2),
            "meanMs": None if mean is None else round(mean, 2),
            "sloClaim": False,
        }
    )
)
PY

if [[ -n "$ENROLLMENT_TOKEN" ]]; then
  echo
  echo "exchanging enrollment token for access token..."
  TOKEN="$(
    python3 - "$BASE_URL" "$ENROLLMENT_TOKEN" <<'PY'
import json, sys, urllib.request
base, enroll = sys.argv[1], sys.argv[2]
req = urllib.request.Request(
    base.rstrip("/") + "/v1/auth/token",
    data=json.dumps({
        "grantType": "enrollment_token",
        "enrollmentToken": enroll,
        "platform": "macos",
    }).encode(),
    headers={"Content-Type": "application/json"},
    method="POST",
)
with urllib.request.urlopen(req, timeout=30) as resp:
    body = json.load(resp)
print(body.get("accessToken") or "")
PY
  )"
  if [[ -z "$TOKEN" ]]; then
    echo "error: enrollment token exchange failed" >&2
    exit 1
  fi
fi

if [[ -n "$TOKEN" ]]; then
  RUN_AUTH=1
fi

if [[ "$SEED_N" -gt 0 ]]; then
  if [[ "$RUN_AUTH" -ne 1 ]]; then
    echo "error: --seed requires --token / --enrollment-token (and --org + database url)" >&2
    exit 1
  fi
  if [[ -z "$DATABASE_URL" || -z "$ORG_ID" ]]; then
    echo "error: --seed requires --database-url (or KSEFOLIO_DATABASE_URL) and --org" >&2
    exit 1
  fi
  need psql
  echo
  echo "seeding up to $SEED_N invoices for org $ORG_ID (idempotent ksef_number PERF-SMOKE-*)..."
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL
begin;
select set_config('app.organization_id', '${ORG_ID}', true);
insert into invoices (
  organization_id, direction, counterparty_name, counterparty_nip,
  invoice_number, ksef_number, issue_date, due_date, currency,
  gross_amount, open_amount, payment_state
)
select
  '${ORG_ID}'::uuid,
  case when (g % 2) = 0 then 'receivable' else 'payable' end,
  'Perf Smoke Counterparty ' || g,
  '5250000000',
  'PERF/' || g,
  'PERF-SMOKE-' || g,
  (current_date - ((g % 90)::int)),
  (current_date + ((g % 30)::int)),
  'PLN',
  (100 + (g % 900))::numeric(18,2),
  (100 + (g % 900))::numeric(18,2),
  'unpaid'
from generate_series(1, ${SEED_N}) as g
on conflict (organization_id, ksef_number) do nothing;
commit;
SQL
  echo "seed complete (existing PERF-SMOKE-* rows left untouched on conflict)"
fi

if [[ "$RUN_AUTH" -eq 1 ]]; then
  AUTH_HDR=(-H "Authorization: Bearer $TOKEN")
  ORG_HDR=()
  if [[ -n "$ORG_ID" ]]; then
    ORG_HDR=(-H "X-KSeF-Organization: $ORG_ID")
  fi

  probe="$(curl -sS -o /tmp/ksef-perf-probe.body -w '%{http_code}' \
    "${AUTH_HDR[@]}" "${ORG_HDR[@]}" \
    "$BASE_URL/v1/invoices?limit=100" || true)"
  if [[ "$probe" != "200" ]]; then
    echo "error: GET /v1/invoices?limit=100 returned HTTP $probe" >&2
    head -c 400 /tmp/ksef-perf-probe.body >&2 || true
    echo >&2
    exit 1
  fi

  measure_endpoint() {
    local path="$1"
    local label="$2"
    python3 - "$BASE_URL" "$path" "$TOKEN" "$ORG_ID" "$REQUESTS" "$WARMUP" "$TARGET_P95_MS" "$label" <<'PY'
import json, os, statistics, subprocess, sys, tempfile, time

base, path, token, org, requests_n, warmup, target_ms, label = sys.argv[1:9]
requests_n, warmup, target_ms = int(requests_n), int(warmup), float(target_ms)
url = base.rstrip("/") + path
headers = ["-H", f"Authorization: Bearer {token}"]
if org:
    headers += ["-H", f"X-KSeF-Organization: {org}"]

def one():
    with tempfile.NamedTemporaryFile(delete=False) as body:
        body_path = body.name
    try:
        t0 = time.perf_counter()
        proc = subprocess.run(
            ["curl", "-sS", "-o", body_path, "-w", "%{http_code}", *headers, url],
            check=False,
            capture_output=True,
            text=True,
        )
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        code = (proc.stdout or "").strip()
        if code != "200":
            snippet = ""
            try:
                with open(body_path, "rb") as f:
                    snippet = f.read(200).decode("utf-8", "replace")
            except OSError:
                pass
            raise SystemExit(f"error: {label} HTTP {code}: {snippet}")
        return elapsed_ms
    finally:
        try:
            os.unlink(body_path)
        except OSError:
            pass

for _ in range(warmup):
    one()

samples = [one() for _ in range(requests_n)]
samples.sort()

def pct(p):
    if not samples:
        return 0.0
    k = max(1, int(round(p * len(samples))))
    return samples[min(k, len(samples)) - 1]

p50 = pct(0.50)
p95 = pct(0.95)
mean = statistics.fmean(samples)
ok = p95 <= target_ms
status = "WITHIN_TARGET" if ok else "OVER_TARGET"
print(f"{label}")
print(f"  path={path}  n={requests_n}  warmup={warmup}")
print(f"  p50={p50:.1f}ms  p95={p95:.1f}ms  mean={mean:.1f}ms  min={samples[0]:.1f}ms  max={samples[-1]:.1f}ms")
print(f"  targetP95={target_ms:.0f}ms  result={status}")
if not ok:
    print(f"  WARN: p95 above engineering target (local smoke only; not an SLO failure)")
print(json.dumps({
    "label": label,
    "path": path,
    "n": requests_n,
    "p50Ms": round(p50, 2),
    "p95Ms": round(p95, 2),
    "meanMs": round(mean, 2),
    "targetP95Ms": target_ms,
    "withinTarget": ok,
    "sloClaim": False,
}))
PY
  }

  echo
  measure_endpoint "/v1/invoices?limit=100" "invoices_list"
  echo
  measure_endpoint "/v1/dashboard" "dashboard"
else
  echo
  echo "skipping auth endpoints (set KSEFOLIO_ACCESS_TOKEN / --token or --enrollment-token)"
fi

echo
echo "Done. This harness does not claim production SLO pass, Gate E load-test, or chaos completion."
echo "Related: docs/operations/runbook.md § Engineering performance smoke"
