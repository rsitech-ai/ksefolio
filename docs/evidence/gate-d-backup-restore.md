# Gate D — resilience / backup-restore

**Status:** **Partial** — drill scriptable against local Postgres (community Compose
defaults documented; this run used local Homebrew PostgreSQL because Docker
daemon was unavailable); **evidence pack ready** (this page + artifacts). **No
verified production RPO/RTO** and **not** a Gate D / production-ready pass.

This document is an engineering drill archive slot only. Passing
`scripts/backup-restore-drill.sh` proves a local `pg_dump` → disposable
`ksef_drill` → `pg_restore` path with matching public-table inventory. It does
**not** measure or certify contractual RPO/RTO, object-store co-restore, HA
failover, or managed-profile recovery objectives.

**Branch / tip (pack authored):** `feat/andrzej_apple-clients-phase0` @ `f35a2ad`.

**Specs requiring Gate D:**

- Backend design Gate D — [§ resilience and recovery](../superpowers/specs/2026-07-21-ksef-rust-backend-design.md)
- Managed-profile aspiration (not certified here): RPO ≤ 15 minutes, RTO ≤ 2 hours

Related: [runbook backup/restore](../operations/runbook.md#backup--restore),
[community-compose](../operations/community-compose.md), matrix row **Gate D**.

---

## 1. Scope checklist (what verified Gate D must still prove)

Tick only when a **production-shaped** restore archive exists (timestamps, dump
hashes, object inventory, measured RPO/RTO against the chosen infrastructure).
Local drills must not self-tick these.

- [ ] Production (or staging-equivalent) PostgreSQL restore from operational backup
- [ ] Object store (MinIO/S3) restored **together** with PG; content hashes verified
- [ ] Measured RPO against real backup cadence (not aspirational numbers)
- [ ] Measured RTO (quiesce → restore → doctor/ready → traffic) on target profile
- [ ] Documented operator runbook executed by a second operator (four-eyes)
- [ ] Evidence archived off-box with git SHA + redacted connection metadata

### Explicitly out of scope for this evidence pack

- Live KSeF TEST / Gate A
- Independent security review / Gate C
- Load/SLO / Gate E production alerting
- SLSA L1+ / Gate F
- Apple UI accessibility

---

## 2. How to run the local drill

### Community Compose (preferred contributor path)

Defaults match **community Compose host mapping**
(`deploy/compose/.env.example`):

| Knob | Default |
|---|---|
| Source URL | `postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio` |
| Drill DB | `ksef_drill` (must differ from source DB name) |
| Evidence dir | pass `--evidence-dir` (optional) |

```bash
# Postgres only is enough for the PG drill (no API/worker required).
(cd deploy/compose && docker compose up -d postgres)
# Wait until healthy, then:
./scripts/backup-restore-drill.sh \
  --evidence-dir docs/evidence/artifacts/gate-d-local
```

### Override (non-Compose local Postgres)

```bash
KSEFOLIO_DATABASE_URL='postgres://USER:PASS@127.0.0.1:5432/DBNAME' \
  ./scripts/backup-restore-drill.sh --evidence-dir docs/evidence/artifacts/gate-d-local
# or:
./scripts/backup-restore-drill.sh \
  --source-url 'postgres://USER@127.0.0.1:5432/DBNAME' \
  --evidence-dir docs/evidence/artifacts/gate-d-local
```

Artifacts written when `--evidence-dir` is set:

| File | Contents |
|---|---|
| `before-table-counts.tsv` | `schema.table` + exact `COUNT(*)` (source) |
| `after-table-counts.tsv` | same inventory on `ksef_drill` (must match) |
| `dump.sha256` | SHA-256 of custom-format `pg_dump` |
| `meta.txt` | UTC timestamps, git rev, redacted URL, table counts |

**ponytail:** inventory uses exact `COUNT(*)` (full-table scans) on public
relations only. Ceiling: fine for community/local drills; upgrade to sampled
key-table counts + object-store inventory checksums before claiming contractual
RPO/RTO on large production DBs.

Object store is **not** included in the script. See runbook manual outline for
PG+objects.

---

## 3. Local drill result slot

| Field | Value |
|---|---|
| Ran? | **yes** (local Homebrew `postgresql@17`; Docker daemon unavailable for Compose) |
| Started (UTC) | `2026-07-22T07:02:29Z` |
| Finished (UTC) | `2026-07-22T07:02:31Z` |
| Git rev | `997fd00` |
| Source URL (redacted) | `postgres://<local-user>@127.0.0.1:5432/ksef_dev` |
| Source DB | `ksef_dev` |
| Drill DB | `ksef_drill` |
| Dump bytes | `33925` |
| Dump SHA-256 | `fb91e19d7e506bf5f798744d719dad3ea29899b310cc58ae971f499b5cb82aed` |
| Before table count | `12` |
| After table count | `12` |
| Inventory match | **yes** |
| `pg_restore` exit | `0` |
| Doctor | skipped (`--skip-doctor`; PG inventory match is the parity gate) |
| Artifact path | Removed during OSS publication cleanup; generate a fresh redacted bundle for the release candidate |
| Production RPO/RTO verified? | **no** |

### Console excerpt

```
source:     postgres://<local-user>@127.0.0.1:5432/ksef_dev
drill db:   ksef_drill
started:    2026-07-22T07:02:29Z
git:        997fd00
==> before: public table inventory (source)
public._sqlx_migrations	1
public.access_tokens	3
public.change_log	4
public.client_policies	1
public.device_sessions	2
public.enrollment_tokens	2
public.invoices	4
public.organization_members	1
public.organizations	1
public.refresh_tokens	3
public.settlement_events	0
public.users	1
before tables: 12
==> pg_dump (custom format)
dump sha256: fb91e19d7e506bf5f798744d719dad3ea29899b310cc58ae971f499b5cb82aed (33925 bytes)
==> recreate ksef_drill
==> pg_restore into ksef_drill
==> after: public table inventory (drill)
… (identical 12 rows) …
OK: before/after table inventory matches (12 tables)
==> SQL smoke
     db     | role
------------+-------
 ksef_drill | s1kor
 migration_table_hits = 1
 has_organizations = t
evidence:   docs/evidence/artifacts/gate-d-local
OK: backup/restore drill finished for ksef_drill (2026-07-22T07:02:29Z -> 2026-07-22T07:02:31Z)
note: no verified production RPO/RTO — local engineering drill only.
```

---

## 4. Honest claim boundary

| Claim | Allowed? |
|---|---|
| Drill script exists and is runnable (Compose defaults documented; local PG proven) | **Yes** |
| Evidence pack / artifact template ready + local run archived | **Yes** |
| Gate D complete / production-ready | **No** |
| Verified production RPO/RTO | **No** |
| Object-store co-restore proven | **No** |

When promoting beyond Partial: attach off-box archive links, measured RPO/RTO,
second-operator sign-off, and update the coverage matrix without overstating.
