# Governance

KSeFolio is maintained publicly by RSI Tech. Rafal Sikora is the copyright
owner and current lead maintainer. Project and governance contact:
`info@rsitech.ai`.

## Roles

- **Maintainers** review and merge changes, own releases, and hold final say on
  security, persistence, API contract, and financial-workflow changes.
- **Reviewers** may approve changes in their area; a maintainer merges.
- **Contributors** submit DCO-signed pull requests.

## Decision process

Routine changes: pull request with maintainer review.

Significant changes (public API, persistence schema, security boundaries, AI
providers, model policy): RFC as a pull request adding a document under
`docs/adr/`, open for comment at least one week, accepted by maintainer
consensus.

The lead maintainer may apply a shorter security-embargoed process when public
discussion would expose a vulnerability. The decision and non-sensitive
rationale are documented after coordinated disclosure.

## Non-affiliation

KSeFolio is an independent open-source project and is not affiliated with or
endorsed by the Polish Ministry of Finance or the National Revenue
Administration. "KSeF" refers to the public e-invoicing system this software
integrates with.
