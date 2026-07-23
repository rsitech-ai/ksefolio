# OpenAPI façade swap spike (reads + write path started)

**Status:** Partial / bounded migration — **not** a full cutover.
`KSeFAppSupport` now links `KSeFOpenAPIMappers`; Overview is the first
production-composed generated slice (`07f173d`). Per-request organization scope,
fractional-second RFC3339 decoding, bounded generated-client errors, and open
response enums for Overview freshness/certificate-alert fields have regression
coverage. All other app flows continue through `KSeFAPIClient`. The twenty safe
mutating-write façades and forty-four-operation `OpenAPITestTransport` suite
remain non-shipping offline coverage.

## What landed

| Piece | Role |
| --- | --- |
| `OpenAPIListInvoicesFacade` | Explicit opt-in type: generated `listInvoices` → `InvoicePageDTO` via existing mappers |
| `OpenAPIGetInvoiceFacade` | Explicit opt-in type: generated `getInvoice` → `InvoiceDetailDTO` via existing `InvoiceDetail.asDomain()` |
| `OpenAPIListBankTransactionsFacade` | Explicit opt-in type: generated `listBankTransactions` → `BankTransactionPageDTO` via `BankTransactionPage.asDomain()` |
| `OpenAPIListReconciliationInboxFacade` | Explicit opt-in type: generated `listReconciliationInbox` → `ReconciliationInboxPageDTO` via `ReconciliationInboxPage.asDomain()` (reuses `ReconciliationSuggestion.asDomain()`) |
| `OpenAPIListSyncRunsFacade` | Explicit opt-in type: generated `listSyncRuns` → `SyncRunPageDTO` via `SyncRunPage.asDomain()` (reuses `SyncRun.asDomain()`; closest list op — no `listDevices`) |
| `OpenAPIListAuditEventsFacade` | Explicit opt-in type: generated `listAuditEvents` → `AuditEventPageDTO` via `AuditEventPage.asDomain()` (reuses `AuditEvent.asDomain()`; maps explicit `403` + default problem) |
| `OpenAPIListDeadLetterJobsFacade` | Explicit opt-in type: generated `listDeadLetterJobs` → `DeadLetterJobPageDTO` via `DeadLetterJobPage.asDomain()` (reuses `DeadLetterJob.asDomain()`; maps explicit `403` + default problem; call-site `listDeadLetters`) |
| `OpenAPIGetClientPolicyFacade` | Explicit opt-in type: generated `getClientPolicy` → `ClientPolicyDTO` via existing `ClientPolicy.asDomain()`; call-site `clientPolicy()` |
| `OpenAPIListOrganizationMembersFacade` | Explicit opt-in type: generated `listOrganizationMembers` → `OrganizationMemberListDTO` via `OrganizationMemberList.asDomain()` (reuses `OrganizationMember.asDomain()`; closest list op for org membership) |
| `OpenAPIListKsefConnectionsFacade` | Explicit opt-in type: generated `listKsefConnections` → `KsefConnectionListDTO` via `KsefConnectionList.asDomain()` (reuses `KsefConnection.asDomain()`; closest list op for KSeF credentials) |
| `OpenAPIGetClientBootstrapFacade` | Explicit opt-in type: generated `getClientBootstrap` → `BootstrapDTO` via `Bootstrap.asDomain()` (reuses Organization / ClientPolicy / ServerCompatibility / InvoiceSummary; closest op for orgs at session start — no `listOrganizations`) |
| `OpenAPIGetDashboardFacade` | Explicit opt-in type: generated `getDashboard` → `DashboardOverviewDTO` via `DashboardOverview.asDomain()` (reuses Money / SyncFreshness / CertificateExpiryAlert) |
| `OpenAPIGetAgingReportFacade` | Explicit opt-in type: generated `getAgingReport` → `AgingReportDTO` via `AgingReport.asDomain()` (reuses AgingSide / AgingBucket) |
| `OpenAPIGetCashFlowReportFacade` | Explicit opt-in type: generated `getCashFlowReport` → `CashFlowReportDTO` via `CashFlowReport.asDomain()` (reuses CashFlowSide / CashFlowBucket) |
| `OpenAPIGetNotificationEventFacade` | Explicit opt-in type: generated `getNotificationEvent` → `NotificationEventDTO` via `NotificationEvent.asDomain()`; maps explicit `404` + default problem |
| `OpenAPIGetBankTransactionFacade` | Explicit opt-in type: generated `getBankTransaction` → `BankTransactionSummary` via `BankTransactionSummary.asDomain()` (detail ≡ list-item summary); maps explicit `404` + default problem |
| `OpenAPIGetSyncRunFacade` | Explicit opt-in type: generated `getSyncRun` → `SyncRunDTO` via existing `SyncRun.asDomain()` (same row mapper as list); maps default problem (no explicit `404` in contract) |
| `OpenAPIGetClientChangesFacade` | Explicit opt-in type: generated `getClientChanges` → `ChangePageDTO` via `ChangePage.asDomain()` (reuses `Change.asDomain()`; payload oneOf → `JSONValue?`); maps default problem |
| `OpenAPIGetInvoiceSourceFacade` | Explicit opt-in type: generated `getInvoiceSource` → hand-written `(Data, String?)` source tuple (`HTTPBody` collect + `Content-Disposition` filename); maps explicit `403` / `404` + default problem |
| `OpenAPIGetMyLatestExportFacade` | Explicit opt-in type: generated `getMyLatestExport` → `OrganizationExportDTO` via `OrganizationExport.asDomain()`; maps explicit `404` + default problem |
| `OpenAPIListSessionsFacade` | Explicit opt-in type: generated `listSessions` → `SessionListDTO` via `SessionList.asDomain()` (reuses `DeviceSession.asDomain()`; closest list op for device sessions — no `listDevices`) |
| `OpenAPIGetOrganizationExportFacade` | Explicit opt-in type: generated `getOrganizationExport` → `OrganizationExportDTO` via `OrganizationExport.asDomain()`; maps default problem (no explicit `404` in contract) |
| `OpenAPIDownloadExportArtifactFacade` | Explicit opt-in type: generated `downloadExportArtifact` → hand-written `(Data, String?)` download tuple (`application/zip` `HTTPBody` collect / `application/json` String→utf8 + optional `Content-Disposition` filename); maps default problem |
| `OpenAPIReconcileObjectStoreFacade` | Explicit opt-in type: generated `reconcileObjectStore` → `ObjectStoreReconcileReportDTO` via `ObjectStoreReconcileReport.asDomain()`; maps explicit `403` + default problem. No `getReconciliationSuggestion`; financial recon/settlement GETs already façaded — next remaining report-only reconcile op |
| `OpenAPIRegisterDeviceFacade` | Explicit opt-in type: generated `registerDevice` → `DeviceDTO` via `Device.asDomain()`; maps `DeviceRegistrationDTO` → closed `platform` enum + default problem. **First mutating write** spike (write path started, not cutover) |
| `OpenAPIUpdateDeviceFacade` | Explicit opt-in type: generated `updateDevice` → `DeviceDTO` via `Device.asDomain()`; maps path `deviceID` + `DeviceRegistrationDTO` → closed `platform` enum + default problem. **Second mutating write** spike (write path extended, not cutover) |
| `OpenAPIRevokeDeviceFacade` | Explicit opt-in type: generated `revokeDevice` (`DELETE /v1/devices/{deviceID}`) → void; maps path `deviceID` + `204` / default problem. Closest remaining delete/revoke after updateDevice (`revokeSession` is the sibling session-path delete). **Third mutating write** spike (write path extended, not cutover) |
| `OpenAPIRejectSuggestionFacade` | Explicit opt-in type: generated `rejectReconciliationSuggestion` → `ReconciliationReviewResultDTO` via `ReconciliationReviewResult.asDomain()`; maps path `suggestionID` + `Idempotency-Key` + review body + explicit `409` / default problem. Call-site `rejectSuggestion` (hand-written name). **Fourth mutating write** spike — first financial recon write (Review reject); write path extended, not cutover |
| `OpenAPIConfirmSuggestionFacade` | Explicit opt-in type: generated `confirmReconciliationSuggestion` → `ReconciliationReviewResultDTO` via `ReconciliationReviewResult.asDomain()`; maps path `suggestionID` + `Idempotency-Key` + review body (optional partial `amount` as generated Money) + explicit `409` / default problem. Call-site `confirmSuggestion` (hand-written name). **Fifth mutating write** spike — second financial recon write (Review confirm; sibling of reject); write path extended, not cutover |
| `OpenAPICreateManualSettlementFacade` | Explicit opt-in type: generated `createManualSettlement` → `ManualSettlementResultDTO` via `ManualSettlementResult.asDomain()`; maps `ManualSettlementRequestDTO` + `Idempotency-Key` + closed `method` enum + explicit `403` / `409` / default problem. **Sixth mutating write** spike — first settlement-ledger write (manual create); write path extended, not cutover |
| `OpenAPIReverseSettlementFacade` | Explicit opt-in type: generated `reverseSettlement` → `SettlementReverseResultDTO` via `SettlementReverseResult.asDomain()`; maps path `settlementID` + `Idempotency-Key` + reverse body + explicit `403` / `409` / default problem. **Seventh mutating write** spike — second settlement-ledger write (append-only reverse; sibling of manual create); write path extended, not cutover |
| `OpenAPIClassifyBankTransactionFacade` | Explicit opt-in type: generated `classifyBankTransaction` → `ClassifyBankTransactionResultDTO` via `ClassifyBankTransactionResult.asDomain()`; maps path `bankTransactionID` + `Idempotency-Key` + classify body (closed `reason`) + explicit `403` / `409` (`application/json`) / default problem. **Eighth mutating write** spike — closest remaining write after reverse (bank-tx classify without settlement); write path extended, not cutover |
| `OpenAPICreateBankImportFacade` | Explicit opt-in type: generated `createBankImport` → `BankImportDTO` via `BankImport.asDomain()`; maps `BankImportCreateDTO` + `Idempotency-Key` + `202 accepted` / default problem. Call-site `createBankImport` (hand-written; app path `importBankStatement`). **Ninth mutating write** spike — closest remaining financial-recon write after classify (statement upload into quarantine); write path extended, not cutover |
| `OpenAPIReverseBankImportFacade` | Explicit opt-in type: generated `reverseBankImport` → `BankImportDTO` via `BankImport.asDomain()`; maps path `importID` + `Idempotency-Key` + optional reverse reason + explicit `409` (`application/json`) / default problem. **Tenth mutating write** spike — sibling of createBankImport (append-only reverse of committed import); write path extended, not cutover |
| `OpenAPIUpdateClientPolicyFacade` | Explicit opt-in type: generated `updateClientPolicy` → `ClientPolicyDTO` via `ClientPolicy.asDomain()`; maps `ClientPolicyUpdateDTO` → closed `aiPolicy` enum + explicit `403` / default problem. Call-site `updateClientPolicy` (hand-written; sibling of getClientPolicy). **Eleventh mutating write** spike — closest remaining org-policy write after bank-import reverse (PUT sibling is `OpenAPIPutClientPolicyFacade`); write path extended, not cutover |
| `OpenAPICreateOrganizationExportFacade` | Explicit opt-in type: generated `createOrganizationExport` → `OrganizationExportDTO` via `OrganizationExport.asDomain()`; maps path `organizationID` + `OrganizationExportRequestDTO` → closed `format` enum + `Idempotency-Key` + `202 accepted` / explicit `403` / default problem. Call-site `createOrganizationExport` (hand-written; sibling of getOrganizationExport / getMyLatestExport). **Twelfth mutating write** spike — closest remaining privacy-export write after client-policy PATCH; write path extended, not cutover |
| `OpenAPICreateDeletionRequestFacade` | Explicit opt-in type: generated `createDeletionRequest` → `DeletionRequestDTO` via `DeletionRequest.asDomain()`; maps `DeletionRequestCreateDTO` (open `acknowledgeLegalHold` Bool) + `202 accepted` / default problem. Call-site `createDeletionRequest` (hand-written; privacy sibling of createOrganizationExport — account wipe request, legal hold on org financial records). **Thirteenth mutating write** spike — closest remaining privacy write after org export enqueue; write path extended, not cutover |
| `OpenAPIUpdateOrganizationMemberRoleFacade` | Explicit opt-in type: generated `updateOrganizationMemberRole` → `OrganizationMemberDTO` via `OrganizationMember.asDomain()`; maps path `organizationID` + `userID` + closed `role` enum + `200 ok` / default problem. Call-site `updateOrganizationMemberRole` (hand-written; sibling of listOrganizationMembers — org member role PUT). **Fourteenth mutating write** spike — closest remaining member write after privacy deletion request; write path extended, not cutover |
| `OpenAPIEnqueueSyncRunFacade` | Explicit opt-in type: generated `enqueueSyncRun` → `SyncRunDTO` via `SyncRun.asDomain()`; maps required `Idempotency-Key` + `202 accepted` / default problem (no request body). Call-site `enqueueSyncRun` (hand-written; sibling of listSyncRuns / getSyncRun — org-scoped ksef.sync enqueue). **Fifteenth mutating write** spike — closest remaining sync write after member role PUT; write path extended, not cutover |
| `OpenAPIRevokeSessionFacade` | Explicit opt-in type: generated `revokeSession` (`DELETE /v1/sessions/{sessionID}`) → void; maps path `sessionID` + `204` / default problem. Call-site `revokeSession` (sibling of listSessions / revokeDevice — remote session + refresh-family revoke). **Sixteenth mutating write** spike — closest remaining session delete after sync enqueue; write path extended, not cutover |
| `OpenAPICreateSplitAllocationsFacade` | Explicit opt-in type: generated `createSplitAllocations` → `SplitAllocationResultDTO` via `SplitAllocationResult.asDomain()` (reuses per-line `SplitAllocationLineResult.asDomain()`); maps `SplitAllocationRequestDTO` + `Idempotency-Key` + explicit `403` / `409` / default problem. **Seventeenth mutating write** spike — closest remaining financial-recon settlement write after revokeSession (one-to-many bank payment allocation; design §18.2); write path extended, not cutover |
| `OpenAPICreateCombineAllocationsFacade` | Explicit opt-in type: generated `createCombineAllocations` → `CombineAllocationResultDTO` via `CombineAllocationResult.asDomain()` (reuses per-source `CombineAllocationSourceResult.asDomain()`); maps `CombineAllocationRequestDTO` + `Idempotency-Key` + explicit `403` / `409` / default problem. **Eighteenth mutating write** spike — preferred sibling of createSplitAllocations (many-to-one bank payment allocation; design §18.2); write path extended, not cutover |
| `OpenAPIRequeueDeadLetterJobFacade` | Explicit opt-in type: generated `requeueDeadLetterJob` → `RequeuedJobDTO` via `RequeuedJob.asDomain()`; maps path `jobID` + `Idempotency-Key` + explicit `403` / `404` / default problem. Call-site `requeueDeadLetterJob` (sibling of listDeadLetterJobs — ops-facing dead-letter requeue). **Nineteenth mutating write** spike — write path extended, not cutover |
| `OpenAPIPutClientPolicyFacade` | Explicit opt-in type: generated `putClientPolicy` → `ClientPolicyDTO` via `ClientPolicy.asDomain()`; maps `ClientPolicyUpdateDTO` → closed `aiPolicy` enum + explicit `403` / default problem. Call-site `putClientPolicy` (hand-written; PUT full-replace sibling of updateClientPolicy). **Twentieth mutating write** spike — last remaining safe mutating write (credential/auth / KSeF connection manage held out); write path extended, not cutover |
| `OpenAPIAuthMiddleware` | Thin `ClientMiddleware`: resolves Bearer via `AuthTokenProviding` (+ optional `X-KSeF-Organization`); skips unauthenticated OpenAPI ops (`authorizeOidc` / `oidcProviderCallback` / `exchangeAuthToken`); unit-tested via request inspector + provider-error / skip-list cases; fixed-token convenience for tests |
| `OpenAPILiveClientFactory` | Thin factory: `Client` + injectable `ClientTransport` (default `URLSessionTransport`) + `OpenAPIAuthMiddleware`; accepts `AuthTokenProviding` (bearer convenience kept); construct + factory→`listInvoices` / `getClientBootstrap` / `getDashboard` / `registerDevice` / `createManualSettlement` / `enqueueSyncRun` / `revokeSession` / `requeueDeadLetterJob` / `createSplitAllocations` / `createCombineAllocations` / `putClientPolicy` / `confirmSuggestion` / `rejectSuggestion` / `reverseSettlement` / `classifyBankTransaction` / `createBankImport` / `reverseBankImport` / `updateDevice` / `revokeDevice` / `updateClientPolicy` / `createOrganizationExport` / `createDeletionRequest` / `updateOrganizationMemberRole` / `getInvoice` / `listBankTransactions` / `listReconciliationInbox` / `getBankTransaction` / `listSyncRuns` / `getAgingReport` / `listSessions` / `getClientPolicy` / `getNotificationEvent` / `getSyncRun` / `getCashFlowReport` / `listAuditEvents` / `listDeadLetterJobs` / `listOrganizationMembers` / `listKsefConnections` / `getClientChanges` / `reconcileObjectStore` / `getMyLatestExport` / `getOrganizationExport` / `getInvoiceSource` / `downloadExportArtifact` façade compose (stub call-site) + offline `OpenAPITestTransport` canned JSON→DTO / binary bytes+disposition / `204` void e2e (forty-four ops) + provider-path Bearer attach |
| `Components.Schemas.InvoicePage.asDomain()` | Page mapper (reuses `InvoiceSummary.asDomain()`) |
| `Components.Schemas.BankTransactionPage.asDomain()` | Page mapper (reuses `BankTransactionSummary.asDomain()`) |
| `Components.Schemas.ReconciliationInboxPage.asDomain()` | Page mapper (reuses `ReconciliationSuggestion.asDomain()`) |
| `Components.Schemas.SyncRunPage.asDomain()` | Page mapper (reuses `SyncRun.asDomain()`) |
| `Components.Schemas.AuditEventPage.asDomain()` | Page mapper (reuses `AuditEvent.asDomain()`) |
| `Components.Schemas.DeadLetterJobPage.asDomain()` | Page mapper (reuses `DeadLetterJob.asDomain()`) |
| `Components.Schemas.RequeuedJob.asDomain()` | Requeued dead-letter job mapper (`state` rawValue; payload → `JSONValue?`; dates → ISO8601Format) |
| `Components.Schemas.OrganizationMemberList.asDomain()` | List mapper (reuses `OrganizationMember.asDomain()`) |
| `Components.Schemas.KsefConnectionList.asDomain()` | List mapper (reuses `KsefConnection.asDomain()`) |
| `Components.Schemas.ServerCompatibility.asDomain()` | Server compatibility mapper |
| `Components.Schemas.Bootstrap.asDomain()` | Bootstrap mapper (reuses Organization / ClientPolicy / ServerCompatibility / InvoiceSummary) |
| `Components.Schemas.DashboardOverview.asDomain()` | Dashboard overview mapper (reuses Money / SyncFreshness / CertificateExpiryAlert) |
| `Components.Schemas.AgingReport.asDomain()` | Aging report mapper (reuses AgingSide / AgingBucket) |
| `Components.Schemas.CashFlowReport.asDomain()` | Cash-flow report mapper (reuses CashFlowSide / CashFlowBucket) |
| `Components.Schemas.Change.asDomain()` | Change-feed row mapper (`operation` rawValue; payload oneOf → `JSONValue?`) |
| `Components.Schemas.ChangePage.asDomain()` | Change-feed page mapper (reuses `Change.asDomain()`) |
| `Components.Schemas.OrganizationExport.asDomain()` | Privacy-export row mapper (`status`/`format` rawValue; dates → ISO8601Format) |
| `Components.Schemas.DeletionRequest.asDomain()` | Account-deletion request mapper (`status` rawValue; `createdAt` → ISO8601Format) |
| `Components.Schemas.DeviceSession.asDomain()` | Device-session row mapper (dates → ISO8601Format) |
| `Components.Schemas.SessionList.asDomain()` | Session list mapper (reuses `DeviceSession.asDomain()`) |
| `Components.Schemas.ObjectStoreReconcileReport.asDomain()` | Ops report-only reconcile counts mapper |
| `Components.Schemas.ReconciliationReviewResult.asDomain()` | Review result mapper (`status` rawValue → `SuggestionReviewStatus`) |
| `Components.Schemas.ManualSettlementResult.asDomain()` | Manual settlement result mapper (`method`/`paymentState` rawValue; required `excessAmount` → DTO `Money?`) |
| `Components.Schemas.SplitAllocationLineResult.asDomain()` | Split-allocation line result mapper (`paymentState` rawValue; required `excessAmount` → DTO `Money?`) |
| `Components.Schemas.SplitAllocationResult.asDomain()` | Split-allocation result mapper (reuses `SplitAllocationLineResult.asDomain()`; allocatedTotal / availableAmount → Money) |
| `Components.Schemas.CombineAllocationSourceResult.asDomain()` | Combine-allocation source result mapper (amount / availableAmount → Money) |
| `Components.Schemas.CombineAllocationResult.asDomain()` | Combine-allocation result mapper (reuses `CombineAllocationSourceResult.asDomain()`; `paymentState` rawValue; required `excessAmount` → DTO `Money?`) |
| `Components.Schemas.SettlementReverseResult.asDomain()` | Settlement reverse result mapper (`paymentState` rawValue; amount / openAmount → Money) |
| `Components.Schemas.ClassifyBankTransactionResult.asDomain()` | Classify bank-tx result mapper (`classification` rawValue; availableAmount → Money) |
| `Components.Schemas.BankImport.asDomain()` | Bank import row mapper (`status` rawValue) |
| Unit tests | Decode→map ≡ hand-written DTO (list pages + bootstrap + dashboard + aging + cash-flow + notification event + bank transaction + sync run + change page + organization export + deletion request + session list + object-store reconcile report + device + review result + manual settlement result + settlement reverse result + classify bank-tx result + bank import); stubbed call-site adapters; problem → `APIError` (incl. audit/dead-letter/invoice-source/object-store-reconcile `403`, notification/bank-tx/invoice-source/my-latest-export `404`, sync-run / client-changes / invoice-source / my-latest-export / sessions / organization-export / download-export-artifact / object-store-reconcile / register-device / update-device / revoke-device / reject-suggestion / confirm-suggestion / create-manual-settlement / reverse-settlement / classify-bank-transaction / create-bank-import / reverse-bank-import / update-client-policy / create-organization-export / create-deletion-request / update-organization-member-role / enqueue-sync-run / revoke-session / create-split-allocations / create-combine-allocations default/forbidden problem); register-device stub maps request body + `201` → `DeviceDTO` + rejects unknown `platform`; update-device stub maps path + request body + `200` → `DeviceDTO` + rejects unknown `platform`; revoke-device stub maps path + `204` → void; reject-suggestion stub maps path + body + idempotency + `200` → `ReconciliationReviewResultDTO` + explicit `409` version conflict; confirm-suggestion stub maps path + body (optional partial amount) + idempotency + `200` → `ReconciliationReviewResultDTO` + explicit `409` version conflict; create-manual-settlement stub maps body + idempotency + `200` → `ManualSettlementResultDTO` + rejects unknown `method` + explicit `409` version conflict + `403` forbidden; reverse-settlement stub maps path + body + idempotency + `200` → `SettlementReverseResultDTO` + explicit `409` version conflict + `403` forbidden; classify-bank-transaction stub maps path + body + idempotency + `200` → `ClassifyBankTransactionResultDTO` + rejects unknown `reason` + explicit `409` version conflict + `403` forbidden; create-bank-import stub maps body + idempotency + `202` → `BankImportDTO` + default problem; reverse-bank-import stub maps path + optional reason + idempotency + `200` → `BankImportDTO` + explicit `409` conflict + default problem; update-client-policy stub maps body + `200` → `ClientPolicyDTO` + rejects unknown `aiPolicy` + explicit `403` forbidden + default problem; put-client-policy stub maps body + `200` → `ClientPolicyDTO` + rejects unknown `aiPolicy` + explicit `403` forbidden + default problem; create-organization-export stub maps path + body + idempotency + `202` → `OrganizationExportDTO` + rejects unknown `format` + explicit `403` forbidden + default problem; create-deletion-request stub maps body + `202` → `DeletionRequestDTO` + default problem; update-organization-member-role stub maps path + role body + `200` → `OrganizationMemberDTO` + rejects unknown `role` + default problem; enqueue-sync-run stub maps idempotency + `202` → `SyncRunDTO` + default problem; revoke-session stub maps path + `204` → void + default problem; create-split-allocations stub maps body + idempotency + `200` → `SplitAllocationResultDTO` + explicit `409` version conflict + `403` forbidden; create-combine-allocations stub maps body + idempotency + `200` → `CombineAllocationResultDTO` + explicit `409` version conflict + `403` forbidden; invoice-source stub maps `HTTPBody` + disposition → `(Data, filename?)`; download-export-artifact stub maps zip `HTTPBody` + disposition → `(Data, filename?)` / json String without disposition → `(Data, filename: nil)`; middleware header attach; live-factory construct + factory→`OpenAPIListInvoicesFacade` compose (stub call-site) + offline `OpenAPITestTransport` e2e for `listInvoices` + `getClientBootstrap` + `getDashboard` + `registerDevice` + `createManualSettlement` + `enqueueSyncRun` + `revokeSession` + `requeueDeadLetterJob` + `createSplitAllocations` + `createCombineAllocations` + `putClientPolicy` + `confirmSuggestion` + `rejectSuggestion` + `reverseSettlement` + `classifyBankTransaction` + `createBankImport` + `reverseBankImport` + `updateDevice` + `revokeDevice` + `updateClientPolicy` + `createOrganizationExport` + `createDeletionRequest` + `updateOrganizationMemberRole` + `getInvoice` + `listBankTransactions` + `listReconciliationInbox` + `getBankTransaction` / `listSyncRuns` / `getAgingReport` / `listSessions` / `getClientPolicy` / `getNotificationEvent` / `getSyncRun` / `getCashFlowReport` / `listAuditEvents` / `listDeadLetterJobs` / `listOrganizationMembers` / `listKsefConnections` / `getClientChanges` / `reconcileObjectStore` / `getMyLatestExport` / `getOrganizationExport` / `getInvoiceSource` / `downloadExportArtifact` (forty-four ops; canned JSON→DTO / binary bytes+disposition / `204` void; no real network) |

