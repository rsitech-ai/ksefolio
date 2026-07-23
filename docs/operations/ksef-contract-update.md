# KSeF Contract Pin Update

Pinned assets live under:

- `server/openapi/ksef/2.6.1/openapi.json` + `SHA256SUMS`
- `server/schemas/auth-token-request/2.1/AuthTokenRequest.xsd` + `SHA256SUMS`
- `server/schemas/fa3/FA_3.xsd` + `SHA256SUMS`

## Refresh OpenAPI

```bash
bash scripts/update_ksef_contract.sh
cd server && cargo test -p ksefolio-ksef-contract --test pinned
```

The MF OpenAPI `info.version` field is currently `v2`. The product pin label remains **2.6.1** (Gate A / compatibility matrix).

## Refresh AuthTokenRequest 2.1 / FA(3)

Download from the official CIRFMF / MF sources, normalize line endings without changing XML content, rewrite `SHA256SUMS`, and re-run pin tests. Do not fetch schemas during normal `cargo build`.

Auth 2.1 source used for the initial pin:

`https://raw.githubusercontent.com/CIRFMF/ksef-api/main/auth/schemy/schemat_auth_v2-1.xsd`

FA(3) source used for the initial pin:

`https://raw.githubusercontent.com/CIRFMF/ksef-api/main/faktury/schemy/FA/schemat_FA(3)_v1-0E.xsd`

## Gate A

Digest pins alone are insufficient. Live KSeF TEST acceptance is required before claiming XAdES/export conformance.
