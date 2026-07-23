# Continuous integration

Pull-request and branch CI uses two workflows under `.github/workflows/`:

| Workflow | Runner | Required checks |
| --- | --- | --- |
| `rust.yml` | `ubuntu-latest` | `cargo fmt --check`, `clippy -D warnings`, `cargo test --workspace` against a PostgreSQL 17 service |
| `apple.yml` | `macos-latest` | `swift test` in `clients/apple/Packages/KSeFKit` |

Permissions are `contents: read`. Actions are pinned to commit SHAs (policy:
[actions-pinning.md](actions-pinning.md)). No repository secrets and no KSeF
TEST/PROD credentials are required.

### Apple app schemes

Unsigned `xcodebuild` for iOS/macOS/Widgets app schemes is **not** a required CI
gate (flaky without provisioning). Build those locally with XcodeGen after
`clients/apple/project.yml` changes.

### Local equivalents

```bash
# Rust (create DB once: createdb ksef_test)
cd server
export KSEFOLIO_TEST_DATABASE_URL=postgres://localhost/ksef_test
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace

# Swift package
cd clients/apple/Packages/KSeFKit && swift test
```

### Not CI: libFuzzer targets

`server/fuzz/` (FA(3) XML, CAMT/MT940/CSV, archive unpack) requires nightly and
`cargo-fuzz`. Seed inputs and run instructions are in
[`server/fuzz/README.md`](../../server/fuzz/README.md). Stable workspace tests
include `*_fuzz_smoke` no-panic coverage; scheduled/main-branch fuzz runs are
design §24.2, not a required PR check.

Community Docker Compose is documented in
[community-compose.md](community-compose.md).

### Not CI: engineering perf smoke

`scripts/perf-smoke.sh` runs concurrent local `GET /health/ready` (p50/p95/fail
count) and, with a token, times `GET /v1/invoices?limit=100` and
`GET /v1/dashboard` against the backend §23 engineering p95 target (300 ms).
It is documented in the [runbook](runbook.md#engineering-performance-smoke) and
must **not** be added as a required workflow check.

### Not CI: engineering chaos smoke stub

`scripts/chaos-smoke.sh` restarts (or `SIGTERM`s) community Compose
`ksefolio-api`, waits for `/health/ready`, and reports recovery elapsed seconds.
Documented in the [runbook](runbook.md#engineering-chaos-smoke-stub). Must
**not** be a required workflow check and does **not** close Gate E chaos.

### Not CI: OpenSSF Scorecard (optional / manual)

[`.github/workflows/scorecard.yml`](../../.github/workflows/scorecard.yml) runs
only on `workflow_dispatch`. Documented in
[openssf-scorecard.md](openssf-scorecard.md); evidence slot
[scorecard.md](../evidence/scorecard.md). Must **not** be a required workflow
check. A green or published Scorecard run is **not** a Scorecard pass, Gate F,
or SLSA.

### Not CI: Actions SHA-pinning policy (docs only)

Third-party `uses:` lines must be full commit SHAs — see
[actions-pinning.md](actions-pinning.md) and inventory evidence
[actions-pinning.md](../evidence/actions-pinning.md) (**Partial**, not Gate F).
Policy docs + inventory alone are **not** a Gate F / SLSA L3 pass and are
**not** a required workflow check.

### Not required: CodeQL SAST sketch (Partial)

[`.github/workflows/codeql.yml`](../../.github/workflows/codeql.yml) runs CodeQL
on Rust under `server/` (push/PR/`workflow_dispatch`/weekly). Documented in
[scorecard-remediation.md](scorecard-remediation.md); evidence notes on
[scorecard.md](../evidence/scorecard.md). Must **not** be a required workflow
check. A green CodeQL run is **not** a Scorecard pass, Gate F, or SLSA.
**Language ceiling:** Swift (`clients/apple`) is not analyzed in this sketch.
Scorecard `SAST` only after the workflow is on the **default branch**.
