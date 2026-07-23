# APNs setup (KSeFolio worker)

Honest operator runbook for live Apple Push Notification service delivery.
Companion: short env table in [community-compose.md](community-compose.md);
evidence slot [apns-live-delivery.md](../evidence/apns-live-delivery.md).

> **This document is not a pass.** Unit tests exercise JWT shape + opaque
> payloads with a throwaway P-256 fixture. **Live delivery against Apple is
> unproven** until an operator mounts a real AuthKey `.p8` and fills the
> evidence template. Never commit `.p8` files, key IDs paired with private
> material, or device tokens into the repository.

## What is already in tree

| Piece | Location |
|---|---|
| Live HTTP/2 provider (ES256 JWT from `.p8`) | `server/crates/notifications/src/apns.rs` |
| Default community provider (logs redacted token + event ID) | `LoggingPushProvider` in `server/crates/notifications/src/provider.rs` |
| Env selection | `push_provider_from_env()` — APNs only when `KSEFOLIO_APNS_KEY_PATH` is set and readable |
| Worker drain loop | `drain_notification_outbox` in `server/apps/server/src/main.rs` |
| Outbox topic | `notification.dispatch` (`server/crates/persistence/src/notifications.rs`) |
| Device token storage | `device_sessions.push_token` via `POST /v1/devices` (`pushToken`) |
| Apple client registration | `PushRegistrationController` (iOS; simulator/unsigned often has no token) |
| Opaque payload | `NotificationEnvelope::to_apns_json` — `eventID` / `category` / `routeToken` + generic `loc-key` only |

Compose: set the env vars on **`ksefolio-worker`** (the API process does not send APNs). Mount the `.p8` as a secret/volume; do not bake it into the image.

## Create an Apple APNs auth key

