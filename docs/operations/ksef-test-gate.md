# KSeF TEST Gate A — offline readiness and live runbook

**Status:** offline unit/fixture hardening and the full **worker wiring seam** are
in place (`try_execute_live_ksef_sync` → auth/export download + per-part
AES-256-CBC decrypt/package/HWM via `ksefolio-ksef-client` +
`ksefolio-ksef-sync`). **Gate A is NOT done** until live KSeF TEST accepts the
pure-Rust XAdES signature and an encrypted export/HWM cycle completes against
MF. The official [TEST certificate guidance](https://github.com/CIRFMF/ksef-api/blob/main/auth/testowe-certyfikaty-i-podpisy-xades.md)
supports a synthetic/random NIP and a self-signed test certificate. The
remaining blocker is an operator-provisioned TEST key plus redacted live
evidence, not a missing PKCS#12 code path.

Mock-transport tests prove: no credentials/env → `skipped`/`no_credentials`; mock success → checkpoint advances + invoices upserted; mock network failure → failed run, HWM unchanged. That is **not** Gate A evidence.

## Exact environment variables

| Variable | Required | Purpose |
|---|---|---|
| `KSEFOLIO_KSEF_ENV` | yes | `test` \| `demo` \| `prd` — without this the worker stays on honest `skipped`/`no_credentials` |
| `KSEFOLIO_KSEF_TEST_NIP` | yes for Gate A | Synthetic/random TEST context NIP (organization `nip` is used when unset); never use a real taxpayer identifier |
| `KSEFOLIO_ALLOW_SOFTWARE_KEYS` | yes for this TEST gate | Explicitly enables the TEST-only `local_encrypted` provider; not an approved production custody setting |
| `KSEFOLIO_LOCAL_SIGNING_KEY_PATH` / `KSEFOLIO_LOCAL_KEY_PATH` | yes | KSeFolio V2 sealed local key created by `provision-ksef-credential` |
| `KSEFOLIO_LOCAL_SIGNING_KEY_PASSPHRASE_FILE` / `KSEFOLIO_LOCAL_KEY_PASSPHRASE_FILE` | yes | Owner-only (`0600`) file containing the sealed-key passphrase |
| `KSEFOLIO_LOCAL_KEY_REF` | yes | Must match the registered provider key reference; default `local-encrypted` |
| `KSEFOLIO_DATABASE_URL` | yes for durable run | Postgres for sessions / checkpoints / jobs |

## Worker seam (not Gate A)

Provision the certificate and start the worker exactly as documented in
[ksef-authentication.md](ksef-authentication.md). With
`KSEFOLIO_KSEF_ENV` set and an active `ksef_credentials` row
(`local_encrypted` + sealed-key env), the `ksef.sync` job attempts live
auth+export and updates checkpoints. Missing env or credentials → `skipped` /
`no_credentials`. Transport failures → `failed` sync run, HWM not advanced.

## Steps after provisioning a TEST-only key

```bash
cd server
cargo test -p ksefolio-ksef-xades -p ksefolio-ksef-client -p ksefolio-ksef-sync -p ksefolio-persistence
export KSEFOLIO_KSEF_ENV=test
export KSEFOLIO_KSEF_TEST_NIP="__________"
export KSEFOLIO_ALLOW_SOFTWARE_KEYS=true
export KSEFOLIO_LOCAL_SIGNING_KEY_PATH="$HOME/.config/ksefolio/credentials/test-auth.sealed"
export KSEFOLIO_LOCAL_SIGNING_KEY_PASSPHRASE_FILE="$HOME/.config/ksefolio/credentials/sealed-key.passphrase"
export KSEFOLIO_LOCAL_KEY_REF=local-encrypted
# start the worker and enqueue a ksef.sync run
```

## Still blocked on live KSeF TEST

- Official acceptance of pure-Rust AuthTokenRequest 2.1 XAdES
- Self-signed TEST certificate behavior and any TEST chain/OCSP observations
- Live 429 under MF rate limits
- Encrypted multipart export acceptance and package bytes from the real MF TEST service
- End-to-end HWM oracle against PermanentStorage truncation

Do **not** mark Gate A complete until a redacted live report exists.
