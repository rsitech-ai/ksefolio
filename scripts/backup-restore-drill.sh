#!/usr/bin/env bash
# PostgreSQL backup -> restore drill for community / local profiles.
#
# Dumps the source database, restores into a disposable ksef_drill database
# (name configurable), records optional checksum / table-count artifacts, then
# runs ksefolio-server doctor when the binary is available, otherwise a small
# SQL smoke check.
#
# RPO / RTO below are engineering targets, not contractual guarantees and
# not Gate D / production-ready evidence by themselves.
#
#   Community target: restore from latest successful dump (operator cadence).
#   Managed-profile design target (aspirational): RPO <= 15m, RTO <= 2h.
#
# Default URL matches deploy/compose host mapping (postgres service published
# on 127.0.0.1:5432). Compose DB name is `ksefolio`, not `ksef_dev`.
#
# Usage:
#   # Start local Compose Postgres only, then drill:
#   (cd deploy/compose && docker compose up -d postgres)
#   ./scripts/backup-restore-drill.sh
#   ./scripts/backup-restore-drill.sh --evidence-dir docs/evidence/artifacts/gate-d-local
#   KSEFOLIO_DATABASE_URL=postgres://u:p@127.0.0.1:5432/ksef_dev \
#     ./scripts/backup-restore-drill.sh
#   ./scripts/backup-restore-drill.sh --source-url ... --drill-db ksef_drill
#
# Requires: pg_dump, pg_restore, psql, python3, shasum|sha256sum;
#           CREATE/DROP DATABASE rights on the admin DB (default: postgres).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Host-side default for community Compose (see deploy/compose/.env.example).
# Inside Compose network the host is `postgres`, not 127.0.0.1.
SOURCE_URL="${KSEFOLIO_DATABASE_URL:-${DATABASE_URL:-postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio}}"
DRILL_DB="${KSEFOLIO_DRILL_DB:-ksef_drill}"
KEEP_DUMP=0
SKIP_DOCTOR=0
EVIDENCE_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-url)
      SOURCE_URL="$2"
      shift 2
      ;;
    --drill-db)
      DRILL_DB="$2"
      shift 2
      ;;
    --evidence-dir)
      EVIDENCE_DIR="$2"
      shift 2
      ;;
    --keep-dump)
      KEEP_DUMP=1
      shift
      ;;
    --skip-doctor)
      SKIP_DOCTOR=1
      shift
      ;;
    -h|--help)
      sed -n '2,30p' "$0"
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

for bin in pg_dump psql pg_restore python3; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "error: $bin not found on PATH" >&2
    exit 1
  fi
done

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    echo "error: need shasum or sha256sum" >&2
    exit 1
  fi
}

# Public schema relation inventory: schema.table\texact_row_count.
# Exact COUNT(*) so before/after parity is meaningful after pg_restore
# (reltuples planner estimates are stale and do not survive restore).
# ponytail: full-table scans — fine for community/local drills; for huge
# production DBs sample key tables or use checksums of dump segments only.
table_inventory() {
  local url="$1"
  psql -v ON_ERROR_STOP=1 -d "$url" -At -F $'\t' <<'SQL'
SELECT n.nspname || '.' || c.relname,
       (
         xpath(
           '/row/c/text()',
           query_to_xml(
             format('SELECT count(*) AS c FROM %I.%I', n.nspname, c.relname),
             false,
             true,
             ''
           )
         )
       )[1]::text::bigint
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public'
   AND c.relkind IN ('r', 'p')
 ORDER BY 1;
SQL
}

SOURCE_DB="$(python3 - "$SOURCE_URL" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
if u.scheme not in ("postgres", "postgresql"):
    raise SystemExit(f"unsupported scheme: {u.scheme}")
print((u.path or "/").lstrip("/") or "postgres")
PY
)"
ADMIN_URL="$(python3 - "$SOURCE_URL" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
print(urllib.parse.urlunparse(u._replace(path="/postgres")))
PY
)"
DRILL_URL="$(python3 - "$SOURCE_URL" "$DRILL_DB" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
print(urllib.parse.urlunparse(u._replace(path="/" + sys.argv[2])))
PY
)"
# Redacted URL for logs / evidence (password stripped).
REDACTED_SOURCE="$(python3 - "$SOURCE_URL" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
if u.password is not None:
    netloc = u.hostname or ""
    if u.username:
        netloc = f"{u.username}:***@{netloc}"
    if u.port:
        netloc = f"{netloc}:{u.port}"
    u = u._replace(netloc=netloc)
print(urllib.parse.urlunparse(u))
PY
)"

if [[ "$SOURCE_DB" == "$DRILL_DB" ]]; then
  echo "error: drill db must differ from source db ($SOURCE_DB)" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ksefolio-backup-drill.XXXXXX")"
