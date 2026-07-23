# Swift OpenAPI Generator spike (design §16)

Incremental generated-client migration beside the hand-written
[`KSeFAPI`](../Sources/KSeFAPI) client.

## Status

| Surface | Role |
| --- | --- |
| `Sources/KSeFAPI` | Shipping boundary for app flows not yet migrated to a generated façade |
| `KSeFOpenAPIGenerated` product | Generated Types/Client + `OpenAPIRuntime` / URLSession transport; production-composed for Overview and financial-detail reads |
| `KSeFOpenAPIMappers` product | Opt-in generated→domain mappers + **façade spike Partial** (twenty-three GET + one report-only POST + **twenty** safe mutating writes through `putClientPolicy` / `requeueDeadLetterJob` / `createCombineAllocations` — write path extended, **not** cutover; hold-outs: credential/auth manage façades, KSeF connection manage, full swap) + **`OpenAPIAuthMiddleware` (`AuthTokenProviding` + `/v1/auth/*` skip)** + **`OpenAPILiveClientFactory` sketch** (forty-four-op offline `OpenAPITestTransport` e2e; content `7ece47a`) + **bank/inbox `nextCursor` nullable** (`16f81aa`) |
| Apps / `KSeFAppSupport` | Links one generated client for Overview, invoice detail, and bank-transaction-by-ID; remaining flows stay hand-written |

Do not delete or replace the hand-written client until generated types reach parity and domain mappers land.

## Mapper smoke (phase 0)

