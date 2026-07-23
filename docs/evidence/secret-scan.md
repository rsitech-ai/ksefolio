# Secret-scan evidence (local tree hygiene)

**Status:** local run recorded (2026-07-22) — exit `0` (clean tree);
**Partial (Done-infra)** for
[`scripts/secret-scan.sh`](../../scripts/secret-scan.sh); **not** Gate F / SLSA,
and **not** required PR CI.

A filled Results table with exit `0` is a laptop archive only. Do **not** treat
exit `0` as supply-chain completion or Gate F. Never paste live secrets, full
PEMs, `.p8` material, or connection-string passwords into this page.

| Related | Path |
|---|---|
| Scan script | [`scripts/secret-scan.sh`](../../scripts/secret-scan.sh) |
| Contributor notes | [CONTRIBUTING.md](../../CONTRIBUTING.md) (Secret scan) |
| Operator procedures | [runbook.md](../operations/runbook.md) (Release / supply-chain engineering) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |
| Gate F overview | [gate-f-release.md](gate-f-release.md) |
| cargo-deny slot | [cargo-deny.md](cargo-deny.md) |

## Preconditions checklist (ops)

- [x] `rg` (ripgrep) installed — script exits `1` with install hint if missing
- [x] Working tree at a known git SHA (record below); prefer a clean or
      intentionally reviewed dirty tree
- [x] Run from repo root: `./scripts/secret-scan.sh`
- [x] Hits triaged (remove secrets, fix fixtures, or adjust excludes with review)
- [x] No production credentials or AuthKey `.p8` material in the paste

## Results (fill only from a real local run)

| Field | Value |
|---|---|
| Environment | dev laptop (darwin) |
| Git SHA | `6f7e1fe94e176d048345a6755e27e68a309be476` |
| When (UTC) | 2026-07-22 18:38:12 UTC |
| Command | `./scripts/secret-scan.sh` |
| Exit code | `0` (clean) |
| Pattern groups hit | none |
| Operator | Rafal |
| Claimed clean-tree pass / Gate F | **none** — local archive only; not Gate F |
| Notes | `rg` present. Prior false positive was a bare `REPLACE_ME` password segment in `deploy/kubernetes/secret.yaml` (and the archived hit echo in this page). Stubs now use angle-bracket placeholders (`<set-via-sealed-secret>`), which the existing `connstr-password` ignore list already treats as non-secrets (`<[^>]+>`). Scanner patterns unchanged — no weaken. Exit 0 ≠ required PR CI / Gate F / SLSA. |

## Redacted log / script excerpts

Paste only redacted snippets (paths + pattern **names**; never live secret
values). Leave blank if not run.

```
$ ./scripts/secret-scan.sh
secret-scan: clean
# exit 0
```

Prior failure (archived, fixed): `connstr-password` matched non-ignored stub password tokens in the k8s Secret manifest and in this evidence page’s hit paste. Fixed by switching stubs to angle-bracket placeholders; evidence log no longer echoes matching connection strings.

## Remaining

| Item | Status |
|---|---|
| Local `secret-scan.sh` (rg patterns; exit 1 on hit) | **Done-infra** |
| Archived clean / reviewed scan | **Local exit 0 recorded** — laptop archive only; **not** Gate F |
| Required PR CI secret-scan | **Open** (not wired) |
| Gate F / signed-RC secret hygiene | **Still open** |
| This evidence archive | **Local exit 0 recorded** (not Gate F / SLSA) |

**Do not mark Gate F or SLSA complete** from a local secret-scan exit 0 alone.
