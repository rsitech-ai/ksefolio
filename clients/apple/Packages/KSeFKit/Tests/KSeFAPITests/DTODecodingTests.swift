import Foundation
import Testing

import KSeFDomain
import KSeFSync

@testable import KSeFAPI

enum Fixtures {
    static let bootstrap = Data(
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

    static let changePage = Data(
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

    static let problem = Data(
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

    static let token = Data(
        """
        {
          "accessToken": "at-new",
          "expiresIn": 900,
          "refreshToken": "rt-rotated"
        }
        """.utf8
    )

    static let reconciliationInbox = Data(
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

    static let bankImport = Data(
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

    static let bankTransactionPage = Data(
        """
        {
          "transactions": [
            {
              "id": "btx-1",
              "organizationID": "org-1",
              "bookingDate": "2026-07-01",
              "amount": {"amount": "123.45", "currency": "PLN"},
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

    static let bankTransaction = Data(
        """
        {
          "id": "btx-1",
          "organizationID": "org-1",
          "bookingDate": "2026-07-01",
          "amount": {"amount": "123.45", "currency": "PLN"},
          "credit": true,
          "remittance": "FV/1",
          "counterpartyName": "Kontrahent",
          "resourceVersion": "1"
        }
        """.utf8
    )

    static let reviewConfirmed = Data(
        """
        {
          "suggestionID": "sug-1",
          "status": "confirmed",
          "resourceVersion": "2"
        }
        """.utf8
    )

    static let dashboard = Data(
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
          "certificateAlerts": []
        }
        """.utf8
    )

    static let agingReport = Data(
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

    static let cashFlowReport = Data(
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

    static let organizationMembers = Data(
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

    static let organizationMember = Data(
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

    static let deadLetterPage = Data(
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
          "nextCursor": null
        }
        """.utf8
    )

    static let requeuedJob = Data(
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

    static let invoiceDetail = Data(
        """
        {
          "id": "inv-1",
          "organizationID": "org-1",
          "direction": "receivable",
          "counterpartyName": "Beta Handel SA",
          "counterpartyNIP": "5260250274",
          "invoiceNumber": "FV/2026/001",
          "ksefNumber": "KSeF-2026-001",
          "issueDate": "2026-06-15",
          "dueDate": "2026-07-15",
          "grossAmount": {"amount": "1230.00", "currency": "PLN"},
          "openAmount": {"amount": "230.00", "currency": "PLN"},
          "paymentState": "partiallyPaid",
          "resourceVersion": "v3",
          "saleDate": "2026-06-14",
          "vatAmount": {"amount": "230.00", "currency": "PLN"},
          "bankAccounts": ["PL61109010140000071219812874"],
          "relatedInvoiceIDs": ["inv-2", "inv-3"],
          "relations": [
            {"invoiceID": "inv-2", "kind": "corrects", "role": "correctionOf"},
            {"invoiceID": "inv-3", "kind": "corrects", "role": "correctedBy"}
          ],
          "settlements": [
            {
              "id": "set-1",
              "kind": "allocation",
              "amount": {"amount": "1000.00", "currency": "PLN"},
              "occurredAt": "2026-07-01T10:00:00Z",
              "note": "Bank match"
            },
            {
              "id": "set-2",
              "kind": "manual",
              "amount": {"amount": "0.00", "currency": "PLN"},
              "occurredAt": "2026-07-02T12:00:00Z"
            }
          ]
        }
        """.utf8
    )
}

@Suite struct DTODecodingTests {
    @Test func decodesBootstrap() throws {
        let dto = try JSONDecoder().decode(BootstrapDTO.self, from: Fixtures.bootstrap)
        #expect(dto.changeCursor == "cur-42")
        #expect(dto.organizations == [
            OrganizationDTO(id: "org-1", name: "Testowa Firma Sp. z o.o.", nip: "5260250274"),
            OrganizationDTO(id: "org-2", name: "Druga Organizacja", nip: "5250000000"),
        ])
        #expect(dto.capabilities == ["invoice.read", "settlement.create"])
        #expect(dto.policy.aiPolicy == "onDeviceOnly")
        #expect(dto.policy.cacheRetentionDays == 30)
        #expect(dto.policy.requireLocalAuthForSensitiveActions == true)
        #expect(dto.server.openAPIHash == "sha256:abc")
        let invoice = try #require(dto.invoices?.first)
        #expect(invoice.id == InvoiceID(rawValue: "inv-1"))
        #expect(invoice.grossAmount.rawAmount == "1230.00")
        #expect(invoice.paymentState == .unpaid)
    }

    @Test func decodesChangePageAndMapsToResourceChanges() throws {
        let dto = try JSONDecoder().decode(ChangePageDTO.self, from: Fixtures.changePage)
        let page = try dto.changePage()

        #expect(page.nextCursor == "8")
        #expect(page.highWaterMark == "8")
        #expect(page.isCaughtUp)
        #expect(page.changes.count == 2)

        let upsert = page.changes[0]
        #expect(upsert.sequence == 7)
        #expect(upsert.operation == .upsert)
        #expect(upsert.resourceVersion == "v3")
        let payload = try #require(upsert.payload)
        let summary = try JSONDecoder().decode(InvoiceSummary.self, from: payload)
        #expect(summary.id == InvoiceID(rawValue: "inv-1"))
        #expect(summary.openAmount.rawAmount == "0.00")
        #expect(summary.paymentState == .paid)

        let delete = page.changes[1]
        #expect(delete.operation == .delete)
        #expect(delete.payload == nil)
    }

    @Test func unknownOperationFailsMapping() throws {
        let dto = ChangeDTO(
            sequence: 1,
            resourceType: "invoice",
            resourceID: "inv-1",
            operation: "merge",
            resourceVersion: "v1",
            payload: nil
        )
        #expect(throws: APIError.self) {
            _ = try dto.resourceChange()
        }
    }

    @Test func decodesProblemJSON() throws {
        let problem = try JSONDecoder().decode(ProblemDetails.self, from: Fixtures.problem)
        #expect(problem.status == 409)
        #expect(problem.code == "resource.versionConflict")
        #expect(problem.traceID == "trace-123")
        #expect(problem.isVersionConflict)
    }

    @Test func decodesReconciliationInbox() throws {
        let page = try JSONDecoder().decode(
            ReconciliationInboxPageDTO.self, from: Fixtures.reconciliationInbox
        )
        #expect(page.nextCursor == "sug-1")
        let suggestion = try #require(page.suggestions.first)
        #expect(suggestion.id == SuggestionID(rawValue: "sug-1"))
        #expect(suggestion.bankTransactionID == BankTransactionID(rawValue: "btx-1"))
        #expect(suggestion.invoiceID == InvoiceID(rawValue: "inv-1"))
        #expect(suggestion.confidence == 100)
        #expect(suggestion.features.count == 2)
        #expect(suggestion.proposedAmount?.rawAmount == "1230.00")
        #expect(suggestion.resourceVersion == "1")
    }

    @Test func decodesBankImportAndReviewResult() throws {
        let imported = try JSONDecoder().decode(BankImportDTO.self, from: Fixtures.bankImport)
        #expect(imported.status == "committed")
        #expect(imported.transactionCount == 2)

        let reviewed = try JSONDecoder().decode(
            ReconciliationReviewResultDTO.self, from: Fixtures.reviewConfirmed
        )
        #expect(reviewed.suggestionID == "sug-1")
        #expect(reviewed.status == .confirmed)
        #expect(reviewed.resourceVersion == "2")
    }

    @Test func decodesBankTransactionPage() throws {
        let page = try JSONDecoder().decode(
            BankTransactionPageDTO.self, from: Fixtures.bankTransactionPage
        )
        #expect(page.nextCursor == "btx-1")
        let tx = try #require(page.transactions.first)
        #expect(tx.id == BankTransactionID(rawValue: "btx-1"))
        #expect(tx.organizationID == OrganizationID(rawValue: "org-1"))
        #expect(tx.amount.rawAmount == "123.45")
        #expect(tx.credit)
        #expect(tx.remittance == "FV/1")
    }

    @Test func detectsServerStyleVersionConflictCode() {
        let problem = ProblemDetails(
            type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT"
        )
        #expect(problem.isVersionConflict)
        #expect(APIError.problem(problem).isVersionConflict)
    }

    @Test func decodesDashboardOverview() throws {
        let dto = try JSONDecoder().decode(DashboardOverviewDTO.self, from: Fixtures.dashboard)
        #expect(dto.dueSoonDays == 7)
        #expect(dto.receivablesTotal.rawAmount == "150.00")
        #expect(dto.receivablesOverdueTotal.rawAmount == "100.00")
        #expect(dto.payablesTotal.rawAmount == "80.00")
        #expect(dto.payablesDueSoonTotal.rawAmount == "20.00")
        #expect(dto.reconciliationPendingCount == 3)
        #expect(dto.unmatchedBankTransactionTotal.rawAmount == "173.45")
        #expect(dto.ksefSync.isUnknown)
        #expect(dto.ksefSync.lastSuccessAt == nil)
        #expect(dto.bankImport.status == "known")
        #expect(dto.bankImport.lastSuccessAt == "2026-07-21T12:00:00Z")
    }

    @Test func decodesAgingReport() throws {
        let dto = try JSONDecoder().decode(AgingReportDTO.self, from: Fixtures.agingReport)
        #expect(dto.currency == "PLN")
        #expect(dto.receivables.total == "150.00")
        #expect(dto.receivables.buckets[0].key == "not_due")
        #expect(dto.receivables.buckets[0].amount == "100.00")
        #expect(dto.payables.buckets[1].displayLabel == "1–30 days")
        #expect(dto.accessibilitySummary.contains("150.00"))
        #expect(OrganizationCapability.manage == "organization.manage")
    }

    @Test func decodesCashFlowReport() throws {
        let dto = try JSONDecoder().decode(CashFlowReportDTO.self, from: Fixtures.cashFlowReport)
        #expect(dto.currency == "PLN")
        #expect(dto.receivables.total == "120.00")
        #expect(dto.receivables.buckets[0].key == "1_7")
        #expect(dto.receivables.buckets[0].amount == "40.00")
        #expect(dto.receivables.buckets[1].displayLabel == "8–14 days")
        #expect(dto.payables.buckets[2].key == "15_30")
        #expect(dto.payables.buckets[2].amount == "35.00")
        #expect(dto.accessibilitySummary.contains("Upcoming receivables"))
        #expect(dto.accessibilitySummary.contains("50.00"))
    }

    @Test func decodesOrganizationMembers() throws {
        let list = try JSONDecoder().decode(
            OrganizationMemberListDTO.self, from: Fixtures.organizationMembers
        )
        #expect(list.members.count == 2)
        #expect(list.members[0].email == "owner@example.com")
        #expect(list.members[1].role == "accountant")
        let updated = try JSONDecoder().decode(
            OrganizationMemberDTO.self, from: Fixtures.organizationMember
        )
        #expect(updated.role == "reviewer")
    }

    @Test func decodesDeadLetterJobPage() throws {
        let page = try JSONDecoder().decode(
            DeadLetterJobPageDTO.self, from: Fixtures.deadLetterPage
        )
        #expect(page.nextCursor == nil)
        let job = try #require(page.jobs.first)
        #expect(job.id == "11111111-1111-1111-1111-111111111111")
        #expect(job.kind == "reconcile_org")
        #expect(job.attempt == 8)
        #expect(job.lastError == "handler failed: missing field")
        #expect(JobCapability.deadLetters == "jobs.dead_letters")
    }

    @Test func decodesRequeuedJob() throws {
        let job = try JSONDecoder().decode(RequeuedJobDTO.self, from: Fixtures.requeuedJob)
        #expect(job.state == "pending")
        #expect(job.attempt == 0)
        #expect(job.kind == "reconcile_org")
    }

    @Test func decodesInvoiceDetailWithSettlementsAndRelated() throws {
        let dto = try JSONDecoder().decode(InvoiceDetailDTO.self, from: Fixtures.invoiceDetail)
        #expect(dto.summary.id == InvoiceID(rawValue: "inv-1"))
        #expect(dto.summary.invoiceNumber == "FV/2026/001")
        #expect(dto.summary.paymentState == .partiallyPaid)
        #expect(dto.summary.openAmount.rawAmount == "230.00")
        #expect(dto.saleDate == "2026-06-14")
        #expect(dto.vatAmount?.rawAmount == "230.00")
        #expect(dto.bankAccounts == ["PL61109010140000071219812874"])
        #expect(dto.relatedInvoiceIDs == ["inv-2", "inv-3"])
        let relations = try #require(dto.relations)
        #expect(relations.count == 2)
        #expect(relations[0].invoiceID == InvoiceID(rawValue: "inv-2"))
        #expect(relations[0].kind == "corrects")
        #expect(relations[0].role == .correctionOf)
        #expect(relations[0].displayLabel == "Correction of")
        #expect(relations[1].role == .correctedBy)
        #expect(dto.documentRelations.count == 2)
        let settlements = try #require(dto.settlements)
        #expect(settlements.count == 2)
        #expect(settlements[0].kind == "allocation")
        #expect(settlements[0].amount.rawAmount == "1000.00")
        #expect(settlements[0].note == "Bank match")
        #expect(settlements[1].kind == "manual")
        #expect(settlements[1].note == nil)
    }

    @Test func invoiceDetailSummaryOnlyFallbackHasNoSettlements() throws {
        let summary = try JSONDecoder().decode(
            InvoiceSummary.self, from: Data(
                """
                {
                  "id": "inv-1",
                  "organizationID": "org-1",
                  "direction": "receivable",
                  "counterpartyName": "Beta",
                  "invoiceNumber": "FV/1",
                  "issueDate": "2026-06-15",
                  "grossAmount": {"amount": "10.00", "currency": "PLN"},
                  "openAmount": {"amount": "10.00", "currency": "PLN"},
                  "paymentState": "unpaid",
                  "resourceVersion": "v1"
                }
                """.utf8
            )
        )
        let fallback = InvoiceDetailDTO.summaryOnly(summary)
        #expect(fallback.summary.id == InvoiceID(rawValue: "inv-1"))
        #expect(fallback.settlements == nil)
        #expect(fallback.relatedInvoiceIDs == nil)
        #expect(fallback.vatAmount == nil)
    }
}
