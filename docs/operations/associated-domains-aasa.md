# Associated Domains / AASA setup (KSeFolio Apple clients)

Honest operator runbook for live Apple universal links via Associated Domains
and an `apple-app-site-association` (AASA) file hosted on your product domain.
Companion: custom-scheme deep-link router (`DeepLinkRouter`); evidence slot
[associated-domains-aasa.md](../evidence/associated-domains-aasa.md).

> **This document is not a pass.** Custom-scheme `ksef://` routing is **Done**
> (unit). **Live universal-link association is unproven** until an operator owns
> a real HTTPS domain, TLS certs, Apple Developer App ID entitlements, and fills
> the evidence template. Never commit production Team IDs as “official,” private
> signing material, or AASA files that claim association without a live host.

## What is already in tree

| Piece | Location |
|---|---|
| Custom-scheme URL types (`ksef`) | `clients/apple/Apps/iOS/Info.plist`, `Apps/macOS/Info.plist`, `project.yml` |
| Org-scoped route parser (fail-closed) | `DeepLinkRouter` in `clients/apple/Packages/KSeFKit/Sources/KSeFAppSupport/DeepLinkRouter.swift` |
| Widget / intent `ksef://` builders | `WidgetDeepLink` in `KSeFDomain` |
| Shell entry points | `.onOpenURL` → `AppEnvironment.handleDeepLink` (iOS / macOS) |
| Membership gate | org id is a navigation hint only; must appear in session memberships |
| Associated Domains entitlement | **Not present** — no `applinks:` in community entitlements |
| Hosted AASA file | **Not present** — no in-repo CDN / product domain |

Community builds ship **unsigned / signing-free** by default (`CODE_SIGNING_ALLOWED: NO`
in `project.yml`). Associated Domains require a **signed** build with a matching
App ID capability. Custom `ksef://` continues to work for local development
without Apple Developer association.

Design preference (Apple clients §28 / §36): universal HTTPS links for
production; custom scheme allowed for local development. Design org-scoped
paths align with the router below.

## Supported org-scoped routes

Path shape (custom scheme today; HTTPS universal links should mirror the path
after the host):

```text
ksef://organization/{id}/overview
ksef://organization/{id}/invoice/{invoiceID}
ksef://organization/{id}/reconciliation[/{suggestionID}]
ksef://organization/{id}/banking/{bankTransactionID}
ksef://organization/{id}/operations/sync
ksef://organization/{id}/notification/{eventID}
```

HTTPS equivalents (illustrative host only — **not** a live product domain):

```text
https://app.example.com/organization/{id}/overview
https://app.example.com/organization/{id}/invoice/{invoiceID}
https://app.example.com/organization/{id}/reconciliation[/{suggestionID}]
https://app.example.com/organization/{id}/banking/{bankTransactionID}
https://app.example.com/organization/{id}/operations/sync
https://app.example.com/organization/{id}/notification/{eventID}
```

A deep link never bypasses authentication or capability checks. Unknown paths
fail closed (`DeepLinkRouter.command` returns `nil`).

**ponytail:** router today accepts only `scheme == ksef` and `host == organization`.
Ceiling: HTTPS universal-link URLs need a small scheme/host branch (or path-only
parser) before live association works end-to-end; upgrade when AASA domain exists.

## Apple Developer: Associated Domains

