# Associated Domains / AASA live association evidence

**Status:** template only — **not a pass**. Live universal-link association
against Apple is **unproven / blocked on domain + certificates + signed App ID
setup** until this page is filled from a real device open of an HTTPS applink.

Empty fields mean **no archived live association**. Do **not** treat this stub as
Gate completion. Never commit production signing material or claim official Team
IDs here unless recording a real, authorized verification run.

| Related | Path |
|---|---|
| Setup runbook | [associated-domains-aasa.md](../operations/associated-domains-aasa.md) |
| Custom-scheme router | `clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/DeepLinkRouter.swift` |
| Deep-link unit tests | `swift test --filter DeepLinkRouterTests` (from `KSeFKit`) |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |

## Preconditions checklist (ops)

- [ ] Apple Developer App ID(s) have **Associated Domains** enabled
- [ ] Signed app build includes `applinks:` entitlement for the product domain
- [ ] HTTPS domain with valid public TLS cert (no self-signed for production check)
- [ ] AASA served at `https://<domain>/.well-known/apple-app-site-association` (200, no redirects)
- [ ] AASA `appID` rows match `{TeamID}.{bundleIdentifier}` for the installed apps
- [ ] Path patterns cover org-scoped routes only (`/organization/...`)
- [ ] Physical device / Mac has the signed build installed
- [ ] Router accepts HTTPS universal-link URLs (or equivalent mapping) — custom `ksef://` alone is not live association

## Results (fill only from a real Apple association)

| Field | Value |
|---|---|
| Domain | _empty_ |
| AASA URL | _empty_ |
| Git SHA (app binary / commit) | _empty_ |
| When (UTC) | _empty_ |
| Team ID | _empty_ |
| Bundle id(s) | _empty_ |
| Entitlement `applinks:` host(s) | _empty_ |
| Sample HTTPS URL opened | _empty_ |
| System offered app (yes/no) | _empty_ |
| App navigated to expected surface (yes/no) | _empty_ |
| Membership fail-closed still held (yes/no) | _empty_ |
| Apple CDN cache checked (yes/no) | _empty_ |
| Operator | _empty_ |
| Claimed live association | **none** — do not fill until criteria met |

## Redacted notes / curl excerpts

Paste only non-secret excerpts (no signing identities). Leave blank if not run.

```
_empty_
```

## Remaining

| Item | Status |
|---|---|
| Custom-scheme `ksef://` deep-link polish | **Done** (unit) |
| Ops Associated Domains / AASA runbook | **Done** ([associated-domains-aasa.md](../operations/associated-domains-aasa.md)) |
| Signed entitlements + hosted AASA | **Open** / blocked on domain + certs + Apple Developer setup |
| Live device association (HTTPS → app) | **Open** / blocked on domain + certs |
| This evidence archive | **Empty** (not a pass) |

**Do not mark live universal links complete** from the runbook or custom-scheme
unit tests alone.
