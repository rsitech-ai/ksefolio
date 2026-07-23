# Community Docker Compose

One-command contributor / self-host preview for the KSeFolio Rust server.

> KSeFolio is an independent open-source project and is not affiliated with or
> endorsed by the Polish Ministry of Finance or the National Revenue Administration.

## What it runs

| Service | Host ports (defaults) | Role |
| --- | --- | --- |
| `postgres` | `5432` | PostgreSQL 17 |
| `minio` | `9000` (API), `9001` (console) | S3-compatible object store |
| `minio-init` | — | Creates the `KSEFOLIO_S3_BUCKET` once |
| `ksefolio-api` | `8080` | Public HTTP API + migrations on start |
| `ksefolio-worker` | — | Background jobs (`reconcile_org`, `bank_import.parse`) |
| `keycloak` (profile `oidc`) | `8081` | Optional OIDC IdP — not started by default |
| `otel-collector` (profile `otel`) | `4318` (HTTP), `4317` (gRPC) | Optional OTLP collector — not started by default |

## Identity (OIDC)

Production clients use Authorization Code + PKCE through the backend facade:

1. App opens `/v1/auth/authorize` (PKCE + state).
2. Server discovers the IdP (**no redirect following**; discovery + JWKS cached ~1h)
   and redirects there, or completes development identity when
   `KSEFOLIO_DEV_IDENTITY=true`.
3. `/v1/auth/callback` exchanges the provider code, resolves the subject via
   userinfo (preferred) or JWKS-verified `id_token`, mints a one-time app code,
   and redirects to the allowlisted app URI.
4. App posts `grantType=authorization_code` to `/v1/auth/token` and receives
   device-bound rotating refresh tokens (same tables as enrollment).

| Variable | Default (Compose) | Meaning |
| --- | --- | --- |
| `KSEFOLIO_ENV_PROFILE` | `development` | `production` refuses `KSEFOLIO_DEV_IDENTITY` |
| `KSEFOLIO_PUBLIC_BASE_URL` | `http://127.0.0.1:8080` | IdP callback base (`…/v1/auth/callback`) |
| `KSEFOLIO_OIDC_REDIRECT_URIS` | `ksef://auth/callback,…` | App redirect allowlist |
| `KSEFOLIO_DEV_IDENTITY` | `true` | Local IdP substitute for contributors |
| `KSEFOLIO_OIDC_ISSUER` | _(unset)_ | Enables real OIDC when set with client id/secret |
| `KSEFOLIO_OIDC_ISSUER_ALIASES` | _(unset)_ | Extra accepted id_token `iss` values (comma-separated) |
| `KSEFOLIO_OIDC_CLIENT_ID` | _(unset)_ | Confidential client id |
| `KSEFOLIO_OIDC_CLIENT_SECRET` | _(unset)_ | Confidential client secret |

Enrollment tokens remain available for bootstrap. Prefer OIDC for production.

### Optional Keycloak

Compose profile `oidc` starts Keycloak and imports
[`deploy/compose/keycloak/ksefolio-realm.json`](../../deploy/compose/keycloak/ksefolio-realm.json):

| Client | Type | Purpose |
| --- | --- | --- |
| `ksefolio-server` | confidential | API facade (`client_secret` in realm JSON) |
| `ksefolio-native` | public + PKCE S256 | Native-app / direct IdP experiments |

```bash
docker compose --profile oidc up -d
# Admin console: http://127.0.0.1:8081 (admin / admin by default)
# Demo user: demo / demo
```

### OIDC smoke (discovery + JWKS)

When the `oidc` profile is up, run the engineering smoke (not live Apple/PKCE
e2e; not CI):

```bash
# from repo root — default issuer http://127.0.0.1:8081/realms/ksefolio
./scripts/oidc-smoke.sh
```

The script fails clearly if Keycloak is down. Stock realm clients keep
`serviceAccountsEnabled=false` and `directAccessGrantsEnabled=false`, so the
default path stops at discovery + JWKS (Authorization Code + PKCE is the
documented login). Optional `--with-token-client-credentials` /
`--with-token-password` only succeed on a customized realm that enables those
grants; supply secrets via env (`KSEFOLIO_OIDC_CLIENT_SECRET`,
`KSEFOLIO_OIDC_SMOKE_PASSWORD`) and never commit them.