DUMP="$WORK_DIR/source.dump"
STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
GIT_REV="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
cleanup() {
  if [[ "$KEEP_DUMP" -eq 1 ]]; then
    echo "kept work dir: $WORK_DIR"
  else
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT

echo "source:     $REDACTED_SOURCE"
echo "drill db:   $DRILL_DB"
echo "work dir:   $WORK_DIR"
echo "started:    $STARTED_AT"
echo "git:        $GIT_REV"
echo "targets:    RPO/RTO are engineering targets only (see script header)"

echo "==> before: public table inventory (source)"
BEFORE_INV="$WORK_DIR/before-table-counts.tsv"
table_inventory "$SOURCE_URL" | tee "$BEFORE_INV"
BEFORE_TABLES="$(wc -l < "$BEFORE_INV" | tr -d ' ')"
echo "before tables: $BEFORE_TABLES"

echo "==> pg_dump (custom format)"
pg_dump --no-owner --no-acl -Fc -d "$SOURCE_URL" -f "$DUMP"
DUMP_BYTES="$(wc -c < "$DUMP" | tr -d ' ')"
DUMP_SHA="$(sha256_file "$DUMP")"
ls -la "$DUMP"
echo "dump sha256: $DUMP_SHA ($DUMP_BYTES bytes)"

echo "==> recreate $DRILL_DB"
psql -v ON_ERROR_STOP=1 -d "$ADMIN_URL" <<SQL
SELECT pg_terminate_backend(pid)
  FROM pg_stat_activity
 WHERE datname = '${DRILL_DB}' AND pid <> pg_backend_pid();
DROP DATABASE IF EXISTS ${DRILL_DB};
CREATE DATABASE ${DRILL_DB};
SQL

echo "==> pg_restore into $DRILL_DB"
set +e
pg_restore --no-owner --no-acl -d "$DRILL_URL" "$DUMP"
restore_rc=$?
set -e
if [[ "$restore_rc" -ne 0 ]]; then
  echo "warn: pg_restore exited $restore_rc; continuing to smoke checks" >&2
fi

echo "==> after: public table inventory (drill)"
AFTER_INV="$WORK_DIR/after-table-counts.tsv"
table_inventory "$DRILL_URL" | tee "$AFTER_INV"
AFTER_TABLES="$(wc -l < "$AFTER_INV" | tr -d ' ')"
echo "after tables: $AFTER_TABLES"

if ! cmp -s "$BEFORE_INV" "$AFTER_INV"; then
  echo "error: before/after table inventory mismatch" >&2
  diff -u "$BEFORE_INV" "$AFTER_INV" >&2 || true
  exit 1
fi
echo "OK: before/after table inventory matches ($AFTER_TABLES tables)"

echo "==> SQL smoke"
psql -v ON_ERROR_STOP=1 -d "$DRILL_URL" <<'SQL'
SELECT current_database() AS db, current_user AS role;
SELECT count(*) AS migration_table_hits
  FROM information_schema.tables
 WHERE table_schema = 'public'
   AND table_name IN ('_sqlx_migrations', 'schema_migrations');
SELECT EXISTS (
  SELECT 1 FROM information_schema.tables
   WHERE table_schema = 'public' AND table_name = 'organizations'
) AS has_organizations;
SQL

DOCTOR_STATUS="skipped"
if [[ "$SKIP_DOCTOR" -eq 0 ]]; then
  DOCTOR_BIN=""
  if command -v ksefolio-server >/dev/null 2>&1; then
    DOCTOR_BIN="ksefolio-server"
  elif [[ -x "$ROOT/server/target/debug/ksefolio-server" ]]; then
    DOCTOR_BIN="$ROOT/server/target/debug/ksefolio-server"
  elif [[ -x "$ROOT/server/target/release/ksefolio-server" ]]; then
    DOCTOR_BIN="$ROOT/server/target/release/ksefolio-server"
  fi

  if [[ -n "$DOCTOR_BIN" ]]; then
    echo "==> doctor ($DOCTOR_BIN)"
    KSEFOLIO_DATABASE_URL="$DRILL_URL" "$DOCTOR_BIN" doctor
    DOCTOR_STATUS="ran ($DOCTOR_BIN)"
  else
    echo "==> doctor skipped (ksefolio-server binary not on PATH or in server/target)"
    echo "    build with: (cd server && cargo build -p ksefolio-server)"
    DOCTOR_STATUS="skipped (no binary)"
  fi
fi

FINISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if [[ -n "$EVIDENCE_DIR" ]]; then
  mkdir -p "$EVIDENCE_DIR"
  cp "$BEFORE_INV" "$EVIDENCE_DIR/before-table-counts.tsv"
  cp "$AFTER_INV" "$EVIDENCE_DIR/after-table-counts.tsv"
  printf '%s  source.dump\n' "$DUMP_SHA" > "$EVIDENCE_DIR/dump.sha256"
  cat > "$EVIDENCE_DIR/meta.txt" <<META
started_at_utc=$STARTED_AT
finished_at_utc=$FINISHED_AT
git_rev=$GIT_REV
source_url=$REDACTED_SOURCE
source_db=$SOURCE_DB
drill_db=$DRILL_DB
dump_bytes=$DUMP_BYTES
dump_sha256=$DUMP_SHA
before_tables=$BEFORE_TABLES
after_tables=$AFTER_TABLES
inventory_match=yes
pg_restore_rc=$restore_rc
doctor=$DOCTOR_STATUS
scope=postgresql_only
object_store=not_included
gate_d_claim=no
rpo_rto_verified=no
META
  echo "evidence:   $EVIDENCE_DIR"
fi

echo "OK: backup/restore drill finished for $DRILL_DB ($STARTED_AT -> $FINISHED_AT)"
echo "note: object-store (MinIO/S3) is NOT included — restore PG+objects together in ops."
echo "note: this drill does not assert Gate D, Gate A, or production readiness."
echo "note: no verified production RPO/RTO — local engineering drill only."
