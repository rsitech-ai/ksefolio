# KSeF 2.6.1 Compatibility Matrix (stub)

| Capability | Unit / fixture coverage | Live KSeF TEST |
|---|---|---|
| OpenAPI pin + SHA-256 | `ksefolio-ksef-contract` | Required for Gate A |
| AuthTokenRequest 2.1 namespace | `ksefolio-ksef-xades` builder | Required |
| Pure-Rust XAdES digest/signature structure | `ksefolio-ksef-xades` round-trip | Required (acceptance by TEST) |
| HTTP 429 `Retry-After` | `ksefolio-ksef-client` | Required |
| `X-System-Warning` capture | `ksefolio-ksef-client` | Required |
| Export PermanentStorage HWM request shape | `ksefolio-ksef-client` | Required |
| HWM truncated vs complete continuation | `ksefolio-ksef-sync` | Required |
| Per-role checkpoints + advisory lock model | `ksefolio-ksef-sync` | Required with jobs |

**Blocked without TEST credentials:** challenge → XAdES submit → redeem → encrypted export download → package processing against the live oracle.
