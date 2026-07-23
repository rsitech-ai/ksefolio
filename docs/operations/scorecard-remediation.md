# Scorecard remediation

Run Scorecard against public `main` before assigning priorities. Old
private-branch scores were removed because they do not represent the curated
public history.

| Check | Repository action |
|---|---|
| Branch-Protection | Require pull requests, review conversations, and linear history on `main`; add required approvals when an independent reviewer is available |
| Code-Review | Merge release work through a reviewed PR and keep CODEOWNERS current |
| Security-Policy | Keep `SECURITY.md`, the private advisory path, and `info@rsitech.ai` current |
| License | Keep the standard Apache-2.0 `LICENSE`, `NOTICE`, REUSE metadata, and dependency notices |
| Dependency-Update-Tool | Keep focused weekly Cargo and GitHub Actions Dependabot updates; do not group unrelated major upgrades |
| SAST | Keep Rust CodeQL enabled; evaluate a supported Swift SAST lane separately |
| Pinned-Dependencies | Keep GitHub Actions on full commit SHAs and container bases on immutable digests |
| Vulnerabilities | Triage each advisory as fixed, not affected, or accepted with owner, rationale, and review date |
| Signed-Releases | Publish checksums, SBOMs, signatures or attestations, and verification instructions with each release |

After remediation, rerun Scorecard, review all warnings, and update
[the evidence slot](../evidence/scorecard.md). A better numeric score alone is
not Gate F.