| Generated schema | Domain type | Status |
| --- | --- | --- |
| `Components.Schemas.Money` | `KSeFDomain.Money` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.Problem` | `KSeFAPI.ProblemDetails` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.InvoiceSummary` | `KSeFDomain.InvoiceSummary` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.BankTransactionSummary` | `KSeFDomain.BankTransactionSummary` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.ReconciliationSuggestion` | `KSeFDomain.ReconciliationSuggestion` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.Organization` | `KSeFAPI.OrganizationDTO` | **Done** (unit: decode → map ≡ hand-written decode; no OrganizationSummary in contract) |
| `Components.Schemas.ClientPolicy` | `KSeFAPI.ClientPolicyDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.Device` | `KSeFAPI.DeviceDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.AuditEvent` | `KSeFAPI.AuditEventDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.SyncRun` | `KSeFAPI.SyncRunDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.InvoiceDetail` | `KSeFAPI.InvoiceDetailDTO` | **Done** (unit: decode → map ≡ hand-written decode; nests relation + settlement) |
| `Components.Schemas.OrganizationMember` | `KSeFAPI.OrganizationMemberDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.OrganizationMemberList` | `KSeFAPI.OrganizationMemberListDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses OrganizationMember) |
| `Components.Schemas.DeadLetterJob` | `KSeFAPI.DeadLetterJobDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.KsefConnection` | `KSeFAPI.KsefConnectionDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.KsefConnectionList` | `KSeFAPI.KsefConnectionListDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses KsefConnection) |
| `Components.Schemas.ServerCompatibility` | `KSeFAPI.ServerCompatibilityDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.Bootstrap` | `KSeFAPI.BootstrapDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses Organization / ClientPolicy / ServerCompatibility / InvoiceSummary) |
| `Components.Schemas.NotificationEvent` | `KSeFAPI.NotificationEventDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.InvoicePage` | `KSeFAPI.InvoicePageDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.BankTransactionPage` | `KSeFAPI.BankTransactionPageDTO` | **Done** (unit: decode → map ≡ hand-written decode) |
| `Components.Schemas.ReconciliationInboxPage` | `KSeFAPI.ReconciliationInboxPageDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses ReconciliationSuggestion) |
| `Components.Schemas.SyncRunPage` | `KSeFAPI.SyncRunPageDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses SyncRun) |
| `Components.Schemas.AuditEventPage` | `KSeFAPI.AuditEventPageDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses AuditEvent) |
| `Components.Schemas.DeadLetterJobPage` | `KSeFAPI.DeadLetterJobPageDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses DeadLetterJob) |
| `Components.Schemas.Change` | `KSeFAPI.ChangeDTO` | **Done** (unit: decode → map ≡ hand-written decode; payload oneOf → JSONValue) |
| `Components.Schemas.ChangePage` | `KSeFAPI.ChangePageDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses Change) |
| `Components.Schemas.OrganizationExport` | `KSeFAPI.OrganizationExportDTO` | **Done** (unit: decode → map ≡ hand-written decode; via getMyLatestExport façade stub) |
| `Components.Schemas.DeviceSession` | `KSeFAPI.DeviceSessionDTO` | **Done** (unit: decode → map ≡ hand-written decode; via listSessions façade stub) |
| `Components.Schemas.SessionList` | `KSeFAPI.SessionListDTO` | **Done** (unit: decode → map ≡ hand-written decode; reuses DeviceSession; via listSessions façade stub) |
| `OpenAPIListInvoicesFacade` | call-site → `InvoicePageDTO` | **Partial / spike** — explicit opt-in type; stubbed call-site unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetInvoiceFacade` | call-site → `InvoiceDetailDTO` | **Partial / shipping slice** — production-composed behind app-owned `InvoiceDetailAPI`; mapper, façade, app-boundary, request-scope, clean-launch, and local live-fixture interaction checks pass ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListBankTransactionsFacade` | call-site → `BankTransactionPageDTO` | **Partial / spike** — explicit opt-in type; page mapper + stubbed call-site unit; **`nextCursor` nullable** (live server + hand-written `String?`; null end-cursor test); **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListReconciliationInboxFacade` | call-site → `ReconciliationInboxPageDTO` | **Partial / spike** — explicit opt-in type; page mapper + stubbed call-site unit; **`nextCursor` nullable** (live server + hand-written `String?`; null end-cursor test); **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListSyncRunsFacade` | call-site → `SyncRunPageDTO` | **Partial / spike** — explicit opt-in type; page mapper + stubbed call-site unit; **no** `listDevices` / app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListAuditEventsFacade` | call-site → `AuditEventPageDTO` | **Partial / spike** — explicit opt-in type; page mapper + stubbed call-site + explicit `403` unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListDeadLetterJobsFacade` | call-site → `DeadLetterJobPageDTO` | **Partial / spike** — explicit opt-in type; page mapper + stubbed call-site + explicit `403` unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetClientPolicyFacade` | call-site → `ClientPolicyDTO` | **Partial / spike** — explicit opt-in type; reuses ClientPolicy mapper; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListOrganizationMembersFacade` | call-site → `OrganizationMemberListDTO` | **Partial / spike** — explicit opt-in type; list mapper reuses OrganizationMember; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListKsefConnectionsFacade` | call-site → `KsefConnectionListDTO` | **Partial / spike** — explicit opt-in type; list mapper reuses KsefConnection; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetClientBootstrapFacade` | call-site → `BootstrapDTO` | **Partial / spike** — explicit opt-in type; bootstrap mapper reuses Organization / ClientPolicy / ServerCompatibility / InvoiceSummary (orgs via bootstrap; no `listOrganizations`); stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetDashboardFacade` | call-site → `DashboardOverviewDTO` | **Partial / shipping slice** — production-composed generated Overview; dynamic organization scope, fractional-second dates, bounded failures, and open freshness/certificate-alert response enums covered; remaining response enums and full client cutover open ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetAgingReportFacade` | call-site → `AgingReportDTO` | **Partial / spike** — explicit opt-in type; aging mapper reuses AgingSide / AgingBucket; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetCashFlowReportFacade` | call-site → `CashFlowReportDTO` | **Partial / spike** — explicit opt-in type; cash-flow mapper reuses CashFlowSide / CashFlowBucket; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetNotificationEventFacade` | call-site → `NotificationEventDTO` | **Partial / spike** — explicit opt-in type; reuses NotificationEvent mapper; stubbed call-site + explicit `404` + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetBankTransactionFacade` | call-site → `BankTransactionSummary` | **Partial / shipping slice** — production-composed behind app-owned `BankTransactionAPI`; detail ≡ list-item mapper, façade, app-boundary, request-scope, clean-launch, and local reconciliation-side live-fixture checks pass ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetSyncRunFacade` | call-site → `SyncRunDTO` | **Partial / spike** — explicit opt-in type; reuses SyncRun mapper (same row as list); stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetClientChangesFacade` | call-site → `ChangePageDTO` | **Partial / spike** — explicit opt-in type; page mapper reuses Change (payload oneOf → JSONValue); stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetInvoiceSourceFacade` | call-site → `(Data, String?)` | **Partial / spike** — explicit opt-in type; `HTTPBody` collect + `Content-Disposition` filename; stubbed call-site + explicit `403`/`404` + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetMyLatestExportFacade` | call-site → `OrganizationExportDTO` | **Partial / spike** — explicit opt-in type; reuses OrganizationExport mapper; stubbed call-site + explicit `404` + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIListSessionsFacade` | call-site → `SessionListDTO` | **Partial / spike** — explicit opt-in type; list mapper reuses DeviceSession; stubbed call-site + problem unit; **no** `listDevices` / app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIGetOrganizationExportFacade` | call-site → `OrganizationExportDTO` | **Partial / spike** — explicit opt-in type; reuses OrganizationExport mapper; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIDownloadExportArtifactFacade` | call-site → `(Data, String?)` | **Partial / spike** — explicit opt-in type; zip `HTTPBody` collect / json String→utf8 + optional `Content-Disposition` filename; stubbed call-site + problem unit; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `Components.Schemas.ObjectStoreReconcileReport` | `KSeFAPI.ObjectStoreReconcileReportDTO` | **Done** (unit: decode → map ≡ hand-written decode; via reconcileObjectStore façade stub) |
| `OpenAPIReconcileObjectStoreFacade` | call-site → `ObjectStoreReconcileReportDTO` | **Partial / spike** — explicit opt-in type; report-only POST; stubbed call-site + explicit `403` + problem unit; no `getReconciliationSuggestion`; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIRegisterDeviceFacade` | call-site → `DeviceDTO` | **Partial / spike** — explicit opt-in type; **first mutating write**; request `DeviceRegistrationDTO` → closed platform enum + stubbed call-site + problem unit; write path started, not cutover; **no** app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPIAuthMiddleware` | Bearer (+ optional org) on generated `Client` | **Partial / shipping support** — `AuthTokenProviding` (same as hand-written client) + unauthenticated `/v1/auth/*` skip list; request-scope is captured before token refresh; used by the three shipping generated reads; credential/auth management and full live parity remain open ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| `OpenAPILiveClientFactory` | `Client` + injectable transport (default `URLSessionTransport`) + auth middleware | **Partial / spike** — accepts `AuthTokenProviding` (bearer convenience kept); construct + factory→`listInvoices` / `getClientBootstrap` / `getDashboard` / `registerDevice` / `createManualSettlement` / `enqueueSyncRun` / `revokeSession` / `requeueDeadLetterJob` / `createSplitAllocations` / `createCombineAllocations` / `putClientPolicy` / `confirmSuggestion` / `rejectSuggestion` / `reverseSettlement` / `classifyBankTransaction` / `createBankImport` / `reverseBankImport` / `updateDevice` / `revokeDevice` / `updateClientPolicy` / `createOrganizationExport` / `createDeletionRequest` / `updateOrganizationMemberRole` / `getInvoice` / `listBankTransactions` / `listReconciliationInbox` / `getBankTransaction` / `listSyncRuns` / `getAgingReport` / `listSessions` / `getClientPolicy` / `getNotificationEvent` / `getSyncRun` / `getCashFlowReport` / `listAuditEvents` / `listDeadLetterJobs` / `listOrganizationMembers` / `listKsefConnections` / `getClientChanges` / `reconcileObjectStore` / `getMyLatestExport` / `getOrganizationExport` / `getInvoiceSource` / `downloadExportArtifact` compose (stub call-site) + offline `OpenAPITestTransport` canned JSON→DTO / binary bytes+disposition / `204` void e2e (forty-four ops; registerDevice `201`; createManualSettlement `200` + idempotency; enqueueSyncRun `202` + idempotency; revokeSession `204` void; requeueDeadLetterJob `200` + path/idempotency; createSplitAllocations `200` + path/idempotency; createCombineAllocations `200` + path/idempotency; putClientPolicy `200` + PUT path; confirm/reject/reverse/classify `200` + path/idempotency; createBankImport `202` + idempotency; reverseBankImport `200` + path/idempotency; updateDevice `200` + PATCH path; revokeDevice `204` void; updateClientPolicy `200` + PATCH path; createOrganizationExport `202` + path/idempotency; createDeletionRequest `202` + path; updateOrganizationMemberRole `200` + PUT path) + provider-path Bearer attach; **no** live call parity / app link ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md)) |
| Other schemas / full live call façade | — | **Open** (full façade swap still open) |

The factory row preserves the breadth of the earlier offline spike. Its
`no app link` qualifier applies to the non-shipping operations: the same
factory is now production-composed for Overview, invoice detail, and
bank-transaction-by-ID. Local live-fixture parity passes for those three reads;
broader environment and production parity remain open.

## Offline generation

Uses the committed contract only (no network fetch of OpenAPI):

```bash
# from repo root
./scripts/generate-swift-openapi.sh
```

Pin:

- Generator: `apple/swift-openapi-generator` **1.13.0** (`af9a2a1`)
- Runtime: `swift-openapi-runtime` **1.12.0**, `swift-openapi-urlsession` **1.3.1**, `swift-http-types` **1.6.0**
- Pin file (generator CLI): [`../../KSeFOpenAPITool/Package.resolved`](../../KSeFOpenAPITool/Package.resolved)
- Pin file (kit runtime): [`../Package.resolved`](../Package.resolved)
- Config: `openapi-generator-config.yaml` (types + client, `package` access, idiomatic names)
- Input staged copy: `openapi.yaml` (copied from `contracts/public-api.openapi.yaml` by the script)

First resolve needs network to populate the SPM cache; regenerations reuse `.build/checkouts` + `Package.resolved`.

## Ceilings / known gaps

Generation **succeeds** for the full public contract with Apple generator 1.13.0. Compile-linked spike **Done** (`KSeFOpenAPIGenerated` + smoke tests). Documented ceilings:

1. **OpenAPI 3.1 nullability** — the contract uses JSON Schema null unions.
   The drift gate rejects legacy `nullable` declarations and generator
   warnings.
2. **`ChangeEvent.payload` `oneOf`** — generated as a payload enum (`PayloadPayload`), not a single shared DTO; mappers must switch on cases (plus free-form object branch).
3. **Runtime parity Partial** — Types/Client compile; schema mapper smoke Done (`KSeFOpenAPIMappers`); **`listInvoices` + `getInvoice` + `listBankTransactions` + `listReconciliationInbox` + `listSyncRuns` + `listAuditEvents` + `listDeadLetterJobs` + `getClientPolicy` + `listOrganizationMembers` + `listKsefConnections` + `getClientBootstrap` + `getDashboard` + `getAgingReport` + `getCashFlowReport` + `getNotificationEvent` + `getBankTransaction` + `getSyncRun` + `getClientChanges` + `getInvoiceSource` + `getMyLatestExport` + `listSessions` + `getOrganizationExport` + `downloadExportArtifact` + `reconcileObjectStore` façade spike Partial** + **`OpenAPIAuthMiddleware`** + **`OpenAPILiveClientFactory` sketch Partial** ([OpenAPIFacadeSpike.md](OpenAPIFacadeSpike.md): explicit types + stub call-sites + Bearer header + URLSession Client factory + factory→`listInvoices` / `getClientBootstrap` / `getDashboard` / `registerDevice` / `createManualSettlement` / `enqueueSyncRun` / `revokeSession` / `requeueDeadLetterJob` / `createSplitAllocations` / `createCombineAllocations` / `putClientPolicy` / `confirmSuggestion` / `rejectSuggestion` / `reverseSettlement` / `classifyBankTransaction` / `createBankImport` / `reverseBankImport` / `updateDevice` / `revokeDevice` / `updateClientPolicy` / `createOrganizationExport` / `createDeletionRequest` / `updateOrganizationMemberRole` / `getInvoice` / `listBankTransactions` / `listReconciliationInbox` / `getBankTransaction` / `listSyncRuns` / `getAgingReport` / `listSessions` / `getClientPolicy` / `getNotificationEvent` / `getSyncRun` / `getCashFlowReport` / `listAuditEvents` / `listDeadLetterJobs` / `listOrganizationMembers` / `listKsefConnections` / `getClientChanges` / `reconcileObjectStore` / `getMyLatestExport` / `getOrganizationExport` / `getInvoiceSource` / `downloadExportArtifact` façade compose + offline `OpenAPITestTransport` e2e (forty-four ops); **no** live call parity / app link). **Full façade swap still open.**
4. **Bounded app link** — `KSeFAppSupport` links the generated products for
   Overview, invoice detail, and bank-transaction-by-ID. Other shipping paths
   remain hand-written until their parity and response-enum compatibility
   tests pass.
5. **Drift check Partial (Done-infra)** — `scripts/check-openapi-swift-drift.sh` regenerates Types/Client to a temp dir and diffs against committed `OpenAPI/Generated` (not required PR CI). **Full façade swap still open.**

## Drift check

```bash
# from repo root (needs Swift + once-resolved KSeFOpenAPITool/.build)
./scripts/check-openapi-swift-drift.sh
```

On failure: `./scripts/generate-swift-openapi.sh`, then commit `OpenAPI/Generated`.

## When to promote further

1. Expand the response-only open-enum pattern feature by feature. Overview
   freshness and certificate-alert severity are covered; remaining generated
   response enums are still closed. Keep request enums closed.
2. Promote drift check into required CI if desired.
3. Retire hand-written `KSeFAPI` behind the same public façade.
