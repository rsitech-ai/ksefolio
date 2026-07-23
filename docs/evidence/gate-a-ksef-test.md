# Gate A — live KSeF TEST evidence

**Status:** blocked on external live proof — **no live run recorded**

Checklist for an official MF KSeF **TEST** accept of pure-Rust AuthTokenRequest
2.1 XAdES plus encrypted export / HWM against PermanentStorage. Offline unit
tests, fixtures, and mock-transport sync proofs are **not** Gate A evidence.

Operator runbook: [ksef-test-gate.md](../operations/ksef-test-gate.md).

The official [TEST certificate guidance](https://github.com/CIRFMF/ksef-api/blob/main/auth/testowe-certyfikaty-i-podpisy-xades.md)
supports synthetic/random NIP values and self-signed test certificates. Real
taxpayer identifiers and production credentials are neither required nor
permitted for this evidence run. A certificate still needs to be packaged
locally in the format consumed by the test harness and must never be committed.

## Preconditions

- [ ] TEST-only self-signed or MF-issued RSA authentication certificate/key provisioned with `provision-ksef-credential` (never commit)
- [ ] Synthetic/random TEST NIP selected (never use a real taxpayer identifier)
- [ ] `KSEFOLIO_KSEF_ENV=test` and sealed-key / NIP env vars set per runbook
- [ ] `KSEFOLIO_ALLOW_SOFTWARE_KEYS=true` set only for this controlled TEST path
- [ ] Durable Postgres for sessions / checkpoints / jobs
- [ ] AES-256-CBC multipart export path and live TEST harness pass offline gates

## Live run checklist (fill only after a real TEST run)

- [ ] AuthTokenRequest 2.1 XAdES accepted by KSeF TEST
- [ ] Certificate chain / OCSP behavior on TEST noted (redacted)
- [ ] Encrypted export download completed; package bytes from MF
- [ ] HWM advanced; truncation / oracle behavior recorded
- [ ] Rate-limit (429) observation noted if encountered
- [ ] Redacted compatibility / sync report archived (path or link below)

## Results

| Field | Value |
|---|---|
| Run date (UTC) | _empty — blocked on implementation/live proof_ |
| Git SHA | _empty_ |
| KSeF env | `test` (intended) |
| NIP (redacted) | _empty_ |
| Auth / XAdES outcome | _empty_ |
| Export / HWM outcome | _empty_ |
| Artifact / report link | _empty_ |
| Operator | _empty_ |

**Do not mark Gate A complete** until this table is filled from a live TEST run
and linked from ROADMAP / `release-evidence/`.
