# Server fuzz targets (design §15 / §24)

LibFuzzer targets for untrusted parsers. Requires a **nightly** toolchain and
[`cargo-fuzz`](https://github.com/rust-fuzz/cargo-fuzz):

```bash
rustup toolchain install nightly
cargo install cargo-fuzz
```

These targets are **not** part of the main `server/` workspace (stable CI). A
**small curated** seed corpus lives under `seeds/` (hostile/minimal fixtures —
not a dumped libFuzzer corpus). Runtime discoveries go to gitignored `corpus/`.

## Targets

| Target | Exercises |
| --- | --- |
| `fa3_xml` | FA(3) invoice XML bounds; DTD/`<!ENTITY` still rejected |
| `bank_parsers` | CAMT.053 / MT940 / CSV; CAMT DTD rejection |
| `archive_unpack` | ZIP/tar.gz unpack + entry-name path traversal rejection |

## Run

From `server/`:

```bash
# Copy committed seeds into the gitignored runtime corpus (do not fuzz directly
# against fuzz/seeds/ — libFuzzer will write discoveries there).
for t in fa3_xml bank_parsers archive_unpack; do
  mkdir -p "fuzz/corpus/$t"
  cp -n "fuzz/seeds/$t/"* "fuzz/corpus/$t/" 2>/dev/null || true
done

# Short smoke (≈30s each)
cargo +nightly fuzz run fa3_xml -- -max_total_time=30
cargo +nightly fuzz run bank_parsers -- -max_total_time=30
cargo +nightly fuzz run archive_unpack -- -max_total_time=30

# Build only
cargo +nightly fuzz build
```

Stable CI still covers no-panic smoke via crate tests (`*_fuzz_smoke`).