Hand-written [`KSeFAPIClient`](../Sources/KSeFAPI/KSeFAPIClient.swift) remains
the shipping boundary for every app flow except Overview. `KSeFAppSupport`
links the generated products only for that bounded slice.

## Opt-in

Construct façades explicitly inside the KSeFKit package (generated types are
`package`-scoped). Nothing env-flips shipping clients; app composition selects
each migrated façade explicitly:

```swift
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

let client = OpenAPILiveClientFactory.makeClient(
    serverURL: baseURL,
    bearerToken: "access-token",
    organizationID: "org-selected" // optional
)
let invoices = OpenAPIListInvoicesFacade(client: client)
let page = try await invoices.listInvoices(limit: 50)

let detailFacade = OpenAPIGetInvoiceFacade(client: client)
let detail = try await detailFacade.invoice(id: InvoiceID(rawValue: "inv-1"))

let banks = OpenAPIListBankTransactionsFacade(client: client)
let bankPage = try await banks.listBankTransactions(limit: 50)

let inbox = OpenAPIListReconciliationInboxFacade(client: client)
let suggestions = try await inbox.reconciliationInbox(limit: 50)

let syncRuns = OpenAPIListSyncRunsFacade(client: client)
let runs = try await syncRuns.listSyncRuns(limit: 20)

let audit = OpenAPIListAuditEventsFacade(client: client)
let events = try await audit.listAuditEvents(limit: 50)

let deadLetters = OpenAPIListDeadLetterJobsFacade(client: client)
let jobs = try await deadLetters.listDeadLetters(limit: 50)

let policy = OpenAPIGetClientPolicyFacade(client: client)
let clientPolicy = try await policy.clientPolicy()

let members = OpenAPIListOrganizationMembersFacade(client: client)
let memberList = try await members.listOrganizationMembers(organizationID: "org-1")

let connections = OpenAPIListKsefConnectionsFacade(client: client)
let connectionList = try await connections.listKsefConnections()

let bootstrapFacade = OpenAPIGetClientBootstrapFacade(client: client)
let bootstrap = try await bootstrapFacade.bootstrap()

let dashboardFacade = OpenAPIGetDashboardFacade(client: client)
let overview = try await dashboardFacade.dashboard()

let agingFacade = OpenAPIGetAgingReportFacade(client: client)
let aging = try await agingFacade.agingReport()

let cashFlowFacade = OpenAPIGetCashFlowReportFacade(client: client)
let cashFlow = try await cashFlowFacade.cashFlowReport()

let notificationFacade = OpenAPIGetNotificationEventFacade(client: client)
let notification = try await notificationFacade.notificationEvent(id: "evt-1")

let bankTxFacade = OpenAPIGetBankTransactionFacade(client: client)
let bankTx = try await bankTxFacade.bankTransaction(id: BankTransactionID(rawValue: "btx-1"))

let syncRunFacade = OpenAPIGetSyncRunFacade(client: client)
let syncRun = try await syncRunFacade.syncRun(id: "run-1")

let changesFacade = OpenAPIGetClientChangesFacade(client: client)
let changePage = try await changesFacade.changesPage(after: "cursor-7", limit: 200)

let sourceFacade = OpenAPIGetInvoiceSourceFacade(client: client)
let source = try await sourceFacade.downloadInvoiceSource(id: InvoiceID(rawValue: "inv-1"))

let exportFacade = OpenAPIGetMyLatestExportFacade(client: client)
let latestExport = try await exportFacade.myLatestExport()

let sessionsFacade = OpenAPIListSessionsFacade(client: client)
let sessions = try await sessionsFacade.listSessions()

let orgExportFacade = OpenAPIGetOrganizationExportFacade(client: client)
let orgExport = try await orgExportFacade.organizationExport(
    organizationID: "org-1",
    exportID: "export-1"
)

let artifactFacade = OpenAPIDownloadExportArtifactFacade(client: client)
let artifact = try await artifactFacade.downloadExportArtifact(downloadToken: "tok-1")

let objectStoreFacade = OpenAPIReconcileObjectStoreFacade(client: client)
let objectStoreReport = try await objectStoreFacade.reconcileObjectStore()

let registerFacade = OpenAPIRegisterDeviceFacade(client: client)
let device = try await registerFacade.registerDevice(
    DeviceRegistrationDTO(platform: "ios", pushToken: "tok")
)

let updateFacade = OpenAPIUpdateDeviceFacade(client: client)
let updated = try await updateFacade.updateDevice(
    id: "dev-1",
    registration: DeviceRegistrationDTO(platform: "ios", pushToken: "tok-2")
)

let revokeFacade = OpenAPIRevokeDeviceFacade(client: client)
try await revokeFacade.revokeDevice(id: "dev-1")

let rejectFacade = OpenAPIRejectSuggestionFacade(client: client)
let rejected = try await rejectFacade.rejectSuggestion(
    id: SuggestionID(rawValue: "sug-1"),
    expectedResourceVersion: "2",
    reason: "duplicate"
)

let confirmFacade = OpenAPIConfirmSuggestionFacade(client: client)
let confirmed = try await confirmFacade.confirmSuggestion(
    id: SuggestionID(rawValue: "sug-1"),
    expectedResourceVersion: "2",
    reason: "partial",
    amount: Money(rawAmount: "40.00", currency: .pln)
)

let manualFacade = OpenAPICreateManualSettlementFacade(client: client)
let manual = try await manualFacade.createManualSettlement(
    ManualSettlementRequestDTO(
        invoiceID: "inv-1",
        amount: Money(rawAmount: "100.00", currency: .pln)!,
        method: "cash",
        expectedResourceVersion: "3"
    )
)

let reverseFacade = OpenAPIReverseSettlementFacade(client: client)
let reversed = try await reverseFacade.reverseSettlement(
    id: "evt-1",
    reason: "duplicate entry",
    expectedResourceVersion: "4"
)

let classifyFacade = OpenAPIClassifyBankTransactionFacade(client: client)
let classified = try await classifyFacade.classifyBankTransaction(
    id: BankTransactionID(rawValue: "11111111-1111-1111-1111-111111111111"),
    reason: "duplicate",
    expectedResourceVersion: "4"
)

let bankImportFacade = OpenAPICreateBankImportFacade(client: client)
let bankImport = try await bankImportFacade.createBankImport(
    BankImportCreateDTO(formatHint: "camt.053", contentBase64: "QUJD")
)

let reverseImportFacade = OpenAPIReverseBankImportFacade(client: client)
let reversedImport = try await reverseImportFacade.reverseBankImport(
    id: "imp-1",
    reason: "recalled"
)

let updatePolicyFacade = OpenAPIUpdateClientPolicyFacade(client: client)
let patchedPolicy = try await updatePolicyFacade.updateClientPolicy(
    ClientPolicyUpdateDTO(cacheRetentionDays: 30)
)

let createExportFacade = OpenAPICreateOrganizationExportFacade(client: client)
let queuedExport = try await createExportFacade.createOrganizationExport(
    organizationID: "org-1",
    request: OrganizationExportRequestDTO(format: "json", includeRaw: false)
)

let deletionFacade = OpenAPICreateDeletionRequestFacade(client: client)
let deletion = try await deletionFacade.createDeletionRequest(
    DeletionRequestCreateDTO(acknowledgeLegalHold: true)
)

let memberRoleFacade = OpenAPIUpdateOrganizationMemberRoleFacade(client: client)
let member = try await memberRoleFacade.updateOrganizationMemberRole(
    organizationID: "org-1",
    userID: "user-1",
    role: "administrator"
)

let enqueueSyncFacade = OpenAPIEnqueueSyncRunFacade(client: client)
let queuedRun = try await enqueueSyncFacade.enqueueSyncRun()

let revokeSessionFacade = OpenAPIRevokeSessionFacade(client: client)
try await revokeSessionFacade.revokeSession(id: "sess-1")

let splitFacade = OpenAPICreateSplitAllocationsFacade(client: client)
let split = try await splitFacade.createSplitAllocations(
    SplitAllocationRequestDTO(
        bankTransactionID: "btx-1",
        expectedBankTransactionResourceVersion: "4",
        lines: [
            SplitAllocationLineDTO(
                invoiceID: "inv-1",
                amount: amount60,
                expectedResourceVersion: "2"
            )
        ]
    )
)

let combineFacade = OpenAPICreateCombineAllocationsFacade(client: client)
let combine = try await combineFacade.createCombineAllocations(
    CombineAllocationRequestDTO(
        invoiceID: "inv-1",
        expectedInvoiceResourceVersion: "4",
        sources: [
            CombineAllocationSourceDTO(
                bankTransactionID: "btx-1",
                amount: amount60,
                expectedResourceVersion: "2"
            ),
            CombineAllocationSourceDTO(
                bankTransactionID: "btx-2",
                amount: amount40,
                expectedResourceVersion: "1"
            ),
        ]
    )
)

let requeueFacade = OpenAPIRequeueDeadLetterJobFacade(client: client)
let requeued = try await requeueFacade.requeueDeadLetterJob(
    id: "11111111-1111-1111-1111-111111111111"
)

let putPolicyFacade = OpenAPIPutClientPolicyFacade(client: client)
let replacedPolicy = try await putPolicyFacade.putClientPolicy(
    ClientPolicyUpdateDTO(
        aiPolicy: "onDeviceOnly",
        spotlightIndexingAllowed: false,
        cacheRetentionDays: 14,
        notificationPreviewAllowed: true,
        requireLocalAuthForSensitiveActions: true
    )
)
```