Evidence checklist (APNs-style empty Results until a real local run;
**Partial (Done-infra)** — still **not** live IdP UX e2e):
[oidc-smoke.md](../evidence/oidc-smoke.md). Live IdP UX e2e remains **open**.

Keycloak hostname v2 (Compose defaults):

| Variable | Default | Role |
| --- | --- | --- |
| `KC_HOSTNAME` | `http://127.0.0.1:8081` | Front-channel URL (browser authorize + token `iss`) |
| `KC_HOSTNAME_BACKCHANNEL_DYNAMIC` | `true` | Token/JWKS URLs follow the request `Host` (container DNS) |

Realm import also sets `attributes.frontendUrl` to `http://127.0.0.1:8081`.

Point the API at the imported realm (example `.env` — dual issuer):

```bash
KSEFOLIO_DEV_IDENTITY=false
# Back-channel discovery from inside Compose
KSEFOLIO_OIDC_ISSUER=http://keycloak:8080/realms/ksefolio
# Front-channel iss values Keycloak puts in id_tokens (browser / native redirect)
KSEFOLIO_OIDC_ISSUER_ALIASES=http://127.0.0.1:8081/realms/ksefolio,http://localhost:8081/realms/ksefolio
KSEFOLIO_OIDC_CLIENT_ID=ksefolio-server
KSEFOLIO_OIDC_CLIENT_SECRET=ksefolio-dev-client-secret
```

Then recreate `ksefolio-api`. Discovery and JWKS requests never follow redirects
(SSRF guard). When userinfo is unavailable, the API verifies `id_token` with
JWKS (`RS256` / `PS256` / `ES256`) and checks `iss` / `aud` / `exp` / `nonce`.
On JWKS `kid` miss the cache is force-refreshed once (key rotation). Discovery
and JWKS are otherwise cached for one hour. Accepted `iss` values are the
configured issuer, optional aliases, and the issuer from the discovery document.

Native apps keep redirecting to allowlisted schemes (`ksef://auth/callback`);
the browser front-channel stays on `127.0.0.1:8081` while the API talks to
`keycloak:8080` on the Compose network.

## Object storage

API and worker use the S3-compatible adapter when `KSEFOLIO_S3_ENDPOINT` is set
(Compose default: MinIO). Content keys are immutable SHA-256 paths
(`sha256/<aa>/<digest>`).

| Variable | Default (Compose) | Meaning |
| --- | --- | --- |
| `KSEFOLIO_S3_ENDPOINT` | `http://minio:9000` | Enables S3 adapter when non-empty |
| `KSEFOLIO_S3_BUCKET` | `ksefolio` | Bucket (created by `minio-init`) |
| `KSEFOLIO_S3_ACCESS_KEY` | MinIO root user | Access key |
| `KSEFOLIO_S3_SECRET_KEY` | MinIO root password | Secret key |
| `KSEFOLIO_S3_REGION` | `us-east-1` | Region string (MinIO-tolerant) |
| `KSEFOLIO_S3_PATH_STYLE` | `true` | Path-style URLs (required for MinIO) |
| `KSEFOLIO_OBJECT_STORE` | _(unset)_ | Local FS root when S3 endpoint is unset |

**ponytail:** Bucket lifecycle, SSE, and multi-region replication are out of
scope. Ceiling: production object-store policy; upgrade: external bucket + IAM.

## Worker jobs

Bank import remains synchronous on `POST /v1/bank-imports`. After a successful
commit the API enqueues an idempotent `reconcile_org` job so the worker path
runs. The worker also handles `bank_import.parse` when queued (payload:
`organizationId`, `idempotencyKey`, plus `contentBase64` or `objectKey`).

On handler failure the worker schedules `retry_scheduled` with full-jitter
exponential backoff (base 5s, factor 2, cap 15m) and records `job_attempts`.
After 8 attempts the job is `dead_lettered`. Inspect and requeue via:

```bash
# accountant / administrator / owner (capability jobs.dead_letters)
curl -fsS -H "Authorization: Bearer $TOKEN" \
  http://127.0.0.1:8080/v1/jobs/dead-letters

curl -fsS -X POST -H "Authorization: Bearer $TOKEN" \
  -H "Idempotency-Key: $(uuidgen)" \
  http://127.0.0.1:8080/v1/jobs/$JOB_ID/requeue
```

### Database roles (jobs RLS)

`jobs` and `job_attempts` use FORCE RLS. The API login must **not** have
`BYPASSRLS`. The worker gains a global claim path via role
`ksefolio_worker` (created by migration `0011`, attribute `BYPASSRLS`):

| Deploy | API `KSEFOLIO_DATABASE_URL` | Worker DB URL |
| --- | --- | --- |
| **Community Compose (default)** | App login (e.g. `ksefolio`) | Same URL — worker uses `SET LOCAL ROLE ksefolio_worker` |
| **Hardened / dual-URL** | Non-bypass app role | `ksefolio_worker` LOGIN (set password + `LOGIN` after migrate) |

Optional Compose override for the worker service:

```bash
# .env — after: alter role ksefolio_worker login password '...';
KSEFOLIO_WORKER_DATABASE_URL=postgres://ksefolio_worker:...@postgres:5432/ksefolio
```

**ponytail:** Community Compose still defaults to one Postgres superuser URL.
Ceiling: superuser bypasses RLS entirely; upgrade: non-superuser app role +
dual-URL (or keep SET ROLE on a non-bypass login that is `GRANT`ed
`ksefolio_worker`).

## Bootstrap

From the repository root:

```bash
cd deploy/compose
cp .env.example .env
docker compose up --build -d
```

Wait until the API is healthy:

```bash
curl -fsS http://127.0.0.1:8080/health/live
# {"status":"live"}

curl -fsS http://127.0.0.1:8080/health/ready
# {"status":"ready"}
```

Optional doctor check (same binary, one-shot):

```bash
docker compose run --rm --no-deps \
  -e KSEFOLIO_DATABASE_URL \
  ksefolio-api doctor
```

## Enroll an owner

Create an organization, owner subject, and one-time enrollment token:

```bash
docker compose run --rm --no-deps \
  -e KSEFOLIO_DATABASE_URL \
  ksefolio-api bootstrap \
    --org-name "Demo Sp. z o.o." \
    --org-nip "5250000000" \
    --owner-subject "demo-owner" \
    --owner-name "Demo Owner"
```

Mint another enrollment token for an existing subject:

```bash
docker compose run --rm --no-deps \
  -e KSEFOLIO_DATABASE_URL \
  ksefolio-api enroll --subject "demo-owner"
```

Use the printed enrollment token with the Apple clients or API enroll flow.
Tokens are shown once and expire after 24 hours.

## Push notifications (APNs)

The worker drains the opaque `notification.dispatch` outbox. By default it uses
`LoggingPushProvider` (logs redacted tokens + event IDs only).

Full operator procedure (create Apple key, sandbox vs production, registration +
outbox verify, failure modes, explicit non-claims):
[apns-setup.md](apns-setup.md). Live-delivery evidence slot (empty until a real
`.p8` send): [apns-live-delivery.md](../evidence/apns-live-delivery.md).

To enable live APNs HTTP/2, set these on **`ksefolio-worker`** (never commit
`.p8` files; mount the key as a secret/volume):

| Variable | Required | Meaning |
| --- | --- | --- |
| `KSEFOLIO_APNS_KEY_PATH` | yes (to enable) | Path to AuthKey_XXXXX.p8 |
| `KSEFOLIO_APNS_KEY_ID` | with key path | 10-char Apple key id |
| `KSEFOLIO_APNS_TEAM_ID` | with key path | Apple Developer Team ID |
| `KSEFOLIO_APNS_BUNDLE_ID` | with key path | App bundle id / APNs topic (`KSEFOLIO_APNS_TOPIC` also accepted) |
| `KSEFOLIO_APNS_PRODUCTION` | no | `true` → `api.push.apple.com`; else sandbox |

