# Public API SemVer policy

**Status:** Intent + local path-baseline gate. Full compatibility suite (crate SemVer, client matrix, upgrade harness) remains open.

Canonical contract: [`contracts/public-api.openapi.yaml`](../../contracts/public-api.openapi.yaml).
Committed path baseline: [`contracts/public-api.baseline.json`](../../contracts/public-api.baseline.json).
Local gate: `./scripts/check-public-api-semver.sh` (not required PR CI).

## Version field

`info.version` is the public client API SemVer. It must always be present and non-empty. The gate fails if it is missing.

## Bump rules

| Change | SemVer | Notes |
|---|---|---|
| Remove or rename a path, or drop an HTTP method on an existing path | **MAJOR** | Breaking for generated and hand-written clients. Document the break, then refresh the baseline with `--update-baseline`. |
| Add a path or method; add optional fields/params clients can ignore | **MINOR** | Additive. Clients must tolerate unknown fields and unknown enum values. |
| Docs, examples, non-normative description edits | **PATCH** | No baseline change required. |

Renaming a path parameter token (for example `{id}` → `{invoiceID}`) counts as a rename → **MAJOR** unless an explicit compatibility alias remains.

Experimental / unstable surfaces must be marked clearly and are outside this promise until graduated.

## Local gate (path baseline)

The heuristic treats each `METHOD /path` pair under `paths:` as a stability unit:

1. Fail if `info.version` is missing.
2. Fail if any baseline operation is absent from the current OpenAPI document.
3. Additive operations are allowed; refresh the baseline when shipping the MINOR that introduces them (or immediately after a deliberate MAJOR).

```bash
./scripts/check-public-api-semver.sh
./scripts/check-public-api-semver.sh --update-baseline   # after intentional MAJOR / shipped MINOR
```

This is a minimal local engineering check only. Schema narrowing, response-shape breaks, and auth changes are not covered yet — those belong to the full compatibility suite.