Or inject a stub operation (tests / offline demos):

```swift
let invoices = OpenAPIListInvoicesFacade { input in
    // return Operations.ListInvoices.Output
}

let detailFacade = OpenAPIGetInvoiceFacade { input in
    // return Operations.GetInvoice.Output
}

let banks = OpenAPIListBankTransactionsFacade { input in
    // return Operations.ListBankTransactions.Output
}

let inbox = OpenAPIListReconciliationInboxFacade { input in
    // return Operations.ListReconciliationInbox.Output
}

let syncRuns = OpenAPIListSyncRunsFacade { input in
    // return Operations.ListSyncRuns.Output
}

let audit = OpenAPIListAuditEventsFacade { input in
    // return Operations.ListAuditEvents.Output
}

let deadLetters = OpenAPIListDeadLetterJobsFacade { input in
    // return Operations.ListDeadLetterJobs.Output
}

let policy = OpenAPIGetClientPolicyFacade { input in
    // return Operations.GetClientPolicy.Output
}

let members = OpenAPIListOrganizationMembersFacade { input in
    // return Operations.ListOrganizationMembers.Output
}

let connections = OpenAPIListKsefConnectionsFacade { input in
    // return Operations.ListKsefConnections.Output
}

let bootstrapFacade = OpenAPIGetClientBootstrapFacade { input in
    // return Operations.GetClientBootstrap.Output
}

let dashboardFacade = OpenAPIGetDashboardFacade { input in
    // return Operations.GetDashboard.Output
}

let agingFacade = OpenAPIGetAgingReportFacade { input in
    // return Operations.GetAgingReport.Output
}

let cashFlowFacade = OpenAPIGetCashFlowReportFacade { input in
    // return Operations.GetCashFlowReport.Output
}

let notificationFacade = OpenAPIGetNotificationEventFacade { input in
    // return Operations.GetNotificationEvent.Output
}

let bankTxFacade = OpenAPIGetBankTransactionFacade { input in
    // return Operations.GetBankTransaction.Output
}

let syncRunFacade = OpenAPIGetSyncRunFacade { input in
    // return Operations.GetSyncRun.Output
}

let changesFacade = OpenAPIGetClientChangesFacade { input in
    // return Operations.GetClientChanges.Output
}

let sourceFacade = OpenAPIGetInvoiceSourceFacade { input in
    // return Operations.GetInvoiceSource.Output
}

let exportFacade = OpenAPIGetMyLatestExportFacade { input in
    // return Operations.GetMyLatestExport.Output
}

let sessionsFacade = OpenAPIListSessionsFacade { input in
    // return Operations.ListSessions.Output
}

let orgExportFacade = OpenAPIGetOrganizationExportFacade { input in
    // return Operations.GetOrganizationExport.Output
}

let artifactFacade = OpenAPIDownloadExportArtifactFacade { input in
    // return Operations.DownloadExportArtifact.Output
}

let objectStoreFacade = OpenAPIReconcileObjectStoreFacade { input in
    // return Operations.ReconcileObjectStore.Output
}

let registerFacade = OpenAPIRegisterDeviceFacade { input in
    // return Operations.RegisterDevice.Output
}

let updateFacade = OpenAPIUpdateDeviceFacade { input in
    // return Operations.UpdateDevice.Output
}

let revokeFacade = OpenAPIRevokeDeviceFacade { input in
    // return Operations.RevokeDevice.Output
}

let rejectFacade = OpenAPIRejectSuggestionFacade { input in
    // return Operations.RejectReconciliationSuggestion.Output
}

let confirmFacade = OpenAPIConfirmSuggestionFacade { input in
    // return Operations.ConfirmReconciliationSuggestion.Output
}

let manualFacade = OpenAPICreateManualSettlementFacade { input in
    // return Operations.CreateManualSettlement.Output
}

let reverseFacade = OpenAPIReverseSettlementFacade { input in
    // return Operations.ReverseSettlement.Output
}

let classifyFacade = OpenAPIClassifyBankTransactionFacade { input in
    // return Operations.ClassifyBankTransaction.Output
}

let bankImportFacade = OpenAPICreateBankImportFacade { input in
    // return Operations.CreateBankImport.Output
}

let reverseImportFacade = OpenAPIReverseBankImportFacade { input in
    // return Operations.ReverseBankImport.Output
}

let updatePolicyFacade = OpenAPIUpdateClientPolicyFacade { input in
    // return Operations.UpdateClientPolicy.Output
}

let createExportFacade = OpenAPICreateOrganizationExportFacade { input in
    // return Operations.CreateOrganizationExport.Output
}

let deletionFacade = OpenAPICreateDeletionRequestFacade { input in
    // return Operations.CreateDeletionRequest.Output
}

let memberRoleFacade = OpenAPIUpdateOrganizationMemberRoleFacade { input in
    // return Operations.UpdateOrganizationMemberRole.Output
}

let enqueueSyncFacade = OpenAPIEnqueueSyncRunFacade { input in
    // return Operations.EnqueueSyncRun.Output
}

let revokeSessionFacade = OpenAPIRevokeSessionFacade { input in
    // return Operations.RevokeSession.Output
}

let splitFacade = OpenAPICreateSplitAllocationsFacade { input in
    // return Operations.CreateSplitAllocations.Output
}

let combineFacade = OpenAPICreateCombineAllocationsFacade { input in
    // return Operations.CreateCombineAllocations.Output
}

let requeueFacade = OpenAPIRequeueDeadLetterJobFacade { input in
    // return Operations.RequeueDeadLetterJob.Output
}

let putPolicyFacade = OpenAPIPutClientPolicyFacade { input in
    // return Operations.PutClientPolicy.Output
}
```

