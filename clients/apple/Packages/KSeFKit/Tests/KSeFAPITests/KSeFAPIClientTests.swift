import Foundation
import Synchronization
import Testing

import KSeFDomain

@testable import KSeFAPI

/// URLProtocol stub keyed by request path, so parallel tests never collide as
/// long as each test uses distinct endpoints.
final class StubURLProtocol: URLProtocol {
    struct StubResponse {
        let statusCode: Int
        let body: Data
        let contentType: String

        init(statusCode: Int, body: Data, contentType: String = "application/json") {
            self.statusCode = statusCode
            self.body = body
            self.contentType = contentType
        }
    }

    struct CapturedRequest: Sendable {
        let url: URL?
        let method: String?
        let headers: [String: String]
        let body: Data?
    }

    static let stubs = Mutex<[String: StubResponse]>([:])
    static let captured = Mutex<[CapturedRequest]>([])

    static func requests(forPath path: String) -> [CapturedRequest] {
        captured.withLock { $0.filter { $0.url?.path == path } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.captured.withLock {
            $0.append(
                CapturedRequest(
                    url: request.url,
                    method: request.httpMethod,
                    headers: request.allHTTPHeaderFields ?? [:],
                    body: request.httpBody ?? request.httpBodyStream.map(Self.drain)
                )
            )
        }
        guard
            let url = request.url,
            let stub = Self.stubs.withLock({ $0[url.path] }),
            let response = HTTPURLResponse(
                url: url,
                statusCode: stub.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": stub.contentType]
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func drain(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

final class CancellingURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
    }

    override func stopLoading() {}
}

private struct StaticTokenProvider: AuthTokenProviding {
    let token: String

    func validAccessToken() async throws -> String { token }
}

private actor TokenGate {
    private var tokenContinuation: CheckedContinuation<String, Never>?
    private var requestContinuation: CheckedContinuation<Void, Never>?

    func token() async -> String {
        await withCheckedContinuation { continuation in
            tokenContinuation = continuation
            requestContinuation?.resume()
            requestContinuation = nil
        }
    }

    func waitUntilRequested() async {
        guard tokenContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            requestContinuation = continuation
        }
    }

    func release(token: String) {
        tokenContinuation?.resume(returning: token)
        tokenContinuation = nil
    }
}

private struct DelayedTokenProvider: AuthTokenProviding {
    let gate: TokenGate

    func validAccessToken() async throws -> String {
        await gate.token()
    }
}

private func makeClient(token: String = "test-token") throws -> KSeFAPIClient {
    try makeClient(tokenProvider: StaticTokenProvider(token: token))
}

private func makeClient(
    tokenProvider: any AuthTokenProviding
) throws -> KSeFAPIClient {
    // Suite is serialized; clear captures so `.last` / `.first` assertions stay local.
    StubURLProtocol.captured.withLock { $0.removeAll() }
    let sessionConfiguration = URLSessionConfiguration.ephemeral
    sessionConfiguration.protocolClasses = [StubURLProtocol.self]
    let configuration = APIClientConfiguration(
        baseURL: try #require(URL(string: "https://api.ksef.test")),
        tokenProvider: tokenProvider
    )
    return KSeFAPIClient(
        configuration: configuration,
        session: URLSession(configuration: sessionConfiguration)
    )
}

@Suite(.serialized) struct KSeFAPIClientTests {
    @Test func bootstrapSendsBearerAndDecodes() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/client/bootstrap"] = .init(statusCode: 200, body: Fixtures.bootstrap)
        }
        let client = try makeClient(token: "token-abc")

        let bootstrap = try await client.bootstrap()

        #expect(bootstrap.changeCursor == "cur-42")
        #expect(bootstrap.invoices?.count == 1)
        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/client/bootstrap").first
        )
        #expect(request.method == "GET")
        #expect(request.headers["Authorization"] == "Bearer token-abc")
        #expect(request.headers["Idempotency-Key"] == nil)
        #expect(request.headers["X-KSeF-Organization"] == nil)
    }

    @Test func authenticatedRequestsSendOrganizationHeaderWhenSet() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/dashboard"] = .init(statusCode: 200, body: Fixtures.dashboard)
        }
        let client = try makeClient(token: "token-org")
        await client.setOrganizationID("org-selected")

        _ = try await client.dashboard()

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/dashboard").last
        )
        #expect(request.headers["Authorization"] == "Bearer token-org")
        #expect(request.headers["X-KSeF-Organization"] == "org-selected")
    }

    @Test func authenticatedRequestKeepsOrganizationThatStartedAuthorization() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/sync-runs"] = .init(
                statusCode: 200,
                body: Data(
                    """
                    {
                      "id": "run-org-a",
                      "organizationID": "org-a",
                      "status": "queued",
                      "startedAt": "2026-07-23T10:00:00Z",
                      "errorQuarantineCount": 0
                    }
                    """.utf8
                )
            )
        }
        let gate = TokenGate()
        let client = try makeClient(tokenProvider: DelayedTokenProvider(gate: gate))
        await client.setOrganizationID("org-a")

        let requestTask = Task {
            try await client.enqueueSyncRun()
        }
        await gate.waitUntilRequested()
        await client.setOrganizationID("org-b")
        await gate.release(token: "token-org-a")

        let run = try await requestTask.value

        #expect(run.organizationID == "org-a")
        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/sync-runs").last
        )
        #expect(request.headers["Authorization"] == "Bearer token-org-a")
        #expect(request.headers["X-KSeF-Organization"] == "org-a")
    }

    @Test func financialRequestUsesExplicitOrganizationInsteadOfActiveSelection() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/settlements/event-a/reverse"] = .init(
                statusCode: 200,
                body: Data(
                    """
                    {
                      "settlementEventID": "event-reversal",
                      "reversesEventID": "event-a",
                      "invoiceID": "inv-a",
                      "amount": {"amount": "10.00", "currency": "PLN"},
                      "paymentState": "unpaid",
                      "openAmount": {"amount": "10.00", "currency": "PLN"},
                      "resourceVersion": "v2"
                    }
                    """.utf8
                )
            )
        }
        let client = try makeClient(token: "token-org")
        await client.setOrganizationID("org-b")

        _ = try await client.reverseSettlement(
            id: "event-a",
            reason: "correction",
            expectedResourceVersion: "v1",
            organizationID: OrganizationID(rawValue: "org-a")
        )

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/settlements/event-a/reverse").last
        )
        #expect(request.headers["X-KSeF-Organization"] == "org-a")
    }

    @Test func cancelledURLSessionRequestPreservesCancellation() async throws {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [CancellingURLProtocol.self]
        let client = KSeFAPIClient(
            configuration: APIClientConfiguration(
                baseURL: try #require(URL(string: "https://api.ksef.test")),
                tokenProvider: StaticTokenProvider(token: "test-token")
            ),
            session: URLSession(configuration: sessionConfiguration)
        )

        do {
            _ = try await client.dashboard()
            Issue.record("expected cancellation")
        } catch is CancellationError {
            // Expected: cancelled view tasks must not become transport failures.
        } catch {
            Issue.record("expected CancellationError, received \(type(of: error))")
        }
    }

    @Test func authTokenPostsRotationRequestWithIdempotencyKey() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/auth/token"] = .init(statusCode: 200, body: Fixtures.token)
        }
        let client = try makeClient()

        let tokens = try await client.authToken(refreshToken: "rt-old")

        #expect(tokens.accessToken == "at-new")
        #expect(tokens.expiresIn == 900)
        #expect(tokens.refreshToken == "rt-rotated")

        let request = try #require(StubURLProtocol.requests(forPath: "/v1/auth/token").first)
        #expect(request.method == "POST")
        #expect(request.headers["Authorization"] == nil)
        let idempotencyKey = try #require(request.headers["Idempotency-Key"])
        #expect(UUID(uuidString: idempotencyKey) != nil)

        let body = try JSONSerialization.jsonObject(
            with: try #require(request.body)
        ) as? [String: String]
        #expect(body == ["grant_type": "refresh_token", "refreshToken": "rt-old"])
    }

    @Test func changesFeedConformanceMapsPage() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/client/changes"] = .init(statusCode: 200, body: Fixtures.changePage)
        }
        let client = try makeClient()

        let page = try await client.changes(after: "6", limit: 100)

        #expect(page.changes.count == 2)
        #expect(page.nextCursor == "8")
        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/client/changes").first
        )
        let query = try #require(request.url?.query)
        #expect(query.contains("cursor=6"))
        #expect(query.contains("limit=100"))
    }

    @Test func problemResponseThrowsTypedError() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/client-policy"] = .init(
                statusCode: 409,
                body: Fixtures.problem,
                contentType: "application/problem+json"
            )
        }
        let client = try makeClient()

        do {
            _ = try await client.clientPolicy()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(problem) {
            #expect(problem.code == "resource.versionConflict")
            #expect(problem.status == 409)
            #expect(problem.isVersionConflict)
        }
    }

    @Test func updateClientPolicyPatchesAndPutsJSON() async throws {
        let policyBody = Data(
            """
            {
              "aiPolicy": "aiDisabled",
              "spotlightIndexingAllowed": true,
              "cacheRetentionDays": 30,
              "notificationPreviewAllowed": false,
              "requireLocalAuthForSensitiveActions": true
            }
            """.utf8
        )
        StubURLProtocol.stubs.withLock {
            $0["/v1/client-policy"] = .init(statusCode: 200, body: policyBody)
        }
        let client = try makeClient()

        let patched = try await client.updateClientPolicy(
            ClientPolicyUpdateDTO(cacheRetentionDays: 30)
        )
        #expect(patched.aiPolicy == "aiDisabled")
        #expect(patched.cacheRetentionDays == 30)
        #expect(patched.requireLocalAuthForSensitiveActions == true)

        let put = try await client.putClientPolicy(
            ClientPolicyUpdateDTO(
                aiPolicy: "aiDisabled",
                spotlightIndexingAllowed: true,
                cacheRetentionDays: 30,
                notificationPreviewAllowed: false,
                requireLocalAuthForSensitiveActions: true
            )
        )
        #expect(put.spotlightIndexingAllowed == true)

        let requests = StubURLProtocol.requests(forPath: "/v1/client-policy")
        #expect(requests.contains(where: { $0.method == "PATCH" }))
        #expect(requests.contains(where: { $0.method == "PUT" }))
    }

    @Test func createBankImportPostsBase64WithIdempotencyKey() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/bank-imports"] = .init(statusCode: 202, body: Fixtures.bankImport)
        }
        let client = try makeClient()

        let imported = try await client.createBankImport(
            BankImportCreateDTO(formatHint: "camt.053", contentBase64: "QUJD")
        )
        #expect(imported.id == "imp-1")
        #expect(imported.status == "committed")

        let request = try #require(StubURLProtocol.requests(forPath: "/v1/bank-imports").last)
        #expect(request.method == "POST")
        #expect(request.headers["Authorization"] == "Bearer test-token")
        let idempotencyKey = try #require(request.headers["Idempotency-Key"])
        #expect(UUID(uuidString: idempotencyKey) != nil)
        let body = try JSONSerialization.jsonObject(with: try #require(request.body)) as? [String: Any]
        #expect(body?["formatHint"] as? String == "camt.053")
        #expect(body?["contentBase64"] as? String == "QUJD")
    }

    @Test func reverseBankImportPostsIdempotencyKey() async throws {
        let reversed = Data(
            """
            {
              "id": "imp-1",
              "status": "reversed",
              "formatId": "camt.053",
              "sourceSha256": "abc123",
              "transactionCount": 2,
              "resourceVersion": "2"
            }
            """.utf8
        )
        StubURLProtocol.stubs.withLock {
            $0["/v1/bank-imports/imp-1/reverse"] = .init(statusCode: 200, body: reversed)
        }
        let client = try makeClient()

        let result = try await client.reverseBankImport(id: "imp-1", reason: "recalled")
        #expect(result.status == "reversed")
        #expect(result.resourceVersion == "2")

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/bank-imports/imp-1/reverse").last
        )
        #expect(request.method == "POST")
        let idempotencyKey = try #require(request.headers["Idempotency-Key"])
        #expect(UUID(uuidString: idempotencyKey) != nil)
        let body = try JSONSerialization.jsonObject(with: try #require(request.body)) as? [String: Any]
        #expect(body?["reason"] as? String == "recalled")
    }

    @Test func reconciliationInboxDecodesSuggestions() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/reconciliation/inbox"] = .init(
                statusCode: 200, body: Fixtures.reconciliationInbox
            )
        }
        let client = try makeClient()

        let page = try await client.reconciliationInbox(limit: 50)
        #expect(page.suggestions.count == 1)
        #expect(page.suggestions[0].confidence == 100)
    }

    @Test func listBankTransactionsDecodesPage() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/bank-transactions"] = .init(
                statusCode: 200, body: Fixtures.bankTransactionPage
            )
        }
        let client = try makeClient()

        let page = try await client.listBankTransactions(limit: 50)
        #expect(page.transactions.count == 1)
        #expect(page.transactions[0].id.rawValue == "btx-1")
    }

    @Test func bankTransactionFetchesByID() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/bank-transactions/btx-1"] = .init(
                statusCode: 200, body: Fixtures.bankTransaction
            )
        }
        let client = try makeClient()

        let tx = try await client.bankTransaction(id: BankTransactionID(rawValue: "btx-1"))
        #expect(tx.id.rawValue == "btx-1")
        #expect(tx.amount.rawAmount == "123.45")
        #expect(tx.counterpartyName == "Kontrahent")

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/bank-transactions/btx-1").first
        )
        #expect(request.method == "GET")
        #expect(request.headers["Authorization"] == "Bearer test-token")
    }

    @Test func dashboardDecodesOverview() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/dashboard"] = .init(statusCode: 200, body: Fixtures.dashboard)
        }
        let client = try makeClient()

        let overview = try await client.dashboard()
        #expect(overview.receivablesTotal.rawAmount == "150.00")
        #expect(overview.reconciliationPendingCount == 3)
        #expect(overview.ksefSync.isUnknown)
    }

    @Test func agingReportDecodesBuckets() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/reports/aging"] = .init(statusCode: 200, body: Fixtures.agingReport)
        }
        let client = try makeClient()

        let report = try await client.agingReport()
        #expect(report.receivables.total == "150.00")
        #expect(report.receivables.buckets.count == 5)
        #expect(report.payables.buckets[1].key == "1_30")
        #expect(report.payables.buckets[1].amount == "25.00")
        #expect(report.accessibilitySummary.contains("Receivables"))
    }

    @Test func cashFlowReportDecodesBuckets() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/reports/cash-flow"] = .init(statusCode: 200, body: Fixtures.cashFlowReport)
        }
        let client = try makeClient()

        let report = try await client.cashFlowReport()
        #expect(report.receivables.total == "120.00")
        #expect(report.receivables.buckets.count == 4)
        #expect(report.receivables.buckets[0].key == "1_7")
        #expect(report.payables.buckets[2].key == "15_30")
        #expect(report.payables.buckets[2].amount == "35.00")
        #expect(report.accessibilitySummary.contains("Upcoming payables"))
    }

    @Test func listAndUpdateOrganizationMembers() async throws {
        let orgID = "org-1"
        let userID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
        StubURLProtocol.stubs.withLock {
            $0["/v1/organizations/\(orgID)/members"] = .init(
                statusCode: 200, body: Fixtures.organizationMembers
            )
            $0["/v1/organizations/\(orgID)/members/\(userID)"] = .init(
                statusCode: 200, body: Fixtures.organizationMember
            )
        }
        let client = try makeClient()

        let list = try await client.listOrganizationMembers(organizationID: orgID)
        #expect(list.members.count == 2)
        #expect(list.members[0].role == "owner")

        let updated = try await client.updateOrganizationMemberRole(
            organizationID: orgID,
            userID: userID,
            role: "reviewer"
        )
        #expect(updated.role == "reviewer")

        let put = try #require(
            StubURLProtocol.requests(forPath: "/v1/organizations/\(orgID)/members/\(userID)").last
        )
        #expect(put.method == "PUT")
        #expect(put.headers["Authorization"] == "Bearer test-token")
    }

    @Test func listDeadLettersDecodesPage() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/jobs/dead-letters"] = .init(statusCode: 200, body: Fixtures.deadLetterPage)
        }
        let client = try makeClient()

        let page = try await client.listDeadLetters(limit: 50)
        #expect(page.jobs.count == 1)
        #expect(page.jobs[0].kind == "reconcile_org")
        #expect(page.jobs[0].attempt == 8)

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/jobs/dead-letters").last
        )
        #expect(request.method == "GET")
        #expect(request.headers["Authorization"] == "Bearer test-token")
        let query = try #require(request.url?.query)
        #expect(query.contains("limit=50"))
    }

    @Test func requeueDeadLetterPostsIdempotencyKey() async throws {
        let jobID = "11111111-1111-1111-1111-111111111111"
        StubURLProtocol.stubs.withLock {
            $0["/v1/jobs/\(jobID)/requeue"] = .init(statusCode: 200, body: Fixtures.requeuedJob)
        }
        let client = try makeClient()

        let requeued = try await client.requeueDeadLetterJob(id: jobID)
        #expect(requeued.state == "pending")
        #expect(requeued.attempt == 0)

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/jobs/\(jobID)/requeue").last
        )
        #expect(request.method == "POST")
        #expect(request.headers["Authorization"] == "Bearer test-token")
        let idempotencyKey = try #require(request.headers["Idempotency-Key"])
        #expect(UUID(uuidString: idempotencyKey) != nil)
    }

    @Test func invoiceDetailFetchesByID() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/invoices/inv-1"] = .init(statusCode: 200, body: Fixtures.invoiceDetail)
        }
        let client = try makeClient()

        let detail = try await client.invoice(id: InvoiceID(rawValue: "inv-1"))
        #expect(detail.summary.invoiceNumber == "FV/2026/001")
        #expect(detail.settlements?.count == 2)
        #expect(detail.relatedInvoiceIDs == ["inv-2", "inv-3"])
        #expect(detail.relations?.count == 2)
        #expect(detail.relations?.first?.role == .correctionOf)
        #expect(detail.documentRelations.first?.displayLabel == "Correction of")

        let request = try #require(
            StubURLProtocol.requests(forPath: "/v1/invoices/inv-1").first
        )
        #expect(request.method == "GET")
        #expect(request.headers["Authorization"] == "Bearer test-token")
    }

    @Test func confirmSuggestionSendsExpectedResourceVersion() async throws {
        StubURLProtocol.stubs.withLock {
            $0["/v1/reconciliation/suggestions/sug-confirm/confirm"] = .init(
                statusCode: 200, body: Fixtures.reviewConfirmed
            )
        }
        let client = try makeClient()

        let result = try await client.confirmSuggestion(
            id: SuggestionID(rawValue: "sug-confirm"),
            expectedResourceVersion: "1"
        )
        #expect(result.status == .confirmed)
        #expect(result.resourceVersion == "2")

        let request = try #require(
            StubURLProtocol.requests(
                forPath: "/v1/reconciliation/suggestions/sug-confirm/confirm"
            ).last
        )
        #expect(request.headers["Idempotency-Key"] != nil)
        let body = try JSONSerialization.jsonObject(with: try #require(request.body)) as? [String: String]
        #expect(body?["expectedResourceVersion"] == "1")
    }

    @Test func confirmSuggestionMapsVersionConflict() async throws {
        let conflict = Data(
            """
            {
              "type": "about:blank",
              "title": "RESOURCE_VERSION_CONFLICT",
              "status": 409,
              "code": "RESOURCE_VERSION_CONFLICT",
              "detail": "Resource version conflict"
            }
            """.utf8
        )
        StubURLProtocol.stubs.withLock {
            $0["/v1/reconciliation/suggestions/sug-conflict/confirm"] = .init(
                statusCode: 409,
                body: conflict,
                contentType: "application/problem+json"
            )
        }
        let client = try makeClient()

        do {
            _ = try await client.confirmSuggestion(
                id: SuggestionID(rawValue: "sug-conflict"),
                expectedResourceVersion: "1"
            )
            Issue.record("expected version conflict")
        } catch let error as APIError {
            #expect(error.isVersionConflict)
        }
    }
}
