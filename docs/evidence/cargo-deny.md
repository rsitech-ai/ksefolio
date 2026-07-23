# cargo-deny evidence (local dependency policy)

**Status:** local run recorded (2026-07-22) — exit `0` with
`warning[duplicate]` / `warning[wildcard]` noise; **Partial (Done-infra)** for
[`server/deny.toml`](../../server/deny.toml) +
[`scripts/cargo-deny-check.sh`](../../scripts/cargo-deny-check.sh); **not** a
release / Gate F / SLSA policy pass, and **not** required PR CI.

A filled Results table is a laptop archive only. Do **not** treat exit `0` as
supply-chain completion. Do **not** treat the wrapper’s missing-tool `WARN` +
exit 0 path as a pass. Do **not** claim vuln-free from unit tests alone.

| Related | Path |
|---|---|
| Policy | [`server/deny.toml`](../../server/deny.toml) |
| Wrapper script | [`scripts/cargo-deny-check.sh`](../../scripts/cargo-deny-check.sh) |
| Contributor notes | [CONTRIBUTING.md](../../CONTRIBUTING.md) (Dependency policy / cargo-deny) |
| Operator procedures | [runbook.md](../operations/runbook.md) (Release / supply-chain engineering) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |
| Gate F overview | [gate-f-release.md](gate-f-release.md) |
| Secret-scan slot | [secret-scan.md](secret-scan.md) |

## Preconditions checklist (ops)

- [x] `cargo-deny` installed (`cargo install --locked cargo-deny`) — **not** the
      script’s missing-tool `WARN` + exit 0 path
- [x] Working tree at a known git SHA (record below)
- [x] Run from repo root: `./scripts/cargo-deny-check.sh` (or
      `cd server && cargo deny check`)
- [ ] Optional: namespaced checks (`advisories`, `licenses`, `bans`, `sources`)
      when recording a partial review
- [ ] Advisory ignores in `deny.toml` reviewed (do **not** claim vuln-free)

## Results (fill only from a real local run)

| Field | Value |
|---|---|
| Environment | dev laptop (darwin) |
| Git SHA | `62e4ce7652c1d0097d40a4150d3ea3d19612ec28` |
| When (UTC) | 2026-07-22 11:26:49 UTC |
| `cargo-deny` version | 0.20.2 |
| Command | `./scripts/cargo-deny-check.sh` |
| Exit code | `0` |
| Checks run | all (`advisories`, `bans`, `licenses`, `sources`) |
| Failures / warnings summary | No hard failures (`advisories ok, bans ok, licenses ok, sources ok`). Warnings only: many `warning[duplicate]` (e.g. `block-buffer`, `digest`, `getrandom`, `rand*`, `reqwest`, `syn`, …) and `warning[wildcard]` on in-tree `ksefolio-*` path deps |
| Operator | Rafal |
| Claimed policy pass / Gate F | **none** — local archive only |
| Notes | Tool present; wrapper ran real `cargo deny check` under `server/`. Local exit 0 ≠ required PR CI / Gate F / SLSA. |

## Redacted log / script excerpts

Paste only redacted snippets (no tokens / private paths with secrets). Leave
blank if not run.

```
$ ./scripts/cargo-deny-check.sh
warning[duplicate]: found 2 duplicate entries for crate 'block-buffer'
… (additional duplicate / wildcard warnings omitted) …
advisories ok, bans ok, licenses ok, sources ok
# exit 0
```

## Remaining

| Item | Status |
|---|---|
| `server/deny.toml` policy | **Done** (in-tree) |
| Local wrapper (`cargo-deny-check.sh`; WARN+exit 0 if missing) | **Done-infra** |
| Archived local `cargo deny check` | **Recorded** (exit 0 + warnings; tip `62e4ce7`) — **not** Gate F |
| Required PR CI `cargo-deny` | **Open** (not wired) |
| Gate F / SLSA supply-chain pass | **Still open** |
| This evidence archive | **Local run recorded** (not a release pass) |

**Do not mark cargo-deny policy pass, Gate F, or SLSA complete** from the
wrapper script, `deny.toml`, or a local exit-0 archive alone.