## Ceilings (honest)

1. **Twenty-three GET read-only ops + one report-only POST + twenty mutating writes** — the twenty-three GETs listed previously, plus `POST /v1/ops/object-store/reconcile` (`reconcileObjectStore`; never deletes), plus `POST /v1/devices` (`registerDevice`), `PATCH /v1/devices/{deviceID}` (`updateDevice`), `DELETE /v1/devices/{deviceID}` (`revokeDevice`), `POST …/suggestions/{id}/reject` (`rejectReconciliationSuggestion` / call-site `rejectSuggestion`), `POST …/suggestions/{id}/confirm` (`confirmReconciliationSuggestion` / call-site `confirmSuggestion`), `POST /v1/settlements/manual` (`createManualSettlement`), `POST /v1/settlements/{settlementID}/reverse` (`reverseSettlement`), `POST /v1/bank-transactions/{bankTransactionID}/classify` (`classifyBankTransaction`), `POST /v1/bank-imports` (`createBankImport`; app path `importBankStatement`), `POST /v1/bank-imports/{importID}/reverse` (`reverseBankImport`), `PATCH /v1/client-policy` (`updateClientPolicy`), `POST /v1/organizations/{organizationID}/exports` (`createOrganizationExport`), `POST /v1/me/deletion-request` (`createDeletionRequest`), `PUT /v1/organizations/{organizationID}/members/{userID}` (`updateOrganizationMemberRole`), `POST /v1/sync-runs` (`enqueueSyncRun`), `DELETE /v1/sessions/{sessionID}` (`revokeSession`), `POST /v1/settlements/allocations` (`createSplitAllocations`), `POST /v1/settlements/allocations/combine` (`createCombineAllocations`), `POST /v1/jobs/{jobID}/requeue` (`requeueDeadLetterJob`), and `PUT /v1/client-policy` (`putClientPolicy`; PUT full-replace sibling of updateClientPolicy). No `getReconciliationSuggestion` in the contract; financial recon/settlement GETs already façaded. `downloadExportArtifact` Ok documents optional `Content-Disposition` (additive; live server always sends it; façade parses when present — parity with hand-written). **Write path started, not cutover** — createKsefConnection / revokeKsefConnection / credential/auth manage + SSE still hand-written.
2. **Auth + live wiring Partial** — `OpenAPIAuthMiddleware` + `OpenAPILiveClientFactory` resolve Bearer via `AuthTokenProviding` (same protocol as hand-written `KSeFAPIClient`) and skip unauthenticated OpenAPI ops (`authorizeOidc` / `oidcProviderCallback` / `exchangeAuthToken`); optional org header on authenticated ops; fixed-token convenience remains for tests. Offline `OpenAPITestTransport` proves factory→`listInvoices` / `getClientBootstrap` / `getDashboard` / `registerDevice` / `createManualSettlement` / `enqueueSyncRun` / `revokeSession` / `requeueDeadLetterJob` / `createSplitAllocations` / `createCombineAllocations` / `putClientPolicy` / `confirmSuggestion` / `rejectSuggestion` / `reverseSettlement` / `classifyBankTransaction` / `createBankImport` / `reverseBankImport` / `updateDevice` / `revokeDevice` / `updateClientPolicy` / `createOrganizationExport` / `createDeletionRequest` / `updateOrganizationMemberRole` / `getInvoice` / `listBankTransactions` / `listReconciliationInbox` / `getBankTransaction` / `listSyncRuns` / `getAgingReport` / `listSessions` / `getClientPolicy` / `getNotificationEvent` / `getSyncRun` / `getCashFlowReport` / `listAuditEvents` / `listDeadLetterJobs` / `listOrganizationMembers` / `listKsefConnections` / `getClientChanges` / `reconcileObjectStore` / `getMyLatestExport` / `getOrganizationExport` / `getInvoiceSource` / `downloadExportArtifact` canned JSON→DTO / binary bytes+disposition / `204` void (forty-four ops; no real network; registerDevice uses `201`; createManualSettlement uses `200` + `Idempotency-Key`; enqueueSyncRun uses `202` + `Idempotency-Key`; revokeSession uses `204` noContent; requeueDeadLetterJob uses `200` + path jobID + `Idempotency-Key`; createSplitAllocations uses `200` + path allocations + `Idempotency-Key`; createCombineAllocations uses `200` + path allocations/combine + `Idempotency-Key`; putClientPolicy uses `200` + PUT path; confirm/reject/reverse/classify use `200` + path + `Idempotency-Key`; createBankImport uses `202` + `Idempotency-Key`; reverseBankImport uses `200` + path + `Idempotency-Key`; updateDevice uses `200` + PATCH path; revokeDevice uses `204` noContent; updateClientPolicy uses `200` + PATCH path; createOrganizationExport uses `202` + path + `Idempotency-Key`; createDeletionRequest uses `202` + path; updateOrganizationMemberRole uses `200` + PUT path) plus provider-path Bearer attach. **No** token refresh (still app-layer), **no** live URLSession call-parity Done (offline mock ≠ live parity).
3. **No silent swap** — Overview is the only app-composed generated slice. Every
   additional operation needs its own parity, error, organization-scope, and
   runtime proof before composition changes.
