# APNs live delivery evidence

**Status:** template only — **not a pass**. Live `.p8` delivery against Apple is
**unproven / blocked on operator credentials** until this page is filled from a
real sandbox or production send.

Empty fields mean **no archived live delivery**. Do **not** treat this stub as
Gate completion. Never commit AuthKey `.p8` material, full device tokens, or
provider JWTs.

| Related | Path |
|---|---|
| Setup runbook | [apns-setup.md](../operations/apns-setup.md) |
| Compose env summary | [community-compose.md](../operations/community-compose.md) |
| Provider code | `server/crates/notifications/src/apns.rs` |
| Unit / redaction tests | `cargo test -p ksefolio-notifications` |
| Spec coverage matrix | [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md) |

## Preconditions checklist (ops)

- [ ] Apple APNs auth key created (`.p8` held outside the repo)
- [ ] Worker env set: `KSEFOLIO_APNS_KEY_PATH`, `KSEFOLIO_APNS_KEY_ID`, `KSEFOLIO_APNS_TEAM_ID`, `KSEFOLIO_APNS_BUNDLE_ID` (or `KSEFOLIO_APNS_TOPIC`)
- [ ] Sandbox vs production chosen (`KSEFOLIO_APNS_PRODUCTION`) and matches the app build
- [ ] Physical device enrolled; `device_sessions.push_token` present (value not pasted here)
- [ ] Worker draining `notification.dispatch` outbox

## Results (fill only from a real Apple send)

| Field | Value |
|---|---|
| Environment (sandbox / production) | _empty_ |
| Git SHA (server / worker binary) | _empty_ |
| When (UTC) | _empty_ |
| Bundle id / APNs topic | _empty_ |
| Key ID (public id only — not the `.p8`) | _empty_ |
| Team ID | _empty_ |
| Device session id (UUID, not token) | _empty_ |
| Notification event id | _empty_ |
| Outbox id + `published_at` | _empty_ |
| `notification_deliveries` provider / status | _empty_ |
| APNs HTTP status / reason (if any) | _empty_ |
| Device observed banner (yes/no) | _empty_ |
| Operator | _empty_ |
| Claimed live delivery | **none** — do not fill until criteria met |

## Redacted log / SQL excerpts

Paste only redacted snippets (token middle omitted). Leave blank if not run.

```
_empty_
```

## Remaining

| Item | Status |
|---|---|
| APNs HTTP/2 provider + outbox (code) | **Done** (unit; fixture key) |
| Ops setup runbook | **Done** ([apns-setup.md](../operations/apns-setup.md)) |
| Live sandbox delivery with real `.p8` | **Open** / blocked on credentials |
| Live production delivery | **Open** / blocked on credentials |
| This evidence archive | **Empty** (not a pass) |

**Do not mark live APNs delivery complete** from the runbook or unit tests alone.
