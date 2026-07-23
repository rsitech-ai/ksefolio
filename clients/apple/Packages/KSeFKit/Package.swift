// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KSeFKit",
    platforms: [
        .iOS("26.0"),
        .macOS("26.0"),
    ],
    products: [
        .library(name: "KSeFDomain", targets: ["KSeFDomain"]),
        .library(name: "KSeFIntelligence", targets: ["KSeFIntelligence"]),
        .library(name: "KSeFFoundationModels", targets: ["KSeFFoundationModels"]),
        .library(name: "KSeFCoreML", targets: ["KSeFCoreML"]),
        .library(name: "KSeFSync", targets: ["KSeFSync"]),
        .library(name: "KSeFAPI", targets: ["KSeFAPI"]),
        // Generated OpenAPI contract types/client (design §16). KSeFAppSupport
        // links shipping Overview and financial-detail read slices; KSeFAPI
        // stays independent for the remaining operations.
        .library(name: "KSeFOpenAPIGenerated", targets: ["KSeFOpenAPIGenerated"]),
        // Generated→hand-written mappers and incremental façade boundary
        // (listInvoices / getInvoice / listBankTransactions / listReconciliationInbox /
        // listSyncRuns / listAuditEvents / listDeadLetterJobs / getClientPolicy /
        // listOrganizationMembers / listKsefConnections / getClientBootstrap /
        // getDashboard / getAgingReport / getCashFlowReport / getNotificationEvent /
        // getBankTransaction / getSyncRun / getClientChanges / getInvoiceSource /
        // getMyLatestExport / listSessions / getOrganizationExport /
        // downloadExportArtifact / reconcileObjectStore / registerDevice /
        // updateDevice / revokeDevice / rejectSuggestion / confirmSuggestion /
        // createManualSettlement / reverseSettlement / classifyBankTransaction /
        // createBankImport / reverseBankImport / updateClientPolicy /
        // createOrganizationExport / createDeletionRequest /
        // updateOrganizationMemberRole / enqueueSyncRun / revokeSession /
        // createSplitAllocations / createCombineAllocations /
        // requeueDeadLetterJob / putClientPolicy)
        // + auth middleware + live Client factory. KSeFAppSupport links
        // Overview, invoice detail, and bank-transaction detail; remaining
        // shipping operations still use hand-written KSeFAPI.
        .library(name: "KSeFOpenAPIMappers", targets: ["KSeFOpenAPIMappers"]),
        .library(name: "KSeFPersistence", targets: ["KSeFPersistence"]),
        .library(name: "KSeFAppSupport", targets: ["KSeFAppSupport"]),
        .library(name: "KSeFTestSupport", targets: ["KSeFTestSupport"]),
    ],
    dependencies: [
        // GRDB 7.4.1 + SQLCipher 4.7.0, packaged as a binary xcframework.
        .package(url: "https://github.com/duckduckgo/GRDB.swift", exact: "3.0.0"),
        // Pinned to match generator 1.13.0 (swift-openapi-generator from: 1.11.0).
        .package(url: "https://github.com/apple/swift-openapi-runtime", exact: "1.12.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", exact: "1.3.1"),
        .package(url: "https://github.com/apple/swift-http-types", exact: "1.6.0"),
    ],
    targets: [
        .target(name: "KSeFDomain"),
        .target(name: "KSeFIntelligence", dependencies: ["KSeFDomain"]),
        // Isolated like CoreAI27: canImport(FoundationModels) keeps CI green when
        // the module is absent; apps link this product only on Apple 26+ SDKs.
        .target(
            name: "KSeFFoundationModels",
            dependencies: ["KSeFDomain", "KSeFIntelligence"]
        ),
        // Optional Core ML adapters (design §21.5). Never linked into settlements.
        .target(
            name: "KSeFCoreML",
            dependencies: ["KSeFDomain", "KSeFIntelligence"],
            resources: [.process("Resources")]
        ),
        .target(name: "KSeFSync", dependencies: ["KSeFDomain"]),
        .target(name: "KSeFAPI", dependencies: ["KSeFDomain", "KSeFSync"]),
        // ponytail: ceiling — compile-linked Types/Client + mapper smoke
        // + opt-in listInvoices/getInvoice/listBankTransactions/listReconciliationInbox/
        // listSyncRuns/listAuditEvents/listDeadLetterJobs/getClientPolicy/
        // listOrganizationMembers/listKsefConnections/getClientBootstrap/getDashboard/
        // getAgingReport/getCashFlowReport/getNotificationEvent/getBankTransaction/
        // getSyncRun/getClientChanges/getInvoiceSource/getMyLatestExport/listSessions/
        // getOrganizationExport/downloadExportArtifact/reconcileObjectStore/
        // registerDevice/updateDevice/revokeDevice/rejectSuggestion/confirmSuggestion/
        // createManualSettlement/reverseSettlement/classifyBankTransaction/
        // createBankImport/reverseBankImport/updateClientPolicy/
        // createOrganizationExport/createDeletionRequest/
        // updateOrganizationMemberRole/enqueueSyncRun/revokeSession/
        // createSplitAllocations/createCombineAllocations/requeueDeadLetterJob/
        // putClientPolicy
        // façade spike
        // (stub/call-site) +
        // OpenAPIAuthMiddleware (AuthTokenProviding + unauthenticated skip list) +
        // OpenAPILiveClientFactory sketch (construct +
        // factory→listInvoices/getClientBootstrap/getDashboard/registerDevice/
        // createManualSettlement/enqueueSyncRun/revokeSession/
        // requeueDeadLetterJob/createSplitAllocations/createCombineAllocations/
        // putClientPolicy/confirmSuggestion/rejectSuggestion/reverseSettlement/
        // classifyBankTransaction/createBankImport/reverseBankImport/
        // updateDevice/revokeDevice/updateClientPolicy/
        // createOrganizationExport/createDeletionRequest/
        // updateOrganizationMemberRole/getInvoice/
        // listBankTransactions/listReconciliationInbox/
        // getBankTransaction/listSyncRuns/getAgingReport/
        // listSessions/getClientPolicy/getNotificationEvent/
        // getSyncRun/getCashFlowReport/listAuditEvents/
        // listDeadLetterJobs/listOrganizationMembers/
        // listKsefConnections/getClientChanges/reconcileObjectStore/
        // getMyLatestExport/getOrganizationExport/getInvoiceSource/
        // downloadExportArtifact
        // façade compose + offline ClientTransport e2e);
        // Overview and financial-detail read app links only; no full
        // operation-by-operation live parity or full swap. Upgrade:
        // response-enum compatibility + live parity per slice; credential/auth
        // + KSeF connection manage façades held out; then retire hand-written
        // DTOs.
        .target(
            name: "KSeFOpenAPIGenerated",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            path: "OpenAPI/Generated",
            exclude: ["GENERATED.md"]
        ),
        .target(
            name: "KSeFOpenAPIMappers",
            dependencies: [
                "KSeFOpenAPIGenerated",
                "KSeFDomain",
                "KSeFAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
        .target(
            name: "KSeFPersistence",
            dependencies: [
                "KSeFDomain",
                "KSeFSync",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .target(
            name: "KSeFAppSupport",
            dependencies: [
                "KSeFDomain",
                "KSeFAPI",
                "KSeFOpenAPIGenerated",
                "KSeFOpenAPIMappers",
                "KSeFPersistence",
                "KSeFSync",
                "KSeFIntelligence",
                "KSeFFoundationModels",
                "KSeFCoreML",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ]
        ),
        .target(
            name: "KSeFTestSupport",
            dependencies: ["KSeFDomain", "KSeFIntelligence", "KSeFSync"]
        ),
        .testTarget(name: "KSeFDomainTests", dependencies: ["KSeFDomain"]),
        .testTarget(
            name: "KSeFIntelligenceTests",
            dependencies: [
                "KSeFIntelligence",
                "KSeFFoundationModels",
                "KSeFCoreML",
                "KSeFTestSupport",
                "KSeFDomain",
            ]
        ),
        .testTarget(
            name: "KSeFCoreMLTests",
            dependencies: ["KSeFCoreML", "KSeFIntelligence", "KSeFDomain"]
        ),
        .testTarget(
            name: "KSeFSyncTests",
            dependencies: ["KSeFSync", "KSeFTestSupport"]
        ),
        .testTarget(name: "KSeFAPITests", dependencies: ["KSeFAPI"]),
        .testTarget(
            name: "KSeFOpenAPIGeneratedTests",
            dependencies: [
                "KSeFOpenAPIGenerated",
                "KSeFOpenAPIMappers",
                "KSeFDomain",
                "KSeFAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
        .testTarget(
            name: "KSeFPersistenceTests",
            dependencies: [
                "KSeFPersistence",
                "KSeFTestSupport",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "KSeFAppSupportTests",
            dependencies: [
                "KSeFAppSupport",
                "KSeFAPI",
                "KSeFDomain",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ]
        ),
        // Live end-to-end suite; every test is skipped unless the
        // KSEFOLIO_E2E_* environment variables point at a running server.
        .testTarget(
            name: "KSeFEndToEndTests",
            dependencies: [
                "KSeFAppSupport",
                "KSeFAPI",
                "KSeFPersistence",
                "KSeFSync",
                "KSeFDomain",
            ]
        ),
    ]
)
