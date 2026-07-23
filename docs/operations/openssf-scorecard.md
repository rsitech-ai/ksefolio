# OpenSSF Scorecard

OpenSSF Scorecard is an advisory signal for the public repository. It is not a
substitute for code review, tests, release signing, or a threat model, and it
is not a required pull-request check for KSeFolio.

Official documentation:

- [OpenSSF Scorecard](https://github.com/ossf/scorecard)
- [Scorecard checks](https://github.com/ossf/scorecard/blob/main/docs/checks.md)

## Run against the public repository

Use a pinned Scorecard release and record its version:

```bash
scorecard version
scorecard --repo=github.com/rsitech-ai/ksefolio --show-details
```

For authenticated GitHub API access, set `GITHUB_AUTH_TOKEN` in the shell
without printing it:

```bash
export GITHUB_AUTH_TOKEN="$(gh auth token)"
scorecard --repo=github.com/rsitech-ai/ksefolio --show-details
```

Do not commit the token or raw output that contains private workstation paths.
Record the public commit, UTC time, Scorecard version, reviewed warnings, and
overall result in [the evidence slot](../evidence/scorecard.md).

The optional
[`scorecard.yml`](../../.github/workflows/scorecard.yml) workflow is
manually dispatched. Treat a published result as advisory until a maintainer
reviews each warning.

## Repository-specific review

Prioritize:

- `Security-Policy`, `License`, `Code-Review`, and `Branch-Protection`;
- `Pinned-Dependencies`, `Dangerous-Workflow`, and `Token-Permissions`;
- `Dependency-Update-Tool`, `SAST`, `Fuzzing`, and `Vulnerabilities`;
- `Signed-Releases`, `Packaging`, and `Binary-Artifacts`.

KSeFolio already supplies `SECURITY.md`, Apache-2.0 licensing, CODEOWNERS,
Dependabot, Rust CodeQL, local fuzz targets, digest-pinned container bases, and
full-SHA third-party Action references. The public default branch, branch
rules, review history, and first signed release still need to exist before the
corresponding remote checks can be evaluated honestly.

See [Scorecard remediation](scorecard-remediation.md) and
[Actions pinning](actions-pinning.md).