1. Sign in to [Apple Developer](https://developer.apple.com/account) → **Certificates, Identifiers & Profiles** → **Keys**.
2. Create a key with **Apple Push Notifications service (APNs)** enabled.
3. Download **`AuthKey_XXXXXXXXXX.p8` once** (Apple will not re-issue the file). Store it outside the repo (ops secret store / sealed volume).
4. Record:
   - **Key ID** (10 characters) — shown next to the key
   - **Team ID** — Membership / Account
   - **Bundle ID** of the app that will receive pushes (must match the signed app’s topic)

Community / independent builds use **their own** bundle ID, team, and APNs key — never reuse official product credentials in a public fork.

## Required environment

Unset `KSEFOLIO_APNS_KEY_PATH` (or empty) → worker uses `LoggingPushProvider` and never calls Apple. That is the community Compose default.

| Variable | Required | Meaning |
|---|---|---|
| `KSEFOLIO_APNS_KEY_PATH` | yes (to enable live APNs) | Absolute path to `AuthKey_XXXXX.p8` inside the worker container/host |
| `KSEFOLIO_APNS_KEY_ID` | when key path set | 10-char Apple key id (`kid` in JWT header) |
| `KSEFOLIO_APNS_TEAM_ID` | when key path set | Apple Developer Team ID (`iss` claim) |
| `KSEFOLIO_APNS_BUNDLE_ID` | when key path set | App bundle id / APNs topic |
| `KSEFOLIO_APNS_TOPIC` | alternative to bundle id | Accepted if `KSEFOLIO_APNS_BUNDLE_ID` is unset/empty |
| `KSEFOLIO_APNS_PRODUCTION` | no | `true` / `1` / `yes` → `api.push.apple.com`; anything else → sandbox |

If the key path is set but the file is missing, or companion vars are absent, provider construction fails with `PushError::NotConfigured` (worker will not silently pretend APNs works).

Example Compose fragment (illustrative paths only — **no real key material**):

```yaml
# under ksefolio-worker environment / secrets
KSEFOLIO_APNS_KEY_PATH: /run/secrets/AuthKey_XXXXXXXXXX.p8
KSEFOLIO_APNS_KEY_ID: XXXXXXXXXX
KSEFOLIO_APNS_TEAM_ID: YYYYYYYYYY
KSEFOLIO_APNS_BUNDLE_ID: app.example.ksefolio
# omit or false for development builds talking to sandbox
# KSEFOLIO_APNS_PRODUCTION: "true"
```

**ponytail:** provider JWT is cached ~50 minutes in-process (Apple allows 60m). Ceiling: no shared cache across worker replicas; upgrade to a shared token store if Apple rate-limits concurrent minting.

## Sandbox vs production

| Build / token source | `KSEFOLIO_APNS_PRODUCTION` | Host |
|---|---|---|
| Xcode debug / development provisioning | unset / false | `api.sandbox.push.apple.com` |
| App Store / TestFlight / production provisioning | `true` | `api.push.apple.com` |

Mismatch (production token → sandbox host, or reverse) commonly yields APNs `BadDeviceToken` / `410`. The topic (`apns-topic` header) must match the app’s bundle id. Unit tests assert sandbox host when `production: false`.

## Verify registration (device → API)

Without a real device token, live APNs cannot succeed even with a valid `.p8`.

1. Enroll / sign in on a **physical iOS device** with Push Notifications capability and a matching bundle id.
2. Grant notification permission; confirm `PushRegistrationController` receives a device token (simulator / unsigned builds often fail registration — expected).
3. Confirm the session stored the token (API `POST /v1/devices` with `pushToken`, or inspect `device_sessions.push_token` for that session — treat the value as secret).
4. Optional API smoke (integration style): update devices with a stand-in token string; that proves persistence only, **not** Apple delivery.

## Verify outbox send (worker → APNs)

1. Configure worker with the env table above; restart `ksefolio-worker`.
2. Confirm provider selection: with key path set, provider name recorded on deliveries is `apns`; without it, logs show `logging` and **no** Apple HTTP.
3. Trigger a notification event that enqueues `notification.dispatch` (product flows that call `enqueue_in_tx` — e.g. sync/reconciliation paths that create notification events).
4. Wait for the worker poll loop to claim outbox rows (`claim_notification_outbox`) and fan out to `org_push_devices`.
5. Success signals:
   - Row in `notification_deliveries` with `provider = 'apns'` and `status = 'sent'`
   - Outbox row `published_at` set
   - Device shows a **generic** localized alert (title/body loc keys only); opening fetches detail via authorized notification API — APNs must not contain NIP, IBAN, amounts, or invoice numbers
6. Record the run in [apns-live-delivery.md](../evidence/apns-live-delivery.md) (empty until you do this for real).

Local code proof (not live Apple):

```bash
cd server
cargo test -p ksefolio-notifications
```

## Failure modes

| Symptom | Likely cause | What to check |
|---|---|---|
| Logs only; `provider=logging` | Key path unset | Worker env; Compose service is **worker**, not API |
| Startup / drain `NotConfigured` | Path not a file, or missing key id / team / topic | Mount path, permissions, env completeness |
| `invalid APNs .p8 key` | Corrupt PEM / wrong file | Re-download key; ensure PKCS#8 EC PEM |
| HTTP 403 / `InvalidProviderToken` | Wrong key id, team id, or revoked key | Apple Keys page; JWT `kid`/`iss` |
| `BadDeviceToken` / 410 | Sandbox↔production mismatch, stale token, wrong app | `KSEFOLIO_APNS_PRODUCTION`, re-register device, topic vs bundle id |
| `TopicDisallowed` / similar | Topic not enabled for key / wrong bundle | APNs key capabilities; `KSEFOLIO_APNS_BUNDLE_ID` |
| Outbox stuck unpublished | Worker down, claim errors, no devices | Worker logs; `device_sessions.push_token`; org membership |
| Delivery `failed` with reason in DB | Apple non-2xx | `notification_deliveries.last_error`; APNs JSON `reason` |
| No token on device | Simulator / denied permission / missing entitlement | Physical device + Push capability |
| Privacy regression | Financial fields in push body | Must remain opaque — see `tests/apns.rs` redaction checks |

Do **not** paste full device tokens, JWTs, or `.p8` contents into tickets, evidence files, or chat. Redact to the same style as `LoggingPushProvider` (`abcd…mnop`).

## Explicit non-claims

- Runbook existence ≠ live delivery proven.
- Unit/integration tests with fixture keys ≠ Apple acceptance.
- Logging provider success ≠ push reached a phone.
- Filling ops env in a private deploy without archiving evidence still leaves the matrix row **open** for live `.p8` delivery.
