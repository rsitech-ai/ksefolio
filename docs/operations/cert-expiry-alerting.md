# Certificate-expiry alerting (webhook / PagerDuty stub)

Honest operator path for fan-out when active KSeF credentials expire within the
60-day warning horizon.

| Related | Path |
|---|---|
| Operator procedures | [runbook.md](runbook.md) (Certificate expiry) |
| Evidence checklist (empty) | [cert-expiry-alerting.md](../evidence/cert-expiry-alerting.md) |
| Compose env | [community-compose.md](community-compose.md) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |

> **This document is not a production on-call pass.** The degrade path
> (`/health/ready` `status=degraded`, doctor non-zero exit, OTEL gauge) is
> **Done**. Optional HTTP fan-out is a **stub**: one-shot POST from `doctor`,
> no retry queue, no auto-resolve when warnings return to zero, no escalation
> policy. Live webhook / PagerDuty delivery remains **open** until the evidence
> slot is filled from a real run. Never commit webhook URLs that embed secrets
> or live PagerDuty routing keys into the repository.

## What is already in tree

| Piece | Location |
|---|---|
| Degrade path (`degraded` + horizon count) | `doctor` / `/health/ready` in `server/crates/api-server/src/doctor.rs` |
| Dashboard per-org alerts | `GET /v1/dashboard` → `certificateAlerts[]` |
| Alert hook (log + OTEL + optional HTTP) | `emit_cert_expiry_alert` / `emit_cert_expiry_alert_with` |
| Generic JSON webhook body | `cert_expiry_webhook_body` |
| PagerDuty Events API v2 trigger body | `pagerduty_cert_expiry_body` (`dedup_key=ksefolio/certificate_expiry`) |
| Doctor CLI call site | `ksefolio-server doctor` in `server/apps/server/src/main.rs` |

`/health/ready` still **does not** POST webhooks (avoids probe spam). Cron
`doctor` is the intended fan-out site.

## Required environment (optional)

Unset = community default (log + metric only).

| Variable | Purpose |
|---|---|
| `KSEFOLIO_ALERT_WEBHOOK` | Absolute URL for a generic JSON POST (`source=ksefolio`, `alert=certificate_expiry`, …) |
| `KSEFOLIO_PAGERDUTY_ROUTING_KEY` | Events API v2 routing key (never logged) |
| `KSEFOLIO_PAGERDUTY_EVENTS_URL` | Optional enqueue URL override (default `https://events.pagerduty.com/v2/enqueue`; useful for a private proxy or tests) |

HTTP client: 10s timeout, **no redirects** (same SSRF posture as OIDC token calls).
Delivery failure → `tracing::warn` only; doctor still exits non-zero on `degraded`.

## Operator checklist

1. Keep cert-expiry degrade detection working: `curl -fsS …/health/ready | jq .status,.certificateExpiryWarnings`.
2. Point `KSEFOLIO_ALERT_WEBHOOK` at a receiver you control (or set the PD routing key).
3. Run `ksefolio-server doctor` when warnings &gt; 0; confirm the receiver got one payload.
4. Rotate credentials per [runbook Certificate expiry](runbook.md); verify warnings return to 0.
5. Record a redacted run in [cert-expiry-alerting.md](../evidence/cert-expiry-alerting.md)
   (template empty — do **not** invent a live POST success).

## Honesty

- Stub ≠ full production alerting (no ack/resolve automation, no multi-channel policy).
- Live PagerDuty / webhook delivery against a real on-call stack remains **open**
  until evidence is filled; unit tests / local mock receivers are **not** a pass.
- Do not paste routing keys or signed webhook URLs into tickets, evidence files, or chat.
- Do **not** claim production alerting **Done** from this runbook alone.
