# Gate E — chaos smoke stub (engineering only)

**Status:** **Partial (Done-infra)** — `scripts/chaos-smoke.sh` can restart (or
`SIGTERM`) the community Compose `ksefolio-api` container, wait for
`/health/ready`, and print recovery elapsed seconds. Optional `--with-worker`.
**Not** a Gate E chaos pass, **not** an SLO claim, **not** CI.

This page is an optional scratch template for local runs. A filled template does
**not** close Gate E load/chaos.

**Specs:** backend design Gate E / operations; plan 05 resilience suite (full
chaos harness still open — see
[`docs/operations/releasing.md`](../operations/releasing.md)).

Related: [runbook chaos smoke](../operations/runbook.md#engineering-chaos-smoke-stub),
[perf smoke](../operations/runbook.md#engineering-performance-smoke),
[community-compose](../operations/community-compose.md), matrix Gate **E**.

---

## Explicitly out of scope

- Contractual SLO / availability claims
- Network partition, Postgres kill, object-store failure, KSeF rate-limit chaos
- Kubernetes NetworkPolicy / HA failover
- Required CI gating

---

## Scratch result (fill after a local run)

```text
revision: <git rev-parse HEAD>
when: <UTC ISO-8601>
composeDir: deploy/compose
baseUrl: http://127.0.0.1:8080
command: ./scripts/chaos-smoke.sh
mode: restart | kill-term
withWorker: 0 | 1
api_recovery_secs: …
claim: none (local smoke only; Gate E load/chaos still open)
```

Paste script stdout below if useful. Redact hostnames/secrets.
