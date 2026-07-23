import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Decode via generated schemas, map to domain, assert equals hand-written decode.
struct GeneratedMapperParityTests {
    private static let moneyJSON = Data(#"{"amount":"1230.00","currency":"PLN"}"#.utf8)

    private static let problemJSON = Data(
        """
        {
          "type": "https://ksef.example/problems/version-conflict",
          "title": "Resource version conflict",
          "status": 409,
          "code": "resource.versionConflict",
          "detail": "Invoice inv-1 changed on the server.",
          "traceID": "trace-123"
        }
        """.utf8
    )

    private static let invoiceSummaryJSON = Data(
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
          "openAmount": {"amount": "1230.00", "currency": "PLN"},
          "paymentState": "unpaid",
          "resourceVersion": "v1"
        }
        """.utf8
    )

    /// Fields present on both generated and hand-written schemas.
    private static let bankTransactionSummaryJSON = Data(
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

    /// Inbox-shaped payload (no organizationID); features + proposedAmount present.
    private static let reconciliationSuggestionJSON = Data(
        """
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
        """.utf8
    )

    private static let organizationJSON = Data(
        """
        {
          "id": "org-1",
          "name": "Testowa Firma Sp. z o.o.",
          "nip": "5260250274"
        }
        """.utf8
    )

    private static let clientPolicyJSON = Data(
        """
        {
          "aiPolicy": "onDeviceOnly",
          "spotlightIndexingAllowed": false,
          "cacheRetentionDays": 30,
          "notificationPreviewAllowed": true,
          "requireLocalAuthForSensitiveActions": true
        }
        """.utf8
    )

    /// Required fields only; omit createdAt (generated Date? vs DTO String?).
    private static let deviceJSON = Data(
        """
        {
          "id": "dev-1",
          "platform": "ios"
        }
        """.utf8
    )

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    /// Empty detail: generated required object ↔ DTO `JSONValue.object([:])`.
    private static let auditEventJSON = Data(
        """
        {
          "sequence": "42",
          "occurredAt": "2026-07-01T12:00:00Z",
          "action": "job.requeue",
          "resourceType": "job",
          "resourceID": "job-1",
          "detail": {}
        }
        """.utf8
    )

    /// Required fields + whole-second UTC startedAt; omit optional dates.
    private static let syncRunJSON = Data(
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

    /// Flat allOf payload; whole-second UTC settlement times for Date↔String parity.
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

    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationMemberJSON = Data(
        """
        {
          "userID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "email": "acct@example.com",
          "displayName": "Accountant",
          "role": "reviewer",
          "createdAt": "2026-07-02T10:00:00Z"
        }
        """.utf8
    )

    /// Whole-second UTC dates; free-form payload object.
    private static let deadLetterJobJSON = Data(
        """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "kind": "reconcile_org",
          "payload": {"organizationId": "org-1"},
          "attempt": 8,
          "lastError": "handler failed: missing field",
          "createdAt": "2026-07-20T10:00:00Z",
          "updatedAt": "2026-07-21T11:00:00Z"
        }
        """.utf8
    )

    /// Whole-second UTC dates; omit optional rotatedAt/revokedAt.
    private static let ksefConnectionJSON = Data(
        """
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

