# Contributing

Thank you for contributing to KSeFolio, an Apache-2.0 project maintained by
RSI Tech. Every commit requires Developer Certificate of Origin sign-off:

```bash
git commit -s
```

## Setup

- Rust stable toolchain for `server/`.
- Xcode 26 (stable) for `clients/apple/`. No Apple Developer account is needed
  for package tests: `cd clients/apple/Packages/KSeFKit && swift test`.
- The backend binary is `ksefolio-server`:
  `cargo run --manifest-path server/Cargo.toml --bin ksefolio-server`.

## Fuzzing (design §15 / §24)

LibFuzzer targets for FA(3) XML, bank parsers (CAMT/MT940/CSV), and archive
path traversal live under `server/fuzz/` (nightly + `cargo-fuzz`; not part of
stable CI). See [`server/fuzz/README.md`](server/fuzz/README.md).

```bash
cd server
for t in fa3_xml bank_parsers archive_unpack; do
  mkdir -p "fuzz/corpus/$t"
  cp -n "fuzz/seeds/$t/"* "fuzz/corpus/$t/" 2>/dev/null || true
done
cargo +nightly fuzz run fa3_xml -- -max_total_time=30
cargo +nightly fuzz run bank_parsers -- -max_total_time=30
cargo +nightly fuzz run archive_unpack -- -max_total_time=30
```

Stable `cargo test --workspace` includes no-panic `*_fuzz_smoke` tests.


## Dependency policy / cargo-deny (design §26)

Local license, advisory, ban, and source checks for the Rust workspace live in
[`server/deny.toml`](server/deny.toml). Prefer the wrapper (skips cleanly when
`cargo-deny` is missing):

```bash
./scripts/cargo-deny-check.sh
# or: cd server && cargo deny check
```

Install when needed: `cargo install --locked cargo-deny`. This is an
**engineering** gate — not required PR CI yet (do not claim SLSA / Gate F).


## License / REUSE

Source is licensed under `Apache-2.0`. The root [`LICENSE`](LICENSE),
[`NOTICE`](NOTICE), canonical [`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt),
and tree-level [`REUSE.toml`](REUSE.toml) declaration are authoritative.

Local check:

```bash
./scripts/license-headers-check.sh
```

Optional full lint runs when the [REUSE](https://reuse.software/) CLI is
installed. New standalone files may carry an Apache-2.0 SPDX license header;
`REUSE.toml` covers the project tree.

## Secret scan

Local ripgrep hygiene check for PEM private keys, AWS access key IDs, Apple
`.p8` / PKCS#8 material, and connection strings that embed passwords:

```bash
./scripts/secret-scan.sh
```

Excludes `.git`, `target`, `.build`, `Generated`, and fuzz corpus/artifacts.
Exits `1` on hits. Synthetic local placeholders (e.g. `ksefolio:ksefolio`,
`development-only-password`) are ignored; real secrets must never be committed.

## Rules

- The Rust backend is the sole financial authority. Client changes must not
  introduce paths where local or AI-generated state becomes authoritative.
- All fixtures are synthetic. Never commit real invoice, bank, or identity data.
- Never commit signing certificates, provisioning profiles, APNs keys, or
  production identifiers.
- API changes go through `contracts/public-api.openapi.yaml` first; generated
  code is never edited by hand.
- Security, persistence, API contract, and AI/model changes require maintainer
  review (see CODEOWNERS) and, for significant changes, an RFC in `docs/adr/`.
- Public support questions belong in GitHub Discussions or Issues when enabled.
  Private, conduct, and security-sensitive reports go to `info@rsitech.ai`.