4. **Closed query / body enums** — domain `.unknown` cannot be sent on the generated list direction enum (`OpenAPIMappingError.unsupportedInvoiceDirection`); unknown device `platform` cannot be sent (`OpenAPIMappingError.unsupportedDevicePlatform`); unknown manual settlement `method` cannot be sent (`OpenAPIMappingError.unsupportedManualSettlementMethod`); unknown classify `reason` cannot be sent (`OpenAPIMappingError.unsupportedClassifyBankTransactionReason`); unknown client-policy `aiPolicy` cannot be sent (`OpenAPIMappingError.unsupportedClientPolicyAiPolicy`); unknown organization-export `format` cannot be sent (`OpenAPIMappingError.unsupportedOrganizationExportFormat`); unknown organization-member `role` cannot be sent (`OpenAPIMappingError.unsupportedOrganizationMemberRole`).
5. ~~**Page `nextCursor`** — generated bank/inbox pages require non-null `String`; DTOs keep `String?` (promotes). Null end-cursor fails generated decode.~~ **Partial** (`16f81aa`) — `BankTransactionPage` / `ReconciliationInboxPage` `nextCursor` nullable in contract + regenerated Types; maps to hand-written `String?`; null end-cursor decode+map tests. Invoice/change pages stay non-null (server always returns a string).
6. **Generated response enums remain mostly closed** — Overview freshness and
   certificate-alert fields now use the generator-supported response-only
   `anyOf` pattern and preserve unknown raw values. Other response enums remain
   closed and must be widened in bounded feature waves before their façades ship.
7. **Full façade swap still open** — credential/auth management, KSeF connection
   management, remaining response-enum compatibility, and operation-by-operation
   live parity are required before Done.

## Upgrade path

1. ~~Promote auth middleware: `AuthTokenProviding` + org header parity + skip unauthenticated ops.~~ **Partial** (`946618b`) — provider + `/v1/auth/*` skip landed; refresh still app-layer.
2. ~~Align bank/inbox page `nextCursor` nullability with live server + hand-written DTO.~~ **Partial** (`16f81aa`).
3. Promote offline transport e2e toward live call-parity (real `URLSession` against mock server / TEST) — `OpenAPITestTransport` is **not** that Done claim.
4. Extend the write path (credential/auth manage + KSeF connection manage) behind the same opt-in style; SSE stays hand-written until separately spiked.
5. Only then consider env/compile flag or protocol swap behind `KSeFAPIClient`.