    @Test func moneyGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Money.self,
            from: Self.moneyJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(Money.self, from: Self.moneyJSON)
        #expect(mapped == handwritten)
    }

    @Test func moneyRejectsInvalidAmountOnMap() throws {
        let generated = Components.Schemas.Money(amount: "1e5", currency: "PLN")
        #expect(throws: OpenAPIMappingError.invalidMoney(amount: "1e5", currency: "PLN")) {
            _ = try generated.asDomain()
        }
    }

    @Test func problemGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Problem.self,
            from: Self.problemJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ProblemDetails.self,
            from: Self.problemJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.isVersionConflict)
    }

    @Test func invoiceSummaryGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.InvoiceSummary.self,
            from: Self.invoiceSummaryJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            InvoiceSummary.self,
            from: Self.invoiceSummaryJSON
        )
        #expect(mapped == handwritten)
    }

    @Test func bankTransactionSummaryGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankTransactionSummary.self,
            from: Self.bankTransactionSummaryJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            BankTransactionSummary.self,
            from: Self.bankTransactionSummaryJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.availableAmount == mapped.amount)
    }

    @Test func reconciliationSuggestionGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ReconciliationSuggestion.self,
            from: Self.reconciliationSuggestionJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ReconciliationSuggestion.self,
            from: Self.reconciliationSuggestionJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.organizationID == nil)
        #expect(mapped.features.count == 2)
    }

    @Test func organizationGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Organization.self,
            from: Self.organizationJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            OrganizationDTO.self,
            from: Self.organizationJSON
        )
        #expect(mapped == handwritten)
    }

    @Test func clientPolicyGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ClientPolicy.self,
            from: Self.clientPolicyJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: Self.clientPolicyJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.aiPolicy == "onDeviceOnly")
    }

    @Test func deviceGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Device.self,
            from: Self.deviceJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            DeviceDTO.self,
            from: Self.deviceJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.createdAt == nil)
    }

    @Test func auditEventGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.AuditEvent.self,
            from: Self.auditEventJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            AuditEventDTO.self,
            from: Self.auditEventJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.detail == .object([:]))
        #expect(mapped.id == "42")
    }

    @Test func syncRunGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.SyncRun.self,
            from: Self.syncRunJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            SyncRunDTO.self,
            from: Self.syncRunJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.status == "completed")
        #expect(mapped.detail == .object([:]))
        #expect(mapped.finishedAt == nil)
        #expect(mapped.hwmAfter == nil)
    }

    @Test func invoiceDetailGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.InvoiceDetail.self,
            from: Self.invoiceDetailJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            InvoiceDetailDTO.self,
            from: Self.invoiceDetailJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.saleDate == "2026-06-14")
        #expect(mapped.relations?.count == 1)
        #expect(mapped.settlements?.count == 1)
        #expect(mapped.settlements?.first?.occurredAt == "2026-07-01T10:00:00Z")
    }

    @Test func organizationMemberGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.OrganizationMember.self,
            from: Self.organizationMemberJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            OrganizationMemberDTO.self,
            from: Self.organizationMemberJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.role == "reviewer")
        #expect(mapped.createdAt == "2026-07-02T10:00:00Z")
    }

    @Test func deadLetterJobGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.DeadLetterJob.self,
            from: Self.deadLetterJobJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            DeadLetterJobDTO.self,
            from: Self.deadLetterJobJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.kind == "reconcile_org")
        #expect(mapped.attempt == 8)
        #expect(mapped.payload == .object(["organizationId": .string("org-1")]))
        #expect(mapped.createdAt == "2026-07-20T10:00:00Z")
        #expect(mapped.updatedAt == "2026-07-21T11:00:00Z")
    }

    @Test func ksefConnectionGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.KsefConnection.self,
            from: Self.ksefConnectionJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            KsefConnectionDTO.self,
            from: Self.ksefConnectionJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.providerKind == "memory_test")
        #expect(mapped.status == "active")
        #expect(mapped.createdAt == "2026-07-01T12:00:00Z")
        #expect(mapped.rotatedAt == nil)
        #expect(mapped.revokedAt == nil)
    }

    @Test func notificationEventGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.NotificationEvent.self,
            from: Self.notificationEventJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            NotificationEventDTO.self,
            from: Self.notificationEventJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.category == "sync.completed")
        #expect(mapped.routeToken == "evt:cccccccc-cccc-cccc-cccc-cccccccccccc")
        #expect(mapped.createdAt == "2026-07-01T12:00:00Z")
        #expect(mapped.detail == .object([:]))
    }
}
