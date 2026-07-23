import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

private actor OrganizationCapturingTransport: ClientTransport {
    private let body: Data
    private var organizations: [String?] = []

    init(body: Data) {
        self.body = body
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        organizations.append(
            request.headerFields[.init("X-KSeF-Organization")!]
        )
        var response = HTTPResponse(status: .ok)
        response.headerFields[.contentType] = "application/json"
        return (response, HTTPBody(self.body))
    }

    func capturedOrganizations() -> [String?] {
        organizations
    }
}

/// Live-call wiring sketch: factory builds Client + auth middleware without network I/O.
struct OpenAPILiveClientFactoryTests {
    private static let invoicePageJSON = Data(
        """
        {
          "invoices": [
            {
              "id": "inv-1",
              "organizationID": "org-1",
              "direction": "receivable",
              "counterpartyName": "Beta Handel SA",
              "invoiceNumber": "FV/2026/001",
              "issueDate": "2026-06-15",
              "dueDate": "2026-07-15",
              "grossAmount": {"amount": "1230.00", "currency": "PLN"},
              "openAmount": {"amount": "1230.00", "currency": "PLN"},
              "paymentState": "unpaid",
              "resourceVersion": "v1"
            }
          ],
          "nextCursor": "cursor-2"
        }
        """.utf8
    )

