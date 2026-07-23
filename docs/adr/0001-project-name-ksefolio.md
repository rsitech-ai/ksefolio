# ADR 0001: Use KSeFolio as the Public Project Name

- **Status:** Accepted
- **Date:** 2026-07-21
- **Decision owners:** Rafal Sikora / RSI Tech

## Context

The project needs one public identity for the Rust server, native Apple applications, documentation, package names, release artifacts, and open-source community. The name should be understandable in Poland, usable internationally, searchable, short enough for application chrome, and distinct from the official KSeF service.

## Decision

Use **KSeFolio** as the public project and product name.

Use these identifiers unless a platform imposes a different format:

```text
Product name:             KSeFolio
Repository slug:          ksefolio
Rust package prefix:      ksefolio-
Primary server binary:    ksefolio-server
Administration CLI:       ksefolioctl
Swift module prefix:      KSeFolio
Default Docker image:     ghcr.io/<owner>/ksefolio
Documentation site title: KSeFolio Documentation
```

The concise public description is:

> Open-source KSeF invoice and settlement intelligence for Polish businesses.

The longer description is:

> KSeFolio synchronizes KSeF invoices, preserves source records, reconciles settlement evidence, and provides native macOS and iPhone workflows without allowing AI to become the financial authority.

Every public surface that could imply government endorsement must include a visible non-affiliation statement:

> KSeFolio is an independent open-source project and is not affiliated with or endorsed by the Polish Ministry of Finance or the National Revenue Administration.

## Rationale

“KSeFolio” combines the recognized KSeF domain with “folio,” communicating an organized collection of documents and financial records. The name works for both the hosted product and the open-source project, and it does not constrain the architecture to one client platform or one deployment model.

## Consequences

- Product-facing Swift targets use `KSeFolio` rather than generic `KSeF` names.
- Backend crates use the `ksefolio-` prefix.
- KSeF protocol and schema types retain official names where accuracy requires them.
- Community bundle identifiers use `dev.ksefolio.community`; the RSI Tech
  direct macOS release uses `ai.rsitech.ksefolio.macos`.
- Trademark review and Apple distribution-name reservation remain separate
  legal/platform gates and are not asserted by this ADR.
- A future rename requires a new ADR and a compatibility plan for package names, image tags, deep links, and persisted identifiers.

## Rejected alternatives

- **KSeFlow:** descriptive but too narrowly associated with cash flow and visually easy to confuse with an official KSeF utility.
- **SaldoScope:** broader but less immediately connected to the Polish KSeF problem and built from two heavily used financial terms.
- **KSeF Ledger:** clear but generic, difficult to own as a community identity, and potentially more official-sounding.
- **LedgerFox:** rejected because active businesses and invoice products already use the name.