1. Sign in to [Apple Developer](https://developer.apple.com/account) →
   **Certificates, Identifiers & Profiles** → **Identifiers**.
2. Select (or create) the App ID for each shipped app:
   - Community / illustrative: `dev.ksefolio.community.KSeFolioiOS`,
     `dev.ksefolio.community.KSeFoliomacOS` (from `bundleIdPrefix` + target names
     in `project.yml` — **replace** with your real bundle IDs).
   - Branded / official builds use **their own** managed bundle identifiers.
3. Enable **Associated Domains** on each App ID.
4. Regenerated provisioning profiles must include the capability.
5. In the signed Xcode / `project.yml` entitlements for each app, add:

```xml
<key>com.apple.developer.associated-domains</key>
<array>
  <string>applinks:app.example.com</string>
</array>
```

Replace `app.example.com` with the domain that will host AASA. Use the same
domain in AASA `appID` entries and in any OIDC redirect allowlist that prefers
HTTPS universal links over `ksef://`.

Community / independent builds use **their own** Team ID, bundle IDs, domains,
and AASA — never reuse official product identifiers in a public fork.

## Example `apple-app-site-association` JSON

Host at **exactly**:

```text
https://app.example.com/.well-known/apple-app-site-association
```

(Apple also accepts `https://app.example.com/apple-app-site-association`.)

Illustrative shape for this product’s org-scoped routes. Placeholders are
**honest examples only** — substitute real Team ID / bundle IDs / domain before
going live:

```json
{
  "applinks": {
    "apps": [],
    "details": [
      {
        "appID": "TEAMIDXXXXXXXX.dev.ksefolio.community.KSeFolioiOS",
        "paths": [
          "/organization/*/overview",
          "/organization/*/invoice/*",
          "/organization/*/reconciliation",
          "/organization/*/reconciliation/*",
          "/organization/*/banking/*",
          "/organization/*/operations/sync",
          "/organization/*/notification/*"
        ]
      },
      {
        "appID": "TEAMIDXXXXXXXX.dev.ksefolio.community.KSeFoliomacOS",
        "paths": [
          "/organization/*/overview",
          "/organization/*/invoice/*",
          "/organization/*/reconciliation",
          "/organization/*/reconciliation/*",
          "/organization/*/banking/*",
          "/organization/*/operations/sync",
          "/organization/*/notification/*"
        ]
      }
    ]
  }
}
```

Notes:

- `appID` format is `{TeamID}.{bundleIdentifier}` (no spaces).
- `apps` must be an empty array when using the modern `details` form.
- Path wildcards must stay **org-scoped**; do not open `/*` unless you intend
  every path on the domain to open the app.
- Optional components (`reconciliation` with or without suggestion id) need both
  path patterns when Apple’s matcher is path-literal.
- OIDC browser redirects (design prefers universal links in production) can share
  the same domain if you add dedicated paths (e.g. `/auth/callback`) — keep them
  out of org-scoped `paths` unless the client handles that route.

## Hosting requirements

| Requirement | Detail |
|---|---|
| HTTPS | Valid public TLS certificate; no self-signed for production association |
| No redirects | AASA URL must return **200** directly — no HTTP→HTTPS bounce chain Apple rejects, no auth walls, no interstitial |
| Content-Type | Prefer `application/json` (Apple also accepts `application/pkcs7-mime` for signed AASA — unsigned JSON is fine for most apps) |
| No file extension | Serve `apple-app-site-association` **without** `.json` |
| Size / caching | Keep small; avoid aggressive CDN stale caches while iterating (Apple CDN caches aggressively) |
| Reachability | Must be reachable from Apple’s CDN and devices without VPN-only access |
| Root / well-known | Prefer `/.well-known/apple-app-site-association` |

Quick operator checks (replace host):

```bash
# Must be 200, HTTPS, no redirect hop
curl -fsSI "https://app.example.com/.well-known/apple-app-site-association"

# Body must be valid JSON (unsigned AASA)
curl -fsS "https://app.example.com/.well-known/apple-app-site-association" | python3 -m json.tool
```

Apple’s CDN may lag minutes to hours after publish. Device association also
depends on the signed app’s entitlements matching the hosted `appID` rows.

## Community vs branded builds

| Build | Bundle IDs | Team / domain | AASA |
|---|---|---|---|
| Community (in-tree default) | `dev.ksefolio.community.*` prefix | Operator’s own Apple team + domain | Operator hosts AASA for **their** Team ID + community bundle IDs; custom `ksef://` remains the default local path |
| Branded / official | Managed production IDs | Official team + product domain | Official AASA lists only official app IDs; never commit production secrets |

Both profiles:

- Keep financial routing fail-closed (membership check before org switch).
- Do not require private Apple credentials to build unsigned community apps.
- Provisioning profiles, signing certificates, and official production identifiers
  stay **outside** the repository (same rule as APNs `.p8`).

If OIDC redirect allowlists gain HTTPS universal-link URIs, update
`KSEFOLIO_OIDC_REDIRECT_URIS` (and Keycloak / IdP client config) to match —
community Compose still defaults to `ksef://auth/callback`.

## Verify association (when domain + certs exist)

Live AASA verification is **blocked** until a real domain and certificates exist.
When they do:

1. Enable Associated Domains on App IDs; ship a **signed** build with `applinks:`
   entitlements pointing at that domain.
2. Publish AASA at `/.well-known/apple-app-site-association` (requirements above).
3. Install the signed build on a physical device (or Mac for macOS app ID).
4. Open a matching HTTPS URL (Notes / Safari / Messages). System should offer
   the app; opening must hit `handleDeepLink` after any HTTPS→command mapping.
5. Confirm membership fail-closed still applies (wrong org id does not elevate).
6. Record the run in [associated-domains-aasa.md](../evidence/associated-domains-aasa.md)
   (empty until you do this for real).

Diagnostics (device / developer tools):

- Settings → Developer → **Associated Domains Development** (when available) or
  Console logs for `swcd` / universal-link failures.
- [Apple CDN](https://app-site-association.cdn-apple.com/a/v1/app.example.com)
  (replace host) — confirms what Apple cached, not a pass by itself.

Local code proof (custom scheme only — **not** live association):

```bash
cd clients/apple/Packages/KSeFKit
swift test --filter DeepLinkRouterTests
```

## Failure modes

| Symptom | Likely cause | What to check |
|---|---|---|
| Link opens in Safari only | No AASA match, entitlement missing, or unsigned build | App ID capability; `applinks:` entitlement; signed install |
| AASA fetch fails | Redirect, wrong content-type, HTTP only, 404 | `curl -fsSI` on well-known URL; TLS cert chain |
| Wrong app opens / no app | `appID` Team ID or bundle mismatch | Identifier page; AASA `appID` string |
| Stale paths after edit | Apple CDN cache | Wait / change path slightly; re-check CDN URL |
| App opens but no navigation | HTTPS URL not mapped by router (scheme `ksef` only today) | Path parser / universal-link branch; unit tests |
| Org elevation attempt | Malicious link with foreign org id | Membership gate must reject (fail-closed) |
| Community fork “steals” official links | Shared domain / appIDs | Community builds use **own** domain + Team ID + bundle IDs |

## Explicit non-claims

- Runbook existence ≠ live universal links proven.
- Custom-scheme unit tests ≠ Apple association.
- Publishing AASA on a staging host without a signed app entitlement match ≠ Done.
- Filling a private deploy without archiving evidence still leaves the matrix row
  **open** for live association.
- Do **not** mark live universal links complete from this runbook alone.
