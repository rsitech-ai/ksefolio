# Evidence: certificate-expiry webhook / PagerDuty stub

**Status:** template only — **not a pass**. Live fan-out to a real webhook
receiver or PagerDuty Events API is **unproven / open** until an operator fills
this page from a real `doctor` run with warnings &gt; 0 and optional env set.

Empty fields mean **no archived live POST**. Do **not** treat this stub as Gate E
or production on-call completion. Never commit routing keys, signed webhook URLs,
or claim production alerting **Done** from unit tests / local mock receivers alone.

| Related | Path |
|---|---|
| Ops runbook (fan-out stub) | [cert-expiry-alerting.md](../operations/cert-expiry-alerting.md) |
| Operator procedures | [runbook.md](../operations/runbook.md) (Certificate expiry) |
| Compose env summary | [community-compose.md](../operations/community-compose.md) |
| Alert hook + bodies | `server/crates/api-server/src/doctor.rs` (`emit_cert_expiry_alert`, `cert_expiry_webhook_body`, `pagerduty_cert_expiry_body`) |
| Doctor CLI call site | `server/apps/server/src/main.rs` |
| Unit / body tests | `cargo test -p ksefolio-api-server -- doctor` (or filter `pagerduty` / `cert_expiry`) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |

## Preconditions checklist (ops)

- [ ] `/health/ready` (or `doctor`) shows `certificateExpiryWarnings` &gt; 0 and `status=degraded`
- [ ] Optional fan-out env set (one or both): `KSEFOLIO_ALERT_WEBHOOK`, `KSEFOLIO_PAGERDUTY_ROUTING_KEY`
- [ ] Receiver you control ready (requestbin / PD Events API / private proxy) — **not** a fake success claim
- [ ] Cron or manual `ksefolio-server doctor` is the fan-out site (`/health/ready` does **not** POST)
- [ ] Secrets held outside the repo (Compose `.env` / K8s Secret; never committed)

## Results (fill only from a real live POST)

| Field | Value |
|---|---|
| Date (UTC) | _empty_ |
| Operator | _empty_ |
| Environment | _empty_ (community / staging / other) |
| Git SHA (server / doctor binary) | _empty_ |
| `KSEFOLIO_ALERT_WEBHOOK` set | _empty_ (yes / no — redact host only) |
| `KSEFOLIO_PAGERDUTY_ROUTING_KEY` set | _empty_ (yes / no — **never** paste key) |
| Doctor `certificateExpiryWarnings` | _empty_ |
| Webhook HTTP status (if used) | _empty_ |
| PagerDuty Events API status / dedup (if used) | _empty_ |
| Receiver acknowledged payload | _empty_ (yes / no) |
| After rotation, warnings returned to 0 | _empty_ (yes / no — no claim of auto-resolve) |
| Claimed live fan-out | **none** — do not fill until criteria met |
| Notes | _empty_ |

## Redacted log / receiver excerpts

Paste only redacted snippets (no routing keys, no signed URLs). Leave blank if not run.

```
_empty_
```

## Remaining

| Item | Status |
|---|---|
| Degrade path (`degraded` readiness + doctor non-zero + log/metric) | **Done** |
| Ops fan-out runbook (webhook / PD stub) | **Partial (Done-infra)** ([cert-expiry-alerting.md](../operations/cert-expiry-alerting.md)) |
| Unit webhook/PD body + local POST tests | **Done** (in-tree) |
| Live webhook / PagerDuty delivery (real on-call stack) | **Open** / blocked on operator credentials + policy |
| Retry / auto-resolve / escalation policy | **Open** (stub ≠ production alerting) |
| This evidence archive | **Empty** (not a pass) |

**Do not mark production alerting complete** from the ops runbook, unit tests, or
an empty evidence slot alone.
