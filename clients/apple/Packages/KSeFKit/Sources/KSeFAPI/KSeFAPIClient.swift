import Foundation
import KSeFDomain
import KSeFSync

/// URLSession client for the public contract. Every call attaches a Bearer
/// token from the configured provider; POSTs additionally carry a fresh
/// Idempotency-Key. When an organization is selected, authenticated requests
/// also send `X-KSeF-Organization` so the server scopes change feed / RLS.
public actor KSeFAPIClient {
    private let configuration: APIClientConfiguration
    private let session: URLSession
    /// Active organization for request scoping. Nil omits the header (server
    /// falls back to first membership — clients should always set this after bootstrap).
    private var organizationID: String?

    public init(configuration: APIClientConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    /// Sets the organization header for subsequent authenticated calls.
    public func setOrganizationID(_ id: String?) {
        organizationID = id
    }

    // MARK: - Endpoints

    public func bootstrap() async throws -> BootstrapDTO {
        try await get(path: "/v1/client/bootstrap")
    }

    public func changesPage(after cursor: String?, limit: Int) async throws -> ChangePageDTO {
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor {
            query.insert(URLQueryItem(name: "cursor", value: cursor), at: 0)
        }
        return try await get(path: "/v1/client/changes", query: query)
    }

    public func clientPolicy() async throws -> ClientPolicyDTO {
        try await get(path: "/v1/client-policy")
    }

    /// Partial policy update (`PATCH`). Requires `client_policy.manage`.
    public func updateClientPolicy(_ update: ClientPolicyUpdateDTO) async throws -> ClientPolicyDTO {
        try await patch(path: "/v1/client-policy", body: update)
    }

    /// Same body as PATCH; `PUT` for clients that prefer full-replace semantics.
    public func putClientPolicy(_ update: ClientPolicyUpdateDTO) async throws -> ClientPolicyDTO {
        try await put(path: "/v1/client-policy", body: update)
    }

    public func registerDevice(_ registration: DeviceRegistrationDTO) async throws -> DeviceDTO {
        try await post(path: "/v1/devices", body: registration, authenticated: true)
    }

    /// Device sessions for the authenticated user (`GET /v1/sessions`).
    public func listSessions() async throws -> SessionListDTO {
        try await get(path: "/v1/sessions")
    }

    public func listInvoices(
        cursor: String? = nil,
        limit: Int? = nil,
        direction: InvoiceDirection? = nil
    ) async throws -> InvoicePageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let direction {
            query.append(URLQueryItem(name: "direction", value: direction.rawValue))
        }
        return try await get(path: "/v1/invoices", query: query)
    }

    public func invoice(id: InvoiceID) async throws -> InvoiceDetailDTO {
        try await get(path: "/v1/invoices/\(id.rawValue)")
    }

    /// Rotating refresh-token exchange. Unauthenticated: the refresh token in
    /// the body is the credential.
    public func authToken(refreshToken: String) async throws -> TokenResponseDTO {
        try await post(
            path: "/v1/auth/token",
            body: TokenRequestDTO(refreshToken: refreshToken),
            authenticated: false
        )
    }

    /// First sign-in: exchanges a one-time enrollment token for a session.
    /// Unauthenticated: the enrollment token in the body is the credential.
    public func authToken(
        enrollmentToken: String,
        platform: String,
        appVersion: String? = nil,
        osVersion: String? = nil
    ) async throws -> TokenResponseDTO {
        try await post(
            path: "/v1/auth/token",
            body: EnrollmentRequestDTO(
                enrollmentToken: enrollmentToken,
                platform: platform,
                appVersion: appVersion,
                osVersion: osVersion
            ),
            authenticated: false
        )
    }

    /// OIDC Authorization Code + PKCE exchange against the backend facade.
    public func authToken(
        authorizationCode: String,
        codeVerifier: String,
        redirectURI: String,
        platform: String,
        appVersion: String? = nil,
        osVersion: String? = nil
    ) async throws -> TokenResponseDTO {
        try await post(
            path: "/v1/auth/token",
            body: AuthorizationCodeRequestDTO(
                code: authorizationCode,
                codeVerifier: codeVerifier,
                redirectURI: redirectURI,
                platform: platform,
                appVersion: appVersion,
                osVersion: osVersion
            ),
            authenticated: false
        )
    }

    public func createBankImport(
        _ body: BankImportCreateDTO,
        organizationID: OrganizationID? = nil
    ) async throws -> BankImportDTO {
        try await post(
            path: "/v1/bank-imports",
            body: body,
            authenticated: true,
            organizationID: organizationID
        )
    }

    public func reverseBankImport(
        id: String,
        reason: String? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> BankImportDTO {
        try await post(
            path: "/v1/bank-imports/\(id)/reverse",
            body: BankImportReverseDTO(reason: reason),
            authenticated: true,
            organizationID: organizationID
        )
    }

    public func listBankTransactions(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> BankTransactionPageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await get(path: "/v1/bank-transactions", query: query)
    }

    /// Org-scoped bank transaction by id (`GET /v1/bank-transactions/{id}`).
    public func bankTransaction(id: BankTransactionID) async throws -> BankTransactionSummary {
        try await get(path: "/v1/bank-transactions/\(id.rawValue)")
    }

    public func reconciliationInbox(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> ReconciliationInboxPageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await get(path: "/v1/reconciliation/inbox", query: query)
    }

    public func confirmSuggestion(
        id: SuggestionID,
        expectedResourceVersion: String,
        reason: String? = nil,
        amount: Money? = nil,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> ReconciliationReviewResultDTO {
        try await post(
            path: "/v1/reconciliation/suggestions/\(id.rawValue)/confirm",
            body: ReconciliationReviewRequestDTO(
                expectedResourceVersion: expectedResourceVersion,
                reason: reason,
                amount: amount
            ),
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }

    public func rejectSuggestion(
        id: SuggestionID,
        expectedResourceVersion: String,
        reason: String? = nil,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> ReconciliationReviewResultDTO {
        try await post(
            path: "/v1/reconciliation/suggestions/\(id.rawValue)/reject",
            body: ReconciliationReviewRequestDTO(
                expectedResourceVersion: expectedResourceVersion,
                reason: reason
            ),
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }


    public func createManualSettlement(
        _ body: ManualSettlementRequestDTO,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> ManualSettlementResultDTO {
        try await post(
            path: "/v1/settlements/manual",
            body: body,
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }

    public func createSplitAllocations(
        _ body: SplitAllocationRequestDTO,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> SplitAllocationResultDTO {
        try await post(
            path: "/v1/settlements/allocations",
            body: body,
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }

    public func createCombineAllocations(
        _ body: CombineAllocationRequestDTO,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> CombineAllocationResultDTO {
        try await post(
            path: "/v1/settlements/allocations/combine",
            body: body,
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }

    public func classifyBankTransaction(
        id: BankTransactionID,
        reason: String,
        note: String? = nil,
        expectedResourceVersion: String,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> ClassifyBankTransactionResultDTO {
        try await post(
            path: "/v1/bank-transactions/\(id.rawValue)/classify",
            body: ClassifyBankTransactionRequestDTO(
                reason: reason,
                note: note,
                expectedResourceVersion: expectedResourceVersion
            ),
            authenticated: true,
            idempotencyKey: idempotencyKey,
            organizationID: organizationID
        )
    }

    public func reverseSettlement(
        id: String,
        reason: String,
        expectedResourceVersion: String,
        organizationID: OrganizationID? = nil
    ) async throws -> SettlementReverseResultDTO {
        try await post(
            path: "/v1/settlements/\(id)/reverse",
            body: SettlementReverseRequestDTO(
                reason: reason,
                expectedResourceVersion: expectedResourceVersion
            ),
            authenticated: true,
            organizationID: organizationID
        )
    }

    /// Authoritative Overview projections for the active organization.
    public func dashboard() async throws -> DashboardOverviewDTO {
        try await get(path: "/v1/dashboard")
    }

    /// Receivables/payables aging buckets (`dashboard.read`).
    public func agingReport() async throws -> AgingReportDTO {
        try await get(path: "/v1/reports/aging")
    }

    /// Upcoming receivables/payables by due-date window (`dashboard.read`).
    public func cashFlowReport() async throws -> CashFlowReportDTO {
        try await get(path: "/v1/reports/cash-flow")
    }

    /// Organization members (email + role).
    public func listOrganizationMembers(
        organizationID: String
    ) async throws -> OrganizationMemberListDTO {
        try await get(path: "/v1/organizations/\(organizationID)/members")
    }

    /// Change a member role (`organization.manage`).
    public func updateOrganizationMemberRole(
        organizationID: String,
        userID: String,
        role: String
    ) async throws -> OrganizationMemberDTO {
        try await put(
            path: "/v1/organizations/\(organizationID)/members/\(userID)",
            body: OrganizationMemberRoleUpdateDTO(role: role)
        )
    }

    public func listKsefConnections() async throws -> KsefConnectionListDTO {
        try await get(path: "/v1/ksef-connections")
    }

    /// Dead-lettered jobs for the active organization (`jobs.dead_letters`).
    public func listSyncRuns(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> SyncRunPageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await get(path: "/v1/sync-runs", query: query)
    }

    public func syncRun(id: String) async throws -> SyncRunDTO {
        try await get(path: "/v1/sync-runs/\(id)")
    }

    public func enqueueSyncRun() async throws -> SyncRunDTO {
        try await post(
            path: "/v1/sync-runs",
            body: EmptyJSONObject(),
            authenticated: true
        )
    }

    public func listDeadLetters(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> DeadLetterJobPageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await get(path: "/v1/jobs/dead-letters", query: query)
    }

    /// Report-only object-store ↔ `raw_documents` reconcile (`organization.manage`).
    ///
    /// Never deletes store objects. Empty JSON body (contract has no request schema).
    public func reconcileObjectStore() async throws -> ObjectStoreReconcileReportDTO {
        try await post(
            path: "/v1/ops/object-store/reconcile",
            body: EmptyJSONObject(),
            authenticated: true
        )
    }

    /// Requeue a dead-lettered job. Sends `Idempotency-Key` like other POSTs.
    public func requeueDeadLetterJob(id: String) async throws -> RequeuedJobDTO {
        try await post(
            path: "/v1/jobs/\(id)/requeue",
            body: EmptyJSONObject(),
            authenticated: true
        )
    }

    /// Cursor-paginated audit events (`audit.read`).
    public func listAuditEvents(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> AuditEventPageDTO {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return try await get(path: "/v1/audit-events", query: query)
    }

    /// Authorized notification detail after an opaque push/deep link.
    public func notificationEvent(id: String) async throws -> NotificationEventDTO {
        try await get(path: "/v1/notification-events/\(id)")
    }

    /// Enqueue org privacy export (`invoice.read`; `includeRaw` needs `invoice.export_raw`).
    public func createOrganizationExport(
        organizationID: String,
        request: OrganizationExportRequestDTO = .init()
    ) async throws -> OrganizationExportDTO {
        try await post(
            path: "/v1/organizations/\(organizationID)/exports",
            body: request,
            authenticated: true
        )
    }

    public func organizationExport(
        organizationID: String,
        exportID: String
    ) async throws -> OrganizationExportDTO {
        try await get(path: "/v1/organizations/\(organizationID)/exports/\(exportID)")
    }

    public func myLatestExport() async throws -> OrganizationExportDTO {
        try await get(path: "/v1/me/export")
    }

    /// Download a completed privacy export via opaque token (`downloadPath` suffix).
    public func downloadExportArtifact(downloadToken: String) async throws -> (Data, String?) {
        var request = URLRequest(
            url: try makeURL(path: "/v1/exports/download/\(downloadToken)", query: [])
        )
        request.httpMethod = "GET"
        try await authorize(&request)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if let problem = try? JSONDecoder().decode(ProblemDetails.self, from: data) {
                throw APIError.problem(problem)
            }
            throw APIError.invalidResponse
        }
        let disposition = http.value(forHTTPHeaderField: "Content-Disposition")
        let filename = disposition.flatMap { header -> String? in
            guard let range = header.range(of: "filename=") else { return nil }
            var value = String(header[range.upperBound...])
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\";"))
            return value.isEmpty ? nil : value
        }
        return (data, filename)
    }

    public func createDeletionRequest(
        _ body: DeletionRequestCreateDTO = .init()
    ) async throws -> DeletionRequestDTO {
        try await post(path: "/v1/me/deletion-request", body: body, authenticated: true)
    }

    /// Update push token / device metadata for the current session device.
    public func updateDevice(
        id: String,
        registration: DeviceRegistrationDTO
    ) async throws -> DeviceDTO {
        try await patch(path: "/v1/devices/\(id)", body: registration)
    }


    public func downloadInvoiceSource(id: InvoiceID) async throws -> (Data, String?) {
        var request = URLRequest(url: try makeURL(path: "/v1/invoices/\(id.rawValue)/source", query: []))
        request.httpMethod = "GET"
        try await authorize(&request)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if let problem = try? JSONDecoder().decode(ProblemDetails.self, from: data) { throw APIError.problem(problem) }
            throw APIError.invalidResponse
        }
        let disposition = http.value(forHTTPHeaderField: "Content-Disposition")
        let filename = disposition.flatMap { header -> String? in
            guard let range = header.range(of: "filename=") else { return nil }
            var value = String(header[range.upperBound...])
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\";"))
            return value.isEmpty ? nil : value
        }
        return (data, filename)
    }

    // MARK: - Transport

    private func get<Response: Decodable>(
        path: String,
        query: [URLQueryItem] = []
    ) async throws -> Response {
        var request = URLRequest(url: try makeURL(path: path, query: query))
        request.httpMethod = "GET"
        try await authorize(&request)
        return try await perform(request)
    }

    private func patch<Body: Encodable, Response: Decodable>(
        path: String,
        body: Body
    ) async throws -> Response {
        try await sendJSON(method: "PATCH", path: path, body: body)
    }

    private func put<Body: Encodable, Response: Decodable>(
        path: String,
        body: Body
    ) async throws -> Response {
        try await sendJSON(method: "PUT", path: path, body: body)
    }

    private func sendJSON<Body: Encodable, Response: Decodable>(
        method: String,
        path: String,
        body: Body
    ) async throws -> Response {
        var request = URLRequest(url: try makeURL(path: path, query: []))
        request.httpMethod = method
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await authorize(&request)
        return try await perform(request)
    }

    private func post<Body: Encodable, Response: Decodable>(
        path: String,
        body: Body,
        authenticated: Bool,
        idempotencyKey: UUID? = nil,
        organizationID: OrganizationID? = nil
    ) async throws -> Response {
        var request = URLRequest(url: try makeURL(path: path, query: []))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            (idempotencyKey ?? UUID()).uuidString,
            forHTTPHeaderField: "Idempotency-Key"
        )
        if authenticated {
            try await authorize(
                &request,
                organizationID: organizationID?.rawValue
            )
        }
        return try await perform(request)
    }

    private func authorize(
        _ request: inout URLRequest,
        organizationID explicitOrganizationID: String? = nil
    ) async throws {
        // Bind request scope before token refresh can suspend the actor. A
        // concurrent organization switch must affect only subsequent calls,
        // never retarget a request that already began authorization.
        let requestOrganizationID = explicitOrganizationID ?? organizationID
        let token = try await configuration.tokenProvider.validAccessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let requestOrganizationID {
            request.setValue(
                requestOrganizationID,
                forHTTPHeaderField: "X-KSeF-Organization"
            )
        }
    }

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        guard
            var components = URLComponents(
                url: configuration.baseURL, resolvingAgainstBaseURL: true
            )
        else { throw APIError.invalidResponse }
        components.path += path
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw APIError.invalidResponse }
        return url
    }

    private func perform<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if let problem = try? JSONDecoder().decode(ProblemDetails.self, from: data) {
                throw APIError.problem(problem)
            }
            throw APIError.invalidResponse
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }
}

extension KSeFAPIClient: ChangeFeed {
    public func changes(after cursor: String?, limit: Int) async throws -> ChangePage {
        try await changesPage(after: cursor, limit: limit).changePage()
    }
}

extension KSeFAPIClient {
    /// Opens the authenticated SSE byte stream (`GET /v1/client/events`).
    func openEventByteStream(
        lastEventID: String?
    ) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var request = URLRequest(url: try makeURL(path: "/v1/client/events", query: []))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let lastEventID, !lastEventID.isEmpty {
            request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
        }
        try await authorize(&request)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        return (bytes, http)
    }
}

/// Encodes as `{}` for POSTs with no request body (requeue).
private struct EmptyJSONObject: Encodable {}

private struct TokenRequestDTO: Encodable {
    let grantType = "refresh_token"
    let refreshToken: String

    private enum CodingKeys: String, CodingKey {
        case grantType = "grant_type"
        case refreshToken
    }
}

private struct EnrollmentRequestDTO: Encodable {
    let grantType = "enrollment_token"
    let enrollmentToken: String
    let platform: String
    let appVersion: String?
    let osVersion: String?
}

private struct AuthorizationCodeRequestDTO: Encodable {
    let grantType = "authorization_code"
    let code: String
    let codeVerifier: String
    let redirectURI: String
    let platform: String
    let appVersion: String?
    let osVersion: String?
}