Payloads carry opaque `eventID` / category / route token and generic localized
alert keys only — never invoice numbers, counterparties, or amounts.

**ponytail:** JWT is cached ~50 minutes in-process. Ceiling: shared token cache
across worker replicas; upgrade if Apple rate-limits concurrent minting.

**Honest:** runbook Done; live Apple delivery still **open / blocked on `.p8`
credentials** until [apns-live-delivery.md](../evidence/apns-live-delivery.md)
is filled.

## Health checks

| Path | Meaning |
| --- | --- |
| `GET /health/live` | Process is up |
| `GET /health/ready` | Dependency diagnostics (DB, object store, OIDC, clock skew); `200` when ready |

Compose marks `ksefolio-api` healthy only when `/health/live` succeeds.

## OpenTelemetry (optional)

Telemetry is **off** unless `KSEFOLIO_OTEL_ENDPOINT` is set to a non-empty OTLP
HTTP base URL (for example `http://otel-collector:4318`). Default Compose
leaves it unset — zero export, no collector required.

When enabled, only aggregate-safe signals are emitted:

- API span `http.server.request` with `http.route` (matched template), `http.request.method`, `http.response.status_code`
- API histogram `http.server.request.duration` (seconds) with the same labels
- Worker spans `job.claim` / `job.handle` / `job.complete` with `job.kind`, `job.status`, `job.attempt`
- Metrics: KSeF sync run count/duration by status, job terminal counters by kind/status, reconciliation confirm/reject (see runbook)

Invoice, bank, identity, authorization content, and job payloads are never
attached. Attribute maps go through a redaction helper before any custom export.

### Optional collector (`--profile otel`)

Compose profile `otel` starts a lightweight
[`otel/opentelemetry-collector-contrib`](https://hub.docker.com/r/otel/opentelemetry-collector-contrib)
that receives OTLP and prints traces/metrics to collector logs (debug exporter).
Config: [`deploy/compose/otel/collector-config.yaml`](../../deploy/compose/otel/collector-config.yaml).

```bash
# Start stack + collector (default services unchanged without the profile)
docker compose --profile otel up -d

# .env — point API/worker at the Compose service (leave unset for zero telemetry)
KSEFOLIO_OTEL_ENDPOINT=http://otel-collector:4318

# Confirm export (collector logs)
docker compose --profile otel logs -f otel-collector
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `KSEFOLIO_OTEL_ENDPOINT` | _(unset)_ | OTLP HTTP base URL; unset = off |

Optional cert-expiry fan-out from `ksefolio-server doctor` only (unset = log/metric;
see [cert-expiry-alerting.md](cert-expiry-alerting.md)). Ops stub **Partial
(Done-infra)**; live fan-out evidence still empty
([cert-expiry-alerting.md](../evidence/cert-expiry-alerting.md)) — do not claim
production alerting **Done** from env vars alone:

| Variable | Default | Notes |
| --- | --- | --- |
| `KSEFOLIO_ALERT_WEBHOOK` | _(unset)_ | Generic JSON POST URL |
| `KSEFOLIO_PAGERDUTY_ROUTING_KEY` | _(unset)_ | Events API v2 routing key (secret) |
| `KSEFOLIO_PAGERDUTY_EVENTS_URL` | _(unset)_ | Optional PD enqueue URL override |
| `OTEL_COLLECTOR_HTTP_PORT` | `4318` | Host publish for OTLP HTTP |
| `OTEL_COLLECTOR_GRPC_PORT` | `4317` | Host publish for OTLP gRPC |

You can still point `KSEFOLIO_OTEL_ENDPOINT` at any external OTLP HTTP collector
without the `otel` profile.

**ponytail:** Debug-exporter only (no Prometheus/Jaeger UI). Ceiling: log scraping;
upgrade: dashboards / Jaeger all-in-one when Plan 05 observability gates need them.

## Stop / reset

```bash
docker compose down          # keep volumes
docker compose down -v       # wipe postgres and minio volumes
```

## CI note

Pull-request CI does **not** require Docker Compose or KSeF TEST credentials.
See [GitHub Actions](../../.github/workflows/) (`rust.yml`, `apple.yml`).
