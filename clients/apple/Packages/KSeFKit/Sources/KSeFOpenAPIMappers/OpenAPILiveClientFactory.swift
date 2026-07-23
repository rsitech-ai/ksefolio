import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

import KSeFAPI
import KSeFOpenAPIGenerated

/// RFC 3339 transcoder that accepts both whole and fractional seconds.
///
/// `ISO8601DateTranscoder` defaults to Foundation's whole-second formatter,
/// while the Rust server's Chrono encoder emits valid RFC 3339 timestamps with
/// fractional seconds. Keep both representations interoperable at the shared
/// generated-client boundary.
private struct KSeFRFC3339DateTranscoder: DateTranscoder, @unchecked Sendable {
    private let lock = NSLock()
    private let fractionalFormatter: ISO8601DateFormatter
    private let wholeSecondFormatter: ISO8601DateFormatter

    init() {
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.fractionalFormatter = fractionalFormatter

        let wholeSecondFormatter = ISO8601DateFormatter()
        wholeSecondFormatter.formatOptions = [.withInternetDateTime]
        self.wholeSecondFormatter = wholeSecondFormatter
    }

    func encode(_ date: Date) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalFormatter.string(from: date)
    }

    func decode(_ dateString: String) throws -> Date {
        lock.lock()
        defer { lock.unlock() }
        if let date = fractionalFormatter.date(from: dateString)
            ?? wholeSecondFormatter.date(from: dateString)
        {
            return date
        }
        throw DecodingError.dataCorrupted(
            .init(
                codingPath: [],
                debugDescription: "Expected an RFC 3339 date-time string."
            )
        )
    }
}

/// Builds a generated `Client` with `URLSessionTransport` + `OpenAPIAuthMiddleware`.
///
/// `KSeFAppSupport` adopts generated façades behind app-owned interfaces one
/// vertical slice at a time. Overview, invoice detail, and bank transaction
/// detail are shipping slices; remaining flows continue through
/// `KSeFAPIClient` until they receive equivalent parity and runtime proof.
/// Constructing a client does **not** hit the network.
///
/// Accepts `AuthTokenProviding` (same protocol as hand-written client) and
/// wires the auth middleware skip list for unauthenticated `/v1/auth/*` ops.
/// Token acquisition and refresh remain owned by the injected provider.
///
/// ponytail: ceiling — factory wires transport + auth middleware; offline
/// `ClientTransport` inject proves factory→`listInvoices` /
/// `getClientBootstrap` / `getDashboard` / `registerDevice` /
/// `createManualSettlement` / `enqueueSyncRun` / `revokeSession` /
/// `requeueDeadLetterJob` / `createSplitAllocations` /
/// `createCombineAllocations` / `putClientPolicy` /
/// `confirmSuggestion` / `rejectSuggestion` / `reverseSettlement` /
/// `classifyBankTransaction` / `createBankImport` / `reverseBankImport` /
/// `updateDevice` / `revokeDevice` / `updateClientPolicy` /
/// `createOrganizationExport` / `createDeletionRequest` /
/// `updateOrganizationMemberRole` / `getInvoice` /
/// `listBankTransactions` / `listReconciliationInbox` /
/// `getBankTransaction` / `listSyncRuns` / `getAgingReport` /
/// `listSessions` / `getClientPolicy` / `getNotificationEvent` /
/// `getSyncRun` / `getCashFlowReport` / `listAuditEvents` /
/// `listDeadLetterJobs` / `listOrganizationMembers` /
/// `listKsefConnections` / `getClientChanges` /
/// `reconcileObjectStore` / `getMyLatestExport` /
/// `getOrganizationExport` / `getInvoiceSource` /
/// `downloadExportArtifact`
/// canned JSON→DTO / binary bytes+disposition / `204` void
/// (no real network; forty-four ops).
/// Live iOS Overview parity is proven. Invoice/bank detail now ship through
/// generated façades; the remaining operations are not yet live swap claims.
package enum OpenAPILiveClientFactory {
    /// Returns a generated client whose organization scope is resolved for
    /// every authenticated request.
    package static func makeClient(
        serverURL: URL,
        tokenProvider: any AuthTokenProviding,
        organizationProvider: any OrganizationIDProviding,
        transport: any ClientTransport = URLSessionTransport()
    ) -> Client {
        Client(
            serverURL: serverURL,
            configuration: .init(dateTranscoder: KSeFRFC3339DateTranscoder()),
            transport: transport,
            middlewares: [
                OpenAPIAuthMiddleware(
                    tokenProvider: tokenProvider,
                    organizationProvider: organizationProvider
                )
            ]
        )
    }

    /// Returns a generated `Client` ready for façade wrap (no request issued
    /// until an operation runs). Pass a test `ClientTransport` for offline e2e.
    package static func makeClient(
        serverURL: URL,
        tokenProvider: any AuthTokenProviding,
        organizationID: String? = nil,
        transport: any ClientTransport = URLSessionTransport()
    ) -> Client {
        Client(
            serverURL: serverURL,
            configuration: .init(dateTranscoder: KSeFRFC3339DateTranscoder()),
            transport: transport,
            middlewares: [
                OpenAPIAuthMiddleware(
                    tokenProvider: tokenProvider,
                    organizationID: organizationID
                )
            ]
        )
    }

    /// Fixed-token convenience for tests and offline factory sketches.
    package static func makeClient(
        serverURL: URL,
        bearerToken: String,
        organizationID: String? = nil,
        transport: any ClientTransport = URLSessionTransport()
    ) -> Client {
        makeClient(
            serverURL: serverURL,
            tokenProvider: OpenAPIStaticTokenProvider(token: bearerToken),
            organizationID: organizationID,
            transport: transport
        )
    }
}