    private static let bootstrapJSON = Data(
        """
        {
          "changeCursor": "cur-42",
          "organizations": [
            {"id": "org-1", "name": "Testowa Firma Sp. z o.o.", "nip": "5260250274"},
            {"id": "org-2", "name": "Druga Organizacja", "nip": "5250000000"}
          ],
          "capabilities": ["invoice.read", "settlement.create"],
          "policy": {
            "aiPolicy": "onDeviceOnly",
            "spotlightIndexingAllowed": false,
            "cacheRetentionDays": 30,
            "notificationPreviewAllowed": true,
            "requireLocalAuthForSensitiveActions": true
          },
          "server": {
            "version": "1.4.0",
            "minimumClientVersion": "1.0.0",
            "openAPIHash": "sha256:abc"
          },
          "invoices": [
            {
              "id": "inv-1",
              "organizationID": "org-1",
              "direction": "receivable",
              "counterpartyName": "Beta Handel SA",
              "invoiceNumber": "FV/2026/001",
              "issueDate": "2026-06-15",
              "dueDate": "2026-07-15",
              "grossAmount": {"amount": "1230.00", "currency": "PLN"},
              "openAmount": {"amount": "1230.00", "currency": "PLN"},
              "paymentState": "unpaid",
              "resourceVersion": "v1"
            }
          ]
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let dashboardJSON = Data(
        """
        {
          "asOf": "2026-07-21T18:00:00Z",
          "currency": "PLN",
          "dueSoonDays": 7,
          "receivablesTotal": {"amount": "150.00", "currency": "PLN"},
          "receivablesOverdueTotal": {"amount": "100.00", "currency": "PLN"},
          "payablesTotal": {"amount": "80.00", "currency": "PLN"},
          "payablesDueSoonTotal": {"amount": "20.00", "currency": "PLN"},
          "reconciliationPendingCount": 3,
          "unmatchedBankTransactionTotal": {"amount": "173.45", "currency": "PLN"},
          "ksefSync": {"status": "unknown", "lastSuccessAt": null},
          "bankImport": {"status": "known", "lastSuccessAt": "2026-07-21T12:00:00Z"},
          "certificateAlerts": [
            {
              "credentialID": "cred-1",
              "subject": "CN=Test",
              "certificateFingerprint": "aa:bb:cc",
              "validUntil": "2026-08-01T00:00:00Z",
              "daysRemaining": 10,
              "severity": "warning"
            }
          ]
        }
        """.utf8
    )

    private static let deviceJSON = Data(
        """
        {
          "id": "dev-1",
          "platform": "ios"
        }
        """.utf8
    )

    private static let bankImportCommittedJSON = Data(
        """
        {
          "id": "imp-1",
          "status": "committed",
          "formatId": "camt.053",
          "sourceSha256": "abc123",
          "transactionCount": 2,
          "resourceVersion": "1"
        }
        """.utf8
    )

    private static let bankImportReversedJSON = Data(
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

    private static let clientPolicyJSON = Data(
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

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationExportJSON = Data(
        """
        {
          "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
          "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "requestedByUserID": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "jobID": "dddddddd-dddd-dddd-dddd-dddddddddddd",
          "status": "queued",
          "format": "json",
          "includeRaw": false,
          "invoiceCount": 0,
          "settlementCount": 0,
          "createdAt": "2026-07-01T12:00:00Z"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let deletionRequestJSON = Data(
        """
        {
          "id": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee",
          "status": "recorded",
          "legalHoldNote": "Organization financial records remain under legal hold.",
          "operatorProcess": "self_host_operator_review",
          "sessionsCleared": 2,
          "createdAt": "2026-07-01T12:00:00Z"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationMemberJSON = Data(
        """
        {
          "userID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "email": "acct@example.com",
          "displayName": "Accountant",
          "role": "administrator",
          "createdAt": "2026-07-02T10:00:00Z"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let invoiceDetailJSON = Data(
        """
        {
          "id": "inv-1",
          "organizationID": "org-1",
          "direction": "receivable",
          "counterpartyName": "Beta Handel SA",
          "invoiceNumber": "FV/2026/001",
          "issueDate": "2026-06-15",
          "dueDate": "2026-07-15",
          "grossAmount": {"amount": "1230.00", "currency": "PLN"},
          "openAmount": {"amount": "230.00", "currency": "PLN"},
          "paymentState": "partiallyPaid",
          "resourceVersion": "v3",
          "saleDate": "2026-06-14",
          "vatAmount": {"amount": "230.00", "currency": "PLN"},
          "bankAccounts": ["PL61109010140000071219812874"],
          "relatedInvoiceIDs": ["inv-2"],
          "relations": [
            {"invoiceID": "inv-2", "kind": "corrects", "role": "correctionOf"}
          ],
          "settlements": [
            {
              "id": "set-1",
              "kind": "allocation",
              "amount": {"amount": "1000.00", "currency": "PLN"},
              "occurredAt": "2026-07-01T10:00:00Z",
              "note": "Bank match"
            }
          ]
        }
        """.utf8
    )

    private static let bankTransactionPageJSON = Data(
        """
        {
          "transactions": [
            {
              "id": "btx-1",
              "organizationID": "org-1",
              "bookingDate": "2026-07-01",
              "amount": {"amount": "123.45", "currency": "PLN"},
              "availableAmount": {"amount": "123.45", "currency": "PLN"},
              "credit": true,
              "remittance": "FV/1",
              "counterpartyName": "Kontrahent",
              "resourceVersion": "1"
            }
          ],
          "nextCursor": "btx-1"
        }
        """.utf8
    )

    private static let reconciliationInboxPageJSON = Data(
        """
        {
          "suggestions": [
            {
              "id": "sug-1",
              "bankTransactionID": "btx-1",
              "invoiceID": "inv-1",
              "confidence": 100,
              "engineVersion": "v1",
              "features": [
                {"code": "EXACT_INVOICE_NUMBER", "points": 60},
                {"code": "EXACT_OPEN_AMOUNT", "points": 40}
              ],
              "proposedAmount": {"amount": "1230.00", "currency": "PLN"},
              "resourceVersion": "1"
            }
          ],
          "nextCursor": "sug-1"
        }
        """.utf8
    )

    private static let bankTransactionJSON = Data(
        """
        {
          "id": "btx-1",
          "organizationID": "org-1",
          "bookingDate": "2026-07-01",
          "amount": {"amount": "123.45", "currency": "PLN"},
          "availableAmount": {"amount": "123.45", "currency": "PLN"},
          "credit": true,
          "remittance": "FV/1",
          "counterpartyName": "Kontrahent",
          "resourceVersion": "1"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let syncRunPageJSON = Data(
        """
        {
          "runs": [
            {
              "id": "run-1",
              "organizationID": "org-1",
              "status": "completed",
              "startedAt": "2026-07-01T12:00:00Z",
              "errorQuarantineCount": 0,
              "detail": {}
            }
          ],
          "nextCursor": "run-1"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let agingReportJSON = Data(
        """
        {
          "asOf": "2026-07-21T18:00:00Z",
          "currency": "PLN",
          "receivables": {
            "buckets": [
              {"key": "not_due", "amount": "100.00"},
              {"key": "1_30", "amount": "0.00"},
              {"key": "31_60", "amount": "0.00"},
              {"key": "61_90", "amount": "0.00"},
              {"key": "over_90", "amount": "50.00"}
            ],
            "total": "150.00",
            "currency": "PLN"
          },
          "payables": {
            "buckets": [
              {"key": "not_due", "amount": "0.00"},
              {"key": "1_30", "amount": "25.00"},
              {"key": "31_60", "amount": "0.00"},
              {"key": "61_90", "amount": "0.00"},
              {"key": "over_90", "amount": "0.00"}
            ],
            "total": "25.00",
            "currency": "PLN"
          }
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let sessionsJSON = Data(
        """
        {
          "sessions": [
            {
              "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "platform": "macos",
              "createdAt": "2026-07-01T12:00:00Z",
              "current": true
            },
            {
              "id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "platform": "ios",
              "createdAt": "2026-06-01T12:00:00Z",
              "revokedAt": "2026-06-15T12:00:00Z",
              "current": false
            }
          ]
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    /// Empty detail: generated required object ↔ DTO `JSONValue.object([:])`.
    private static let notificationEventJSON = Data(
        """
        {
          "id": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "category": "sync.completed",
          "routeToken": "evt:cccccccc-cccc-cccc-cccc-cccccccccccc",
          "createdAt": "2026-07-01T12:00:00Z",
          "detail": {}
        }
        """.utf8
    )

    /// Completed getSyncRun detail (distinct from enqueue `syncRunJSON`).
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let syncRunDetailJSON = Data(
        """
        {
          "id": "run-1",
          "organizationID": "org-1",
          "status": "completed",
          "startedAt": "2026-07-01T12:00:00Z",
          "errorQuarantineCount": 0,
          "detail": {}
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let cashFlowReportJSON = Data(
        """
        {
          "asOf": "2026-07-21T18:00:00Z",
          "currency": "PLN",
          "receivables": {
            "buckets": [
              {"key": "1_7", "amount": "40.00"},
              {"key": "8_14", "amount": "60.00"},
              {"key": "15_30", "amount": "0.00"},
              {"key": "31_90", "amount": "20.00"}
            ],
            "total": "120.00",
            "currency": "PLN"
          },
          "payables": {
            "buckets": [
              {"key": "1_7", "amount": "15.00"},
              {"key": "8_14", "amount": "0.00"},
              {"key": "15_30", "amount": "35.00"},
              {"key": "31_90", "amount": "0.00"}
            ],
            "total": "50.00",
            "currency": "PLN"
          }
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let auditEventPageJSON = Data(
        """
        {
          "events": [
            {
              "sequence": "42",
              "occurredAt": "2026-07-01T12:00:00Z",
              "action": "job.requeue",
              "resourceType": "job",
              "resourceID": "job-1",
              "detail": {}
            }
          ],
          "nextCursor": "42"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let deadLetterJobPageJSON = Data(
        """
        {
          "jobs": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "kind": "reconcile_org",
              "payload": {"organizationId": "org-1"},
              "attempt": 8,
              "lastError": "handler failed: missing field",
              "createdAt": "2026-07-20T10:00:00Z",
              "updatedAt": "2026-07-21T11:00:00Z"
            }
          ],
          "nextCursor": "11111111-1111-1111-1111-111111111111"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationMembersJSON = Data(
        """
        {
          "members": [
            {
              "userID": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "email": "owner@example.com",
              "displayName": "Owner",
              "role": "owner",
              "createdAt": "2026-07-01T10:00:00Z"
            },
            {
              "userID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "email": "acct@example.com",
              "displayName": "Accountant",
              "role": "accountant",
              "createdAt": "2026-07-02T10:00:00Z"
            }
          ]
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let ksefConnectionsJSON = Data(
        """
        {
          "connections": [
            {
              "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "certificateSerial": "ABC123",
              "certificateFingerprint": "aa:bb:cc",
              "subject": "CN=Test",
              "validFrom": "2026-01-01T00:00:00Z",
              "validUntil": "2027-01-01T00:00:00Z",
              "providerKind": "memory_test",
              "providerKeyReference": "mem:key-1",
              "status": "active",
              "createdAt": "2026-07-01T12:00:00Z"
            },
            {
              "id": "cccccccc-cccc-cccc-cccc-cccccccccccc",
              "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "certificateSerial": "DEF456",
              "certificateFingerprint": "dd:ee:ff",
              "subject": "CN=Rotated",
              "validFrom": "2026-02-01T00:00:00Z",
              "validUntil": "2027-02-01T00:00:00Z",
              "providerKind": "memory_test",
              "providerKeyReference": "mem:key-2",
              "status": "revoked",
              "createdAt": "2026-07-02T12:00:00Z",
              "rotatedAt": "2026-07-03T12:00:00Z",
              "revokedAt": "2026-07-04T12:00:00Z"
            }
          ]
        }
        """.utf8
    )

    private static let changePageJSON = Data(
        """
        {
          "changes": [
            {
              "sequence": 7,
              "resourceType": "invoice",
              "resourceID": "inv-1",
              "operation": "upsert",
              "resourceVersion": "v3",
              "payload": {
                "id": "inv-1",
                "organizationID": "org-1",
                "direction": "receivable",
                "counterpartyName": "Beta Handel SA",
                "invoiceNumber": "FV/2026/001",
                "issueDate": "2026-06-15",
                "grossAmount": {"amount": "1230.00", "currency": "PLN"},
                "openAmount": {"amount": "0.00", "currency": "PLN"},
                "paymentState": "paid",
                "resourceVersion": "v3"
              }
            },
            {
              "sequence": 8,
              "resourceType": "invoice",
              "resourceID": "inv-2",
              "operation": "delete",
              "resourceVersion": "v4"
            }
          ],
          "nextCursor": "8",
          "highWaterMark": "8"
        }
        """.utf8
    )

    private static let objectStoreReconcileReportJSON = Data(
        """
        {
          "orphans": 2,
          "missing": 1,
          "storeObjects": 40,
          "referencedObjects": 38
        }
        """.utf8
    )

    /// Completed export row for GET façades (queued create fixture stays separate).
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationExportCompletedJSON = Data(
        """
        {
          "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
          "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "requestedByUserID": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "jobID": "dddddddd-dddd-dddd-dddd-dddddddddddd",
          "status": "completed",
          "format": "json",
          "includeRaw": false,
          "invoiceCount": 3,
          "settlementCount": 1,
          "createdAt": "2026-07-01T12:00:00Z",
          "finishedAt": "2026-07-01T12:05:00Z",
          "expiresAt": "2026-07-08T12:05:00Z",
          "byteLength": 1024,
          "contentType": "application/json",
          "sha256": "abc123",
          "downloadPath": "/v1/exports/download/tok-1"
        }
        """.utf8
    )

    private static let manualSettlementResultJSON = Data(
        """
        {
          "settlementEventID": "se-1",
          "invoiceID": "inv-1",
          "amount": { "amount": "100.00", "currency": "PLN" },
          "method": "cash",
          "paymentState": "paid",
          "openAmount": { "amount": "0.00", "currency": "PLN" },
          "excessAmount": { "amount": "0.00", "currency": "PLN" },
          "resourceVersion": "4"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    /// Queued enqueue shape: status queued, empty detail, no finishedAt.
    private static let syncRunJSON = Data(
        """
        {
          "id": "run-enqueue-1",
          "organizationID": "org-1",
          "status": "queued",
          "startedAt": "2026-07-02T10:00:00Z",
          "errorQuarantineCount": 0,
          "detail": {}
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let requeuedJobJSON = Data(
        """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "kind": "reconcile_org",
          "payload": {"organizationId": "org-1"},
          "attempt": 0,
          "state": "pending",
          "createdAt": "2026-07-20T10:00:00Z",
          "updatedAt": "2026-07-21T12:00:00Z"
        }
        """.utf8
    )

    private static let splitAllocationResultJSON = Data(
        """
        {
          "bankTransactionID": "btx-1",
          "allocatedTotal": { "amount": "100.00", "currency": "PLN" },
          "availableAmount": { "amount": "0.00", "currency": "PLN" },
          "bankTransactionResourceVersion": "5",
          "lines": [
            {
              "settlementEventID": "se-split-1",
              "invoiceID": "inv-1",
              "amount": { "amount": "60.00", "currency": "PLN" },
              "paymentState": "partiallyPaid",
              "openAmount": { "amount": "40.00", "currency": "PLN" },
              "excessAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "3"
            },
            {
              "settlementEventID": "se-split-2",
              "invoiceID": "inv-2",
              "amount": { "amount": "40.00", "currency": "PLN" },
              "paymentState": "paid",
              "openAmount": { "amount": "0.00", "currency": "PLN" },
              "excessAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "2"
            }
          ]
        }
        """.utf8
    )

    private static let combineAllocationResultJSON = Data(
        """
        {
          "invoiceID": "inv-1",
          "allocatedTotal": { "amount": "100.00", "currency": "PLN" },
          "openAmount": { "amount": "0.00", "currency": "PLN" },
          "excessAmount": { "amount": "0.00", "currency": "PLN" },
          "paymentState": "paid",
          "resourceVersion": "5",
          "sources": [
            {
              "settlementEventID": "se-combine-1",
              "bankTransactionID": "btx-1",
              "amount": { "amount": "60.00", "currency": "PLN" },
              "availableAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "3"
            },
            {
              "settlementEventID": "se-combine-2",
              "bankTransactionID": "btx-2",
              "amount": { "amount": "40.00", "currency": "PLN" },
              "availableAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "2"
            }
          ]
        }
        """.utf8
    )

    @Test func makeClientReturnsClientWithoutHittingNetwork() throws {
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected"
        )
        // Touch the value so the linker keeps Client + transport + middleware wiring.
        // No operation is invoked — constructing the client must not hit the network.
        _ = String(describing: client)
    }

    /// AuthTokenProviding path: factory resolves Bearer via provider (same protocol
    /// as hand-written `KSeFAPIClient`). Still Partial — not live call parity.
    @Test func factoryClientTokenProviderAttachesBearerViaTestTransport() async throws {
        let handwritten = try JSONDecoder().decode(
            InvoicePageDTO.self,
            from: Self.invoicePageJSON
        )
        let transport = OpenAPITestTransport(body: Self.invoicePageJSON) { request, operationID in
            #expect(operationID == "listInvoices")
            #expect(request.headerFields[.authorization] == "Bearer provider-token")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            tokenProvider: OpenAPIStaticTokenProvider(token: "provider-token"),
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListInvoicesFacade(client: client)
        let page = try await facade.listInvoices(limit: 50)
        #expect(page == handwritten)
    }

    @Test func factoryClientFollowsOrganizationProviderAcrossRequests() async throws {
        let organizationProvider = OpenAPIMutableOrganizationProvider(
            organizationID: "org-a"
        )
        let transport = OrganizationCapturingTransport(body: Self.invoicePageJSON)
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            tokenProvider: OpenAPIStaticTokenProvider(token: "provider-token"),
            organizationProvider: organizationProvider,
            transport: transport
        )
        let facade = OpenAPIListInvoicesFacade(client: client)

        _ = try await facade.listInvoices(limit: 50)
        await organizationProvider.setOrganizationID("org-b")
        _ = try await facade.listInvoices(limit: 50)

        #expect(
            await transport.capturedOrganizations() == ["org-a", "org-b"]
        )
    }

    /// Compose factory Client → `OpenAPIListInvoicesFacade(client:)`. Call-site mapping
    /// stays on a stub so this unit never issues URLSession I/O.
    @Test func factoryClientComposesIntoListInvoicesFacadeWithStubCallSite() async throws {
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected"
        )
        // Prove factory output is acceptable to the façade `init(client:)` path.
        // Do not invoke listInvoices on this live-transport wrap (would hit the network).
        let liveWrapped = OpenAPIListInvoicesFacade(client: client)
        _ = String(describing: liveWrapped)

        let generatedPage = try JSONDecoder().decode(
            Components.Schemas.InvoicePage.self,
            from: Self.invoicePageJSON
        )
        let handwritten = try JSONDecoder().decode(
            InvoicePageDTO.self,
            from: Self.invoicePageJSON
        )
        let stubFacade = OpenAPIListInvoicesFacade { input in
            #expect(input.query.limit == 50)
            return .ok(.init(body: .json(generatedPage)))
        }
        let page = try await stubFacade.listInvoices(limit: 50)
        #expect(page == handwritten)
        #expect(page.invoices.count == 1)
    }

    /// Offline e2e: factory + injected `OpenAPITestTransport` + listInvoices façade
    /// decodes canned JSON → same DTO as hand-written path. No real network.
    /// Still Partial — not a live URLSession call-parity Done claim.
    @Test func factoryClientListInvoicesViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            InvoicePageDTO.self,
            from: Self.invoicePageJSON
        )
        let transport = OpenAPITestTransport(body: Self.invoicePageJSON) { request, operationID in
            #expect(operationID == "listInvoices")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListInvoicesFacade(client: client)
        let page = try await facade.listInvoices(limit: 50)
        #expect(page == handwritten)
        #expect(page.invoices.count == 1)
        #expect(page.nextCursor == "cursor-2")
    }

    /// Offline e2e (second op): factory + injected `OpenAPITestTransport` +
    /// getClientBootstrap façade decodes canned JSON → same DTO as hand-written
    /// path. No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetClientBootstrapViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            BootstrapDTO.self,
            from: Self.bootstrapJSON
        )
        let transport = OpenAPITestTransport(body: Self.bootstrapJSON) { request, operationID in
            #expect(operationID == "getClientBootstrap")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetClientBootstrapFacade(client: client)
        let bootstrap = try await facade.bootstrap()
        #expect(bootstrap == handwritten)
        #expect(bootstrap.organizations.count == 2)
        #expect(bootstrap.capabilities.contains("invoice.read"))
        #expect(bootstrap.server.openAPIHash == "sha256:abc")
        #expect(bootstrap.invoices?.count == 1)
    }

    /// Offline e2e (third op): factory + injected `OpenAPITestTransport` +
    /// getDashboard façade decodes canned JSON → same DTO as hand-written
    /// path. No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetDashboardViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            DashboardOverviewDTO.self,
            from: Self.dashboardJSON
        )
        let transport = OpenAPITestTransport(body: Self.dashboardJSON) { request, operationID in
            #expect(operationID == "getDashboard")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetDashboardFacade(client: client)
        let overview = try await facade.dashboard()
        #expect(overview == handwritten)
        #expect(overview.currency == "PLN")
        #expect(overview.receivablesTotal.rawAmount == "150.00")
        #expect(overview.ksefSync.isUnknown)
        #expect(overview.bankImport.lastSuccessAt == "2026-07-21T12:00:00Z")
        #expect(overview.certificateAlerts.count == 1)
        #expect(overview.certificateAlerts[0].severity == "warning")
    }

    /// Production uses Chrono's RFC 3339 encoder, which emits fractional
    /// seconds and a numeric UTC offset. The generated client must accept that
    /// valid OpenAPI `date-time` representation, not only whole-second `Z`.
    @Test func factoryClientAcceptsServerRFC3339DateTimes() async throws {
        let body = Data(
            String(decoding: Self.dashboardJSON, as: UTF8.self)
                .replacingOccurrences(
                    of: "2026-07-21T18:00:00Z",
                    with: "2026-07-21T18:00:00.123456+00:00"
                )
                .utf8
        )
        let transport = OpenAPITestTransport(body: body)
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )

        let overview = try await OpenAPIGetDashboardFacade(client: client).dashboard()

        #expect(overview.currency == "PLN")
        #expect(overview.asOf == "2026-07-21T18:00:00Z")
    }

    /// Offline e2e (fourth op / first write): factory + injected
    /// `OpenAPITestTransport` + registerDevice façade decodes canned `201`
    /// JSON → same DTO as hand-written path. Auth headers asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientRegisterDeviceViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            DeviceDTO.self,
            from: Self.deviceJSON
        )
        let transport = OpenAPITestTransport(
            status: .created,
            body: Self.deviceJSON
        ) { request, operationID in
            #expect(operationID == "registerDevice")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIRegisterDeviceFacade(client: client)
        let device = try await facade.registerDevice(
            DeviceRegistrationDTO(platform: "ios", pushToken: "push-tok")
        )
        #expect(device == handwritten)
        #expect(device.id == "dev-1")
        #expect(device.platform == "ios")
        #expect(device.createdAt == nil)
    }

    /// Offline e2e (fifth op / second write): factory + injected
    /// `OpenAPITestTransport` + createManualSettlement façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth headers asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientCreateManualSettlementViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ManualSettlementResultDTO.self,
            from: Self.manualSettlementResultJSON
        )
        let key = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let amount = try #require(Money(rawAmount: "100.00", currency: .pln))
        let transport = OpenAPITestTransport(
            body: Self.manualSettlementResultJSON
        ) { request, operationID in
            #expect(operationID == "createManualSettlement")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateManualSettlementFacade(client: client)
        let result = try await facade.createManualSettlement(
            ManualSettlementRequestDTO(
                invoiceID: "inv-1",
                amount: amount,
                method: "cash",
                note: "till",
                expectedResourceVersion: "3",
                allowOverpayment: false
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.settlementEventID == "se-1")
        #expect(result.paymentState == .paid)
        #expect(result.resourceVersion == "4")
    }

    /// Offline e2e (sixth op / third write): factory + injected
    /// `OpenAPITestTransport` + enqueueSyncRun façade decodes canned `202`
    /// JSON → same DTO as hand-written path. Auth + Idempotency-Key asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientEnqueueSyncRunViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            SyncRunDTO.self,
            from: Self.syncRunJSON
        )
        let key = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
        let transport = OpenAPITestTransport(
            status: .accepted,
            body: Self.syncRunJSON
        ) { request, operationID in
            #expect(operationID == "enqueueSyncRun")
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIEnqueueSyncRunFacade(client: client)
        let run = try await facade.enqueueSyncRun(idempotencyKey: key)
        #expect(run == handwritten)
        #expect(run.id == "run-enqueue-1")
        #expect(run.status == "queued")
        #expect(run.detail == .object([:]))
        #expect(run.finishedAt == nil)
        #expect(run.startedAt == "2026-07-02T10:00:00Z")
    }

    /// Offline e2e (seventh op / fourth write): factory + injected
    /// `OpenAPITestTransport` + revokeSession façade maps canned `204`
    /// noContent → void. Auth headers + path sessionID asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientRevokeSessionViaTestTransportMapsNoContent() async throws {
        let transport = OpenAPITestTransport(
            status: .noContent,
            body: Data()
        ) { request, operationID in
            #expect(operationID == "revokeSession")
            #expect(request.method == .delete)
            #expect(request.path?.contains("/v1/sessions/sess-1") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIRevokeSessionFacade(client: client)
        try await facade.revokeSession(id: "sess-1")
    }

    /// Offline e2e (eighth op / fifth write): factory + injected
    /// `OpenAPITestTransport` + requeueDeadLetterJob façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path jobID +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientRequeueDeadLetterJobViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            RequeuedJobDTO.self,
            from: Self.requeuedJobJSON
        )
        let key = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let jobID = "11111111-1111-1111-1111-111111111111"
        let transport = OpenAPITestTransport(
            body: Self.requeuedJobJSON
        ) { request, operationID in
            #expect(operationID == "requeueDeadLetterJob")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/jobs/\(jobID)/requeue") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIRequeueDeadLetterJobFacade(client: client)
        let result = try await facade.requeueDeadLetterJob(
            id: jobID,
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.id == jobID)
        #expect(result.state == "pending")
        #expect(result.attempt == 0)
        #expect(result.payload == .object(["organizationId": .string("org-1")]))
    }

    /// Offline e2e (ninth op / sixth write): factory + injected
    /// `OpenAPITestTransport` + createSplitAllocations façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientCreateSplitAllocationsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            SplitAllocationResultDTO.self,
            from: Self.splitAllocationResultJSON
        )
        let key = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!
        let amount1 = try #require(Money(rawAmount: "60.00", currency: .pln))
        let amount2 = try #require(Money(rawAmount: "40.00", currency: .pln))
        let transport = OpenAPITestTransport(
            body: Self.splitAllocationResultJSON
        ) { request, operationID in
            #expect(operationID == "createSplitAllocations")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/settlements/allocations") == true)
            #expect(request.path?.contains("combine") != true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateSplitAllocationsFacade(client: client)
        let result = try await facade.createSplitAllocations(
            SplitAllocationRequestDTO(
                bankTransactionID: "btx-1",
                expectedBankTransactionResourceVersion: "4",
                lines: [
                    SplitAllocationLineDTO(
                        invoiceID: "inv-1",
                        amount: amount1,
                        expectedResourceVersion: "2",
                        allowOverpayment: false
                    ),
                    SplitAllocationLineDTO(
                        invoiceID: "inv-2",
                        amount: amount2,
                        expectedResourceVersion: "1",
                        allowOverpayment: true
                    ),
                ],
                note: "split pay"
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.lines.count == 2)
        #expect(result.lines[0].paymentState == .partiallyPaid)
        #expect(result.lines[1].paymentState == .paid)
        #expect(result.bankTransactionResourceVersion == "5")
    }

    /// Offline e2e (tenth op / seventh write): factory + injected
    /// `OpenAPITestTransport` + createCombineAllocations façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + combine path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientCreateCombineAllocationsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            CombineAllocationResultDTO.self,
            from: Self.combineAllocationResultJSON
        )
        let key = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!
        let amount1 = try #require(Money(rawAmount: "60.00", currency: .pln))
        let amount2 = try #require(Money(rawAmount: "40.00", currency: .pln))
        let transport = OpenAPITestTransport(
            body: Self.combineAllocationResultJSON
        ) { request, operationID in
            #expect(operationID == "createCombineAllocations")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/settlements/allocations/combine") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateCombineAllocationsFacade(client: client)
        let result = try await facade.createCombineAllocations(
            CombineAllocationRequestDTO(
                invoiceID: "inv-1",
                expectedInvoiceResourceVersion: "4",
                sources: [
                    CombineAllocationSourceDTO(
                        bankTransactionID: "btx-1",
                        amount: amount1,
                        expectedResourceVersion: "2"
                    ),
                    CombineAllocationSourceDTO(
                        bankTransactionID: "btx-2",
                        amount: amount2,
                        expectedResourceVersion: "1"
                    ),
                ],
                note: "combine pay",
                allowOverpayment: false
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.sources.count == 2)
        #expect(result.paymentState == .paid)
        #expect(result.resourceVersion == "5")
    }

    /// Offline e2e (eleventh op / eighth write): factory + injected
    /// `OpenAPITestTransport` + putClientPolicy façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + PUT path asserted.
    /// No real network. Still Partial — not live call-parity Done. Last safe
    /// mutating write (credential/auth / KSeF connection manage held out).
    @Test func factoryClientPutClientPolicyViaTestTransportMapsToDTO() async throws {
        let policyJSON = Data(
            """
            {
              "aiPolicy": "onDeviceOnly",
              "spotlightIndexingAllowed": false,
              "cacheRetentionDays": 14,
              "notificationPreviewAllowed": true,
              "requireLocalAuthForSensitiveActions": true
            }
            """.utf8
        )
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: policyJSON
        )
        let transport = OpenAPITestTransport(body: policyJSON) { request, operationID in
            #expect(operationID == "putClientPolicy")
            #expect(request.method == .put)
            #expect(request.path?.contains("/v1/client-policy") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIPutClientPolicyFacade(client: client)
        let policy = try await facade.putClientPolicy(
            ClientPolicyUpdateDTO(
                aiPolicy: "onDeviceOnly",
                spotlightIndexingAllowed: false,
                cacheRetentionDays: 14,
                notificationPreviewAllowed: true,
                requireLocalAuthForSensitiveActions: true
            )
        )
        #expect(policy == handwritten)
        #expect(policy.aiPolicy == "onDeviceOnly")
        #expect(policy.cacheRetentionDays == 14)
    }

    /// Offline e2e (twelfth op / ninth write): factory + injected
    /// `OpenAPITestTransport` + confirmSuggestion façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientConfirmSuggestionViaTestTransportMapsToDTO() async throws {
        let confirmedJSON = Data(
            """
            {
              "suggestionID": "sug-1",
              "status": "confirmed",
              "resourceVersion": "3"
            }
            """.utf8
        )
        let handwritten = try JSONDecoder().decode(
            ReconciliationReviewResultDTO.self,
            from: confirmedJSON
        )
        let key = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let amount = try #require(Money(rawAmount: "40.00", currency: .pln))
        let transport = OpenAPITestTransport(body: confirmedJSON) { request, operationID in
            #expect(operationID == "confirmReconciliationSuggestion")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/reconciliation/suggestions/sug-1/confirm") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIConfirmSuggestionFacade(client: client)
        let result = try await facade.confirmSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            expectedResourceVersion: "2",
            reason: "partial",
            amount: amount,
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.status == .confirmed)
        #expect(result.resourceVersion == "3")
    }

    /// Offline e2e (thirteenth op / tenth write): factory + injected
    /// `OpenAPITestTransport` + rejectSuggestion façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientRejectSuggestionViaTestTransportMapsToDTO() async throws {
        let rejectedJSON = Data(
            """
            {
              "suggestionID": "sug-1",
              "status": "rejected",
              "resourceVersion": "3"
            }
            """.utf8
        )
        let handwritten = try JSONDecoder().decode(
            ReconciliationReviewResultDTO.self,
            from: rejectedJSON
        )
        let key = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let transport = OpenAPITestTransport(body: rejectedJSON) { request, operationID in
            #expect(operationID == "rejectReconciliationSuggestion")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/reconciliation/suggestions/sug-1/reject") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIRejectSuggestionFacade(client: client)
        let result = try await facade.rejectSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            expectedResourceVersion: "2",
            reason: "duplicate",
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.status == .rejected)
        #expect(result.resourceVersion == "3")
    }

    /// Offline e2e (fourteenth op / eleventh write): factory + injected
    /// `OpenAPITestTransport` + reverseSettlement façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientReverseSettlementViaTestTransportMapsToDTO() async throws {
        let resultJSON = Data(
            """
            {
              "settlementEventID": "22222222-2222-2222-2222-222222222222",
              "reversesEventID": "11111111-1111-1111-1111-111111111111",
              "invoiceID": "inv-1",
              "amount": { "amount": "40.00", "currency": "PLN" },
              "paymentState": "unpaid",
              "openAmount": { "amount": "100.00", "currency": "PLN" },
              "resourceVersion": "4"
            }
            """.utf8
        )
        let handwritten = try JSONDecoder().decode(
            SettlementReverseResultDTO.self,
            from: resultJSON
        )
        let key = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let transport = OpenAPITestTransport(body: resultJSON) { request, operationID in
            #expect(operationID == "reverseSettlement")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/settlements/evt-1/reverse") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIReverseSettlementFacade(client: client)
        let result = try await facade.reverseSettlement(
            id: "evt-1",
            reason: "duplicate entry",
            expectedResourceVersion: "3",
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.reversesEventID == "11111111-1111-1111-1111-111111111111")
        #expect(result.paymentState == .unpaid)
        #expect(result.resourceVersion == "4")
    }

    /// Offline e2e (fifteenth op / twelfth write): factory + injected
    /// `OpenAPITestTransport` + classifyBankTransaction façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientClassifyBankTransactionViaTestTransportMapsToDTO() async throws {
        let resultJSON = Data(
            """
            {
              "bankTransactionID": "11111111-1111-1111-1111-111111111111",
              "classification": "duplicate",
              "classificationNote": null,
              "availableAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "5"
            }
            """.utf8
        )
        let handwritten = try JSONDecoder().decode(
            ClassifyBankTransactionResultDTO.self,
            from: resultJSON
        )
        let key = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
        let bankTxID = "11111111-1111-1111-1111-111111111111"
        let transport = OpenAPITestTransport(body: resultJSON) { request, operationID in
            #expect(operationID == "classifyBankTransaction")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/bank-transactions/\(bankTxID)/classify") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIClassifyBankTransactionFacade(client: client)
        let result = try await facade.classifyBankTransaction(
            id: BankTransactionID(rawValue: bankTxID),
            reason: "duplicate",
            expectedResourceVersion: "4",
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.classification == "duplicate")
        #expect(result.resourceVersion == "5")
    }

    /// Offline e2e (sixteenth op / thirteenth write): factory + injected
    /// `OpenAPITestTransport` + createBankImport façade decodes canned `202`
    /// JSON → same DTO as hand-written path. Auth + Idempotency-Key asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientCreateBankImportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            BankImportDTO.self,
            from: Self.bankImportCommittedJSON
        )
        let key = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
        let transport = OpenAPITestTransport(
            status: .accepted,
            body: Self.bankImportCommittedJSON
        ) { request, operationID in
            #expect(operationID == "createBankImport")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/bank-imports") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateBankImportFacade(client: client)
        let imported = try await facade.createBankImport(
            BankImportCreateDTO(formatHint: "camt.053", contentBase64: "QUJD"),
            idempotencyKey: key
        )
        #expect(imported == handwritten)
        #expect(imported.id == "imp-1")
        #expect(imported.status == "committed")
        #expect(imported.resourceVersion == "1")
    }

    /// Offline e2e (seventeenth op / fourteenth write): factory + injected
    /// `OpenAPITestTransport` + reverseBankImport façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth + path + Idempotency-Key
    /// asserted. No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientReverseBankImportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            BankImportDTO.self,
            from: Self.bankImportReversedJSON
        )
        let key = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
        let transport = OpenAPITestTransport(
            body: Self.bankImportReversedJSON
        ) { request, operationID in
            #expect(operationID == "reverseBankImport")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/bank-imports/imp-1/reverse") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIReverseBankImportFacade(client: client)
        let reversed = try await facade.reverseBankImport(
            id: "imp-1",
            reason: "recalled",
            idempotencyKey: key
        )
        #expect(reversed == handwritten)
        #expect(reversed.id == "imp-1")
        #expect(reversed.status == "reversed")
        #expect(reversed.resourceVersion == "2")
    }

    /// Offline e2e (eighteenth op / fifteenth write): factory + injected
    /// `OpenAPITestTransport` + updateDevice façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth + PATCH path asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientUpdateDeviceViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            DeviceDTO.self,
            from: Self.deviceJSON
        )
        let transport = OpenAPITestTransport(body: Self.deviceJSON) { request, operationID in
            #expect(operationID == "updateDevice")
            #expect(request.method == .patch)
            #expect(request.path?.contains("/v1/devices/dev-1") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIUpdateDeviceFacade(client: client)
        let device = try await facade.updateDevice(
            id: "dev-1",
            registration: DeviceRegistrationDTO(
                platform: "ios",
                pushToken: "push-tok-2",
                appVersion: "1.0.1",
                osVersion: "26.1",
                capabilities: ["push"]
            )
        )
        #expect(device == handwritten)
        #expect(device.id == "dev-1")
        #expect(device.platform == "ios")
    }

    /// Offline e2e (nineteenth op / sixteenth write): factory + injected
    /// `OpenAPITestTransport` + revokeDevice façade maps canned `204`
    /// noContent → void. Auth + DELETE path asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientRevokeDeviceViaTestTransportMapsNoContent() async throws {
        let transport = OpenAPITestTransport(
            status: .noContent,
            body: Data()
        ) { request, operationID in
            #expect(operationID == "revokeDevice")
            #expect(request.method == .delete)
            #expect(request.path?.contains("/v1/devices/dev-1") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIRevokeDeviceFacade(client: client)
        try await facade.revokeDevice(id: "dev-1")
    }

    /// Offline e2e (twentieth op / seventeenth write): factory + injected
    /// `OpenAPITestTransport` + updateClientPolicy façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + PATCH path
    /// asserted. No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientUpdateClientPolicyViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: Self.clientPolicyJSON
        )
        let transport = OpenAPITestTransport(body: Self.clientPolicyJSON) { request, operationID in
            #expect(operationID == "updateClientPolicy")
            #expect(request.method == .patch)
            #expect(request.path?.contains("/v1/client-policy") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIUpdateClientPolicyFacade(client: client)
        let policy = try await facade.updateClientPolicy(
            ClientPolicyUpdateDTO(
                aiPolicy: "aiDisabled",
                spotlightIndexingAllowed: true,
                cacheRetentionDays: 30,
                notificationPreviewAllowed: false,
                requireLocalAuthForSensitiveActions: true
            )
        )
        #expect(policy == handwritten)
        #expect(policy.aiPolicy == "aiDisabled")
        #expect(policy.cacheRetentionDays == 30)
    }

    /// Offline e2e (twenty-first op / eighteenth write): factory + injected
    /// `OpenAPITestTransport` + createOrganizationExport façade decodes canned
    /// `202` JSON → same DTO as hand-written path. Auth + path +
    /// Idempotency-Key asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientCreateOrganizationExportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            OrganizationExportDTO.self,
            from: Self.organizationExportJSON
        )
        let key = UUID(uuidString: "88888888-8888-8888-8888-888888888888")!
        let orgID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
        let transport = OpenAPITestTransport(
            status: .accepted,
            body: Self.organizationExportJSON
        ) { request, operationID in
            #expect(operationID == "createOrganizationExport")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/organizations/\(orgID)/exports") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            #expect(request.headerFields[.init("Idempotency-Key")!] == key.uuidString)
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateOrganizationExportFacade(client: client)
        let export = try await facade.createOrganizationExport(
            organizationID: orgID,
            request: OrganizationExportRequestDTO(format: "json", includeRaw: false),
            idempotencyKey: key
        )
        #expect(export == handwritten)
        #expect(export.status == "queued")
        #expect(export.format == "json")
        #expect(export.organizationID == orgID)
    }

    /// Offline e2e (twenty-second op / nineteenth write): factory + injected
    /// `OpenAPITestTransport` + createDeletionRequest façade decodes canned
    /// `202` JSON → same DTO as hand-written path. Auth + POST path asserted
    /// (no Idempotency-Key on generated input). No real network. Still
    /// Partial — not live call-parity Done.
    @Test func factoryClientCreateDeletionRequestViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            DeletionRequestDTO.self,
            from: Self.deletionRequestJSON
        )
        let transport = OpenAPITestTransport(
            status: .accepted,
            body: Self.deletionRequestJSON
        ) { request, operationID in
            #expect(operationID == "createDeletionRequest")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/me/deletion-request") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPICreateDeletionRequestFacade(client: client)
        let request = try await facade.createDeletionRequest(
            DeletionRequestCreateDTO(acknowledgeLegalHold: true)
        )
        #expect(request == handwritten)
        #expect(request.status == "recorded")
        #expect(request.sessionsCleared == 2)
        #expect(request.operatorProcess == "self_host_operator_review")
    }

    /// Offline e2e (twenty-third op / twentieth write): factory + injected
    /// `OpenAPITestTransport` + updateOrganizationMemberRole façade decodes
    /// canned `200` JSON → same DTO as hand-written path. Auth + PUT path
    /// asserted (no Idempotency-Key on generated input). No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientUpdateOrganizationMemberRoleViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            OrganizationMemberDTO.self,
            from: Self.organizationMemberJSON
        )
        let orgID = "org-members-1"
        let userID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
        let transport = OpenAPITestTransport(
            body: Self.organizationMemberJSON
        ) { request, operationID in
            #expect(operationID == "updateOrganizationMemberRole")
            #expect(request.method == .put)
            #expect(request.path?.contains("/v1/organizations/\(orgID)/members/\(userID)") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIUpdateOrganizationMemberRoleFacade(client: client)
        let member = try await facade.updateOrganizationMemberRole(
            organizationID: orgID,
            userID: userID,
            role: "administrator"
        )
        #expect(member == handwritten)
        #expect(member.role == "administrator")
        #expect(member.displayName == "Accountant")
        #expect(member.createdAt == "2026-07-02T10:00:00Z")
    }

    /// Offline e2e (twenty-fourth op / financial read): factory + injected
    /// `OpenAPITestTransport` + getInvoice façade decodes canned `200` JSON →
    /// same DTO as hand-written path. Auth + path asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientGetInvoiceViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            InvoiceDetailDTO.self,
            from: Self.invoiceDetailJSON
        )
        let invoiceID = "inv-1"
        let transport = OpenAPITestTransport(
            body: Self.invoiceDetailJSON
        ) { request, operationID in
            #expect(operationID == "getInvoice")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/invoices/\(invoiceID)") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetInvoiceFacade(client: client)
        let detail = try await facade.invoice(id: InvoiceID(rawValue: invoiceID))
        #expect(detail == handwritten)
        #expect(detail.summary.id.rawValue == invoiceID)
        #expect(detail.settlements?.count == 1)
    }

    /// Offline e2e (twenty-fifth op / financial read): factory + injected
    /// `OpenAPITestTransport` + listBankTransactions façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientListBankTransactionsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            BankTransactionPageDTO.self,
            from: Self.bankTransactionPageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.bankTransactionPageJSON
        ) { request, operationID in
            #expect(operationID == "listBankTransactions")
            #expect(request.method == .get)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListBankTransactionsFacade(client: client)
        let page = try await facade.listBankTransactions(limit: 50)
        #expect(page == handwritten)
        #expect(page.transactions.count == 1)
        #expect(page.nextCursor == "btx-1")
    }

    /// Offline e2e (twenty-sixth op / financial read): factory + injected
    /// `OpenAPITestTransport` + listReconciliationInbox façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientListReconciliationInboxViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ReconciliationInboxPageDTO.self,
            from: Self.reconciliationInboxPageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.reconciliationInboxPageJSON
        ) { request, operationID in
            #expect(operationID == "listReconciliationInbox")
            #expect(request.method == .get)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListReconciliationInboxFacade(client: client)
        let page = try await facade.reconciliationInbox(limit: 50)
        #expect(page == handwritten)
        #expect(page.suggestions.count == 1)
        #expect(page.nextCursor == "sug-1")
    }

    /// Offline e2e (twenty-seventh op / financial read): factory + injected
    /// `OpenAPITestTransport` + getBankTransaction façade decodes canned
    /// `200` JSON → same domain as hand-written path. Auth + path asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetBankTransactionViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            BankTransactionSummary.self,
            from: Self.bankTransactionJSON
        )
        let bankTransactionID = "btx-1"
        let transport = OpenAPITestTransport(
            body: Self.bankTransactionJSON
        ) { request, operationID in
            #expect(operationID == "getBankTransaction")
            #expect(request.method == .get)
            #expect(
                request.path?.contains("/v1/bank-transactions/\(bankTransactionID)") == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetBankTransactionFacade(client: client)
        let tx = try await facade.bankTransaction(
            id: BankTransactionID(rawValue: bankTransactionID)
        )
        #expect(tx == handwritten)
        #expect(tx.remittance == "FV/1")
        #expect(tx.availableAmount == tx.amount)
    }

    /// Offline e2e (twenty-eighth op / ops read): factory + injected
    /// `OpenAPITestTransport` + listSyncRuns façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientListSyncRunsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            SyncRunPageDTO.self,
            from: Self.syncRunPageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.syncRunPageJSON
        ) { request, operationID in
            #expect(operationID == "listSyncRuns")
            #expect(request.method == .get)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListSyncRunsFacade(client: client)
        let page = try await facade.listSyncRuns(limit: 50)
        #expect(page == handwritten)
        #expect(page.runs.count == 1)
        #expect(page.nextCursor == "run-1")
    }

    /// Offline e2e (twenty-ninth op / report read): factory + injected
    /// `OpenAPITestTransport` + getAgingReport façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientGetAgingReportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            AgingReportDTO.self,
            from: Self.agingReportJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.agingReportJSON
        ) { request, operationID in
            #expect(operationID == "getAgingReport")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/reports/aging") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetAgingReportFacade(client: client)
        let report = try await facade.agingReport()
        #expect(report == handwritten)
        #expect(report.currency == "PLN")
        #expect(report.receivables.total == "150.00")
    }

    /// Offline e2e (thirtieth op / session read): factory + injected
    /// `OpenAPITestTransport` + listSessions façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientListSessionsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            SessionListDTO.self,
            from: Self.sessionsJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.sessionsJSON
        ) { request, operationID in
            #expect(operationID == "listSessions")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/sessions") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListSessionsFacade(client: client)
        let list = try await facade.listSessions()
        #expect(list == handwritten)
        #expect(list.sessions.count == 2)
        #expect(list.sessions[0].current == true)
    }

    /// Offline e2e (thirty-first op / policy read): factory + injected
    /// `OpenAPITestTransport` + getClientPolicy façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth asserted. No real network.
    /// Still Partial — not live call-parity Done.
    @Test func factoryClientGetClientPolicyViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: Self.clientPolicyJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.clientPolicyJSON
        ) { request, operationID in
            #expect(operationID == "getClientPolicy")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/client-policy") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetClientPolicyFacade(client: client)
        let policy = try await facade.clientPolicy()
        #expect(policy == handwritten)
        #expect(policy.aiPolicy == "aiDisabled")
        #expect(policy.cacheRetentionDays == 30)
    }

    /// Offline e2e (thirty-second op / notification read): factory + injected
    /// `OpenAPITestTransport` + getNotificationEvent façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetNotificationEventViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            NotificationEventDTO.self,
            from: Self.notificationEventJSON
        )
        let eventID = "cccccccc-cccc-cccc-cccc-cccccccccccc"
        let transport = OpenAPITestTransport(
            body: Self.notificationEventJSON
        ) { request, operationID in
            #expect(operationID == "getNotificationEvent")
            #expect(request.method == .get)
            #expect(
                request.path?.contains("/v1/notification-events/\(eventID)") == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetNotificationEventFacade(client: client)
        let event = try await facade.notificationEvent(id: eventID)
        #expect(event == handwritten)
        #expect(event.category == "sync.completed")
        #expect(event.detail == .object([:]))
    }

    /// Offline e2e (thirty-third op / ops read): factory + injected
    /// `OpenAPITestTransport` + getSyncRun façade decodes canned `200`
    /// JSON → same DTO as hand-written path. Auth + path asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetSyncRunViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            SyncRunDTO.self,
            from: Self.syncRunDetailJSON
        )
        let syncRunID = "run-1"
        let transport = OpenAPITestTransport(
            body: Self.syncRunDetailJSON
        ) { request, operationID in
            #expect(operationID == "getSyncRun")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/sync-runs/\(syncRunID)") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetSyncRunFacade(client: client)
        let run = try await facade.syncRun(id: syncRunID)
        #expect(run == handwritten)
        #expect(run.status == "completed")
        #expect(run.detail == .object([:]))
    }

    /// Offline e2e (thirty-fourth op / report read): factory + injected
    /// `OpenAPITestTransport` + getCashFlowReport façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetCashFlowReportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            CashFlowReportDTO.self,
            from: Self.cashFlowReportJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.cashFlowReportJSON
        ) { request, operationID in
            #expect(operationID == "getCashFlowReport")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/reports/cash-flow") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetCashFlowReportFacade(client: client)
        let report = try await facade.cashFlowReport()
        #expect(report == handwritten)
        #expect(report.currency == "PLN")
        #expect(report.receivables.total == "120.00")
        #expect(report.payables.total == "50.00")
    }

    /// Offline e2e (thirty-fifth op / ops read): factory + injected
    /// `OpenAPITestTransport` + listAuditEvents façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientListAuditEventsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            AuditEventPageDTO.self,
            from: Self.auditEventPageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.auditEventPageJSON
        ) { request, operationID in
            #expect(operationID == "listAuditEvents")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/audit-events") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListAuditEventsFacade(client: client)
        let page = try await facade.listAuditEvents(limit: 50)
        #expect(page == handwritten)
        #expect(page.events.count == 1)
        #expect(page.nextCursor == "42")
        #expect(page.events[0].detail == .object([:]))
    }

    /// Offline e2e (thirty-sixth op / ops read): factory + injected
    /// `OpenAPITestTransport` + listDeadLetterJobs façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientListDeadLetterJobsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            DeadLetterJobPageDTO.self,
            from: Self.deadLetterJobPageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.deadLetterJobPageJSON
        ) { request, operationID in
            #expect(operationID == "listDeadLetterJobs")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/jobs/dead-letters") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListDeadLetterJobsFacade(client: client)
        let page = try await facade.listDeadLetters(limit: 50)
        #expect(page == handwritten)
        #expect(page.jobs.count == 1)
        #expect(page.jobs[0].kind == "reconcile_org")
        #expect(page.nextCursor == "11111111-1111-1111-1111-111111111111")
    }

    /// Offline e2e (thirty-seventh op / member read): factory + injected
    /// `OpenAPITestTransport` + listOrganizationMembers façade decodes
    /// canned `200` JSON → same DTO as hand-written path. Auth + path
    /// asserted. No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientListOrganizationMembersViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            OrganizationMemberListDTO.self,
            from: Self.organizationMembersJSON
        )
        let organizationID = "org-members-1"
        let transport = OpenAPITestTransport(
            body: Self.organizationMembersJSON
        ) { request, operationID in
            #expect(operationID == "listOrganizationMembers")
            #expect(request.method == .get)
            #expect(
                request.path?.contains(
                    "/v1/organizations/\(organizationID)/members"
                ) == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListOrganizationMembersFacade(client: client)
        let list = try await facade.listOrganizationMembers(
            organizationID: organizationID
        )
        #expect(list == handwritten)
        #expect(list.members.count == 2)
        #expect(list.members[0].role == "owner")
        #expect(list.members[1].role == "accountant")
    }

    /// Offline e2e (thirty-eighth op / connection read): factory + injected
    /// `OpenAPITestTransport` + listKsefConnections façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted. Read-only
    /// list — not connection manage. No real network. Still Partial — not
    /// live call-parity Done.
    @Test func factoryClientListKsefConnectionsViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            KsefConnectionListDTO.self,
            from: Self.ksefConnectionsJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.ksefConnectionsJSON
        ) { request, operationID in
            #expect(operationID == "listKsefConnections")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/ksef-connections") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIListKsefConnectionsFacade(client: client)
        let list = try await facade.listKsefConnections()
        #expect(list == handwritten)
        #expect(list.connections.count == 2)
        #expect(list.connections[0].status == "active")
        #expect(list.connections[1].revokedAt == "2026-07-04T12:00:00Z")
    }

    /// Offline e2e (thirty-ninth op / sync read): factory + injected
    /// `OpenAPITestTransport` + getClientChanges façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetClientChangesViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ChangePageDTO.self,
            from: Self.changePageJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.changePageJSON
        ) { request, operationID in
            #expect(operationID == "getClientChanges")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/client/changes") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetClientChangesFacade(client: client)
        let page = try await facade.changesPage(after: "cursor-7", limit: 200)
        #expect(page == handwritten)
        #expect(page.changes.count == 2)
        #expect(page.nextCursor == "8")
        #expect(page.changes[0].resourceID == "inv-1")
        #expect(page.changes[1].operation == "delete")
    }

    /// Offline e2e (fortieth op / ops report): factory + injected
    /// `OpenAPITestTransport` + reconcileObjectStore façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + POST path
    /// asserted (report-only). No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientReconcileObjectStoreViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            ObjectStoreReconcileReportDTO.self,
            from: Self.objectStoreReconcileReportJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.objectStoreReconcileReportJSON
        ) { request, operationID in
            #expect(operationID == "reconcileObjectStore")
            #expect(request.method == .post)
            #expect(request.path?.contains("/v1/ops/object-store/reconcile") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIReconcileObjectStoreFacade(client: client)
        let report = try await facade.reconcileObjectStore()
        #expect(report == handwritten)
        #expect(report.orphans == 2)
        #expect(report.missing == 1)
        #expect(report.storeObjects == 40)
        #expect(report.referencedObjects == 38)
    }

    /// Offline e2e (forty-first op / export read): factory + injected
    /// `OpenAPITestTransport` + getMyLatestExport façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetMyLatestExportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            OrganizationExportDTO.self,
            from: Self.organizationExportCompletedJSON
        )
        let transport = OpenAPITestTransport(
            body: Self.organizationExportCompletedJSON
        ) { request, operationID in
            #expect(operationID == "getMyLatestExport")
            #expect(request.method == .get)
            #expect(request.path?.contains("/v1/me/export") == true)
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetMyLatestExportFacade(client: client)
        let export = try await facade.myLatestExport()
        #expect(export == handwritten)
        #expect(export.status == "completed")
        #expect(export.format == "json")
        #expect(export.downloadPath == "/v1/exports/download/tok-1")
    }

    /// Offline e2e (forty-second op / export read): factory + injected
    /// `OpenAPITestTransport` + getOrganizationExport façade decodes canned
    /// `200` JSON → same DTO as hand-written path. Auth + path asserted.
    /// No real network. Still Partial — not live call-parity Done.
    @Test func factoryClientGetOrganizationExportViaTestTransportMapsToDTO() async throws {
        let handwritten = try JSONDecoder().decode(
            OrganizationExportDTO.self,
            from: Self.organizationExportCompletedJSON
        )
        let organizationID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
        let exportID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let transport = OpenAPITestTransport(
            body: Self.organizationExportCompletedJSON
        ) { request, operationID in
            #expect(operationID == "getOrganizationExport")
            #expect(request.method == .get)
            #expect(
                request.path?.contains(
                    "/v1/organizations/\(organizationID)/exports/\(exportID)"
                ) == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetOrganizationExportFacade(client: client)
        let export = try await facade.organizationExport(
            organizationID: organizationID,
            exportID: exportID
        )
        #expect(export == handwritten)
        #expect(export.status == "completed")
        #expect(export.format == "json")
        #expect(export.downloadPath == "/v1/exports/download/tok-1")
    }

    /// Offline e2e (forty-third op / binary read): factory + injected
    /// `OpenAPITestTransport` + getInvoiceSource façade collects canned
    /// `application/xml` bytes + `Content-Disposition` filename. Auth +
    /// path asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientGetInvoiceSourceViaTestTransportMapsToBytes() async throws {
        let sourceBytes = Data("<Faktura>FV/2026/001</Faktura>".utf8)
        let invoiceID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let transport = OpenAPITestTransport(
            body: sourceBytes,
            contentType: "application/xml",
            contentDisposition: "attachment; filename=\"inv-1.xml\""
        ) { request, operationID in
            #expect(operationID == "getInvoiceSource")
            #expect(request.method == .get)
            #expect(
                request.path?.contains("/v1/invoices/\(invoiceID)/source") == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIGetInvoiceSourceFacade(client: client)
        let source = try await facade.downloadInvoiceSource(
            id: InvoiceID(rawValue: invoiceID)
        )
        #expect(source.data == sourceBytes)
        #expect(source.filename == "inv-1.xml")
    }

    /// Offline e2e (forty-fourth op / binary read): factory + injected
    /// `OpenAPITestTransport` + downloadExportArtifact façade collects
    /// canned `application/zip` bytes + `Content-Disposition` filename.
    /// Auth + path asserted. No real network. Still Partial — not live
    /// call-parity Done.
    @Test func factoryClientDownloadExportArtifactViaTestTransportMapsToBytes() async throws {
        let zipBytes = Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00])
        let downloadToken = "tok-zip-1"
        let transport = OpenAPITestTransport(
            body: zipBytes,
            contentType: "application/zip",
            contentDisposition: "attachment; filename=\"export-1.zip\""
        ) { request, operationID in
            #expect(operationID == "downloadExportArtifact")
            #expect(request.method == .get)
            #expect(
                request.path?.contains("/v1/exports/download/\(downloadToken)") == true
            )
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
        }
        let serverURL = try #require(URL(string: "http://127.0.0.1:18080"))
        let client = OpenAPILiveClientFactory.makeClient(
            serverURL: serverURL,
            bearerToken: "token-abc",
            organizationID: "org-selected",
            transport: transport
        )
        let facade = OpenAPIDownloadExportArtifactFacade(client: client)
        let artifact = try await facade.downloadExportArtifact(
            downloadToken: downloadToken
        )
        #expect(artifact.data == zipBytes)
        #expect(artifact.filename == "export-1.zip")
    }
}
