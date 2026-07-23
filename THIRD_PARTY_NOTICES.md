# Third-party software

KSeFolio depends on open-source Rust crates and Swift packages. Dependencies
are resolved through `server/Cargo.lock` and Swift `Package.resolved` files;
their authors retain their respective copyrights and licenses.

The repository also pins the following Ministry of Finance interoperability
artifacts so builds and contract tests do not depend on the network:

- `server/openapi/ksef/2.6.1/openapi.json`
- `server/schemas/auth-token-request/2.1/AuthTokenRequest.xsd`
- `server/schemas/fa3/FA_3.xsd`

They are derived from the official
[CIRFMF KSeF API repository](https://github.com/CIRFMF/ksef-api), licensed
under the MIT License:

> Copyright (c) 2025 Ministerstwo Finansów

The complete license text is in `LICENSES/MIT.txt`; refresh sources and digest
pins are documented in `docs/operations/ksef-contract-update.md`.

No third-party source libraries or binary frameworks are committed to the
repository. A release must include generated Rust and Apple software bills of
materials alongside `LICENSE`, `NOTICE`, and `SHA256SUMS`. Use:

```bash
./scripts/generate-sbom.sh
./scripts/generate-apple-sbom.sh
```

The generated SBOMs are inventories, not legal conclusions. If a future change
vendors an asset or source file, add its copyright, license, source URL, and
required notice here before merge.
