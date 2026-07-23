# OIDC smoke evidence (Compose Keycloak profile)

**Status:** template only — **Partial (Done-infra)** for scriptable discovery/JWKS
via [`scripts/oidc-smoke.sh`](../../scripts/oidc-smoke.sh); **not** a live IdP UX /
Apple PKCE e2e pass.

Empty fields mean **no archived discovery/JWKS run** (and still **no** live IdP
UX e2e). Do **not** treat this stub as live IdP completion. Never commit client
secrets, passwords, or access tokens. Do **not** fake a filled Results table from
unit tests or a green local curl alone claiming UX e2e.

| Related | Path |
|---|---|
| Smoke script | [`scripts/oidc-smoke.sh`](../../scripts/oidc-smoke.sh) |
| Realm import | [`deploy/compose/keycloak/ksefolio-realm.json`](../../deploy/compose/keycloak/ksefolio-realm.json) |
| Compose how-to | [community-compose.md](../operations/community-compose.md) |
| Operator procedures | [runbook.md](../operations/runbook.md) (Engineering OIDC smoke) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |

## Preconditions checklist (ops)

- [ ] `docker compose --profile oidc up -d` from `deploy/compose`
- [ ] Issuer reachable (default `http://127.0.0.1:8081/realms/ksefolio`)
- [ ] Optional: customized realm with `serviceAccountsEnabled` and/or
      `directAccessGrantsEnabled` if using `--with-token-*`
- [ ] Secrets held outside the repo (Compose `.env` / shell env; never committed)
- [ ] No production secrets / tokens in the evidence paste

## Results (fill only from a real local smoke)

| Field | Value |
|---|---|
| Environment | _empty_ (community Compose / other) |
| Git SHA | _empty_ |
| When (UTC) | _empty_ |
| Issuer | _empty_ |
| Command | _empty_ (`./scripts/oidc-smoke.sh` …) |
| Discovery | _empty_ (ok / fail) |
| JWKS key count | _empty_ |
| Token path | _empty_ (skipped / client_credentials_ok / password_grant_ok) |
| Operator | _empty_ |
| Claimed live IdP UX e2e | **none** — discovery/JWKS ≠ Apple PKCE e2e |
| Notes | _empty_ |

## Redacted log / script excerpts

Paste only redacted snippets (no tokens / secrets). Leave blank if not run.

```
_empty_
```

## Remaining

| Item | Status |
|---|---|
| Compose Keycloak profile + realm import | **Done** |
| Scriptable discovery + JWKS smoke | **Done-infra** ([`oidc-smoke.sh`](../../scripts/oidc-smoke.sh)) |
| Optional CC / ROPC token smoke (customized realm) | Opt-in only; stock realm skips |
| Live IdP UX e2e (Apple PKCE / ASWebAuthentication) | **Open** / needs IdP env + human path |
| This evidence archive | **Empty** (not a pass) |

**Do not mark live IdP e2e complete** from discovery/JWKS smoke, the runbook, or
an empty evidence slot alone.
