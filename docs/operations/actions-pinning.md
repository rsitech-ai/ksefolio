# GitHub Actions pinning (Gate F / SLSA L3 sketch)

Partial Plan 05 / Gate F supply-chain documentation. This page is the
**policy** for pinning third-party GitHub Actions by **full commit SHA**, plus
how operators verify and refresh those pins.

It is a **runbook / sketch**, not a Scorecard pass, not Gate F, and not an
SLSA claim. Pinning Actions alone does **not** satisfy SLSA L3 (hardened
builders + Scorecard **pass** + non-falsifiable provenance remain open).

**Do not claim Gate F / SLSA L3** from this policy alone. Archive any audit
notes in [docs/evidence/actions-pinning.md](../evidence/actions-pinning.md)
when you deliberately review pins.

Related:

- Evidence slot (fresh public audit pending; **not** a pass): [actions-pinning.md](../evidence/actions-pinning.md)
- Scorecard sketch: [openssf-scorecard.md](openssf-scorecard.md)
- Release provenance (SLSA-ish): [release-provenance.md](release-provenance.md)
- CI overview: [ci.md](ci.md)
- Gate F overview: [gate-f-release.md](../evidence/gate-f-release.md)
- Workflows: [`.github/workflows/`](../../.github/workflows/)

## Policy

1. **Third-party Actions** (`uses: owner/name@…`) MUST be pinned to a **full
   40-character commit SHA**, not a floating tag (`@v4`) or branch
   (`@main`).
2. Keep a **human tag comment** next to the SHA so Dependabot / reviewers know
   the intended release, e.g.:

   ```yaml
   uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2
   ```

3. Prefer official / widely reviewed Actions. New Actions need a one-line
   justification in the PR that introduces them.
4. First-party `run:` scripts and in-repo composite actions are out of scope
   for this SHA rule (they move with the commit under review).
5. This policy is **documentation + current workflow practice**. It is **not**
   required PR CI and must **not** block merges for Gate F sketch work (user
   ignores required PR CI for this gate).

## Current workflows (already SHA-pinned)

As of this sketch, in-tree workflows already follow the policy. There were
**no** remaining mutable `uses: org/action@vN` tags to convert when this page
landed. Verified pins (commit SHA ↔ release tag):

| Workflow | Action | Tag comment | Commit SHA |
|---|---|---|---|
| `rust.yml`, `apple.yml`, `scorecard.yml`, `codeql.yml` | `actions/checkout` | v4.2.2 | `11bd71901bbe5b1630ceea73d27597364c9af683` |
| `rust.yml`, `codeql.yml` | `dtolnay/rust-toolchain` | master | `2c7215f132e9ebf062739d9130488b56d53c060c` |
| `rust.yml` | `Swatinem/rust-cache` | v2.7.8 | `9d47c6ad4b02e050fd481d890b2ea34778fd09d6` |
| `scorecard.yml` | `ossf/scorecard-action` | v2.4.3 | `4eaacf0543bb3f2c246792bd56e8cdeffafb205a` |
| `scorecard.yml` | `actions/upload-artifact` | v4.6.0 | `65c4c4a1ddee5b72f698fdd19549f0f0fb45cf08` |
| `codeql.yml` | `github/codeql-action/init` | v4.37.3 | `e4fba868fa4b1b91e1fdab776edc8cfbe6e9fb81` |
| `codeql.yml` | `github/codeql-action/analyze` | v4.37.3 | `e4fba868fa4b1b91e1fdab776edc8cfbe6e9fb81` |

Re-verify before trusting this table after any workflow edit.

## How to verify a pin

Resolve the release tag to a commit (peel annotated tags), then compare to the
workflow SHA:

```bash
# Example: actions/checkout@v4.2.2
REPO=actions/checkout
TAG=v4.2.2
OBJ_TYPE=$(gh api "repos/${REPO}/git/ref/tags/${TAG}" --jq .object.type)
OBJ_SHA=$(gh api "repos/${REPO}/git/ref/tags/${TAG}" --jq .object.sha)
if [ "$OBJ_TYPE" = tag ]; then
  COMMIT=$(gh api "repos/${REPO}/git/tags/${OBJ_SHA}" --jq .object.sha)
else
  COMMIT=$OBJ_SHA
fi
echo "$REPO@$TAG -> $COMMIT"
# Compare to the SHA in .github/workflows/*.yml
```

Alternate (clone once, no API rate limits):

```bash
git ls-remote https://github.com/actions/checkout.git "refs/tags/v4.2.2^{}"
# ^{} peels annotated tags to the commit
```

Scan the repo for floating tags (should print nothing under `.github/workflows/`):

```bash
rg -n 'uses:\s+\S+@v[0-9]' .github/workflows || true
```

## How to update a pin

1. Pick the upstream release tag you intend (read release notes / changelog).
2. Resolve its commit SHA with the commands above.
3. Replace the SHA and the `# vX.Y.Z` comment in every workflow that uses it.
4. Open a normal PR (DCO `-s`). Do **not** force-push shared branches.
5. Optionally record the bump in [actions-pinning.md](../evidence/actions-pinning.md)
   when collecting Gate F evidence — still **not** a Scorecard / Gate F pass.

Illustrative (not a live change):

```yaml
# Before (mutable — do not merge this form for third-party Actions)
uses: actions/checkout@v4

# After
uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2
```

## What is NOT claimed

| Claim | Status |
|---|---|
| Org-wide Actions pinning policy written | **Partial** — this sketch |
| In-tree workflows SHA-pinned today | **Yes** for current `uses:` lines (see table); inventory [actions-pinning.md](../evidence/actions-pinning.md) |
| Automated pin-drift CI / required check | **Not configured** (by design for this sketch) |
| Dependabot / Renovate for Action bumps | **Partial** — [`.github/dependabot.yml`](../../.github/dependabot.yml) (`github-actions`, weekly, focused PRs); keep SHA + tag comments on merge; **not** Gate F / Scorecard pass ([scorecard-remediation.md](scorecard-remediation.md)) |
| Scorecard **Pinned-Dependencies** pass archived | **Open** — Dockerfile digests + `downloadThenRun` replacement **Partial** (local check-only **10/10**; **not** Scorecard pass) — see [scorecard.md](../evidence/scorecard.md) |
| SLSA L3 / Gate F | **Still open** |

Matrix status for **Actions pinning sketch** is **Partial**. **Gate F** and
**Scorecard pass** remain open.

## See also

- [OpenSSF Scorecard (sketch)](openssf-scorecard.md) — `Pinned-Dependencies` check
- [Release provenance](release-provenance.md) — SLSA L3 row still lists pinned Actions + Scorecard pass
- [ROADMAP.md](../../ROADMAP.md) — M4 / M5 supply-chain gates
- [spec-coverage-matrix.md](../architecture/spec-coverage-matrix.md)
