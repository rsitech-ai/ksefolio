import Foundation
import Testing

@testable import KSeFAppSupport
import KSeFAPI
import KSeFDomain

private enum DashboardLoaderError: Error, Equatable {
    case unavailable
}

@Suite struct AppAPITests {
    @Test func generatedDashboardAPIDelegatesToLoader() async throws {
        let expected = try JSONDecoder().decode(
            DashboardOverviewDTO.self,
            from: Data(
                """
                {
                  "asOf": "2026-07-23T08:00:00Z",
                  "currency": "PLN",
                  "dueSoonDays": 7,
                  "receivablesTotal": {"amount": "100.00", "currency": "PLN"},
                  "receivablesOverdueTotal": {"amount": "20.00", "currency": "PLN"},
                  "payablesTotal": {"amount": "50.00", "currency": "PLN"},
                  "payablesDueSoonTotal": {"amount": "10.00", "currency": "PLN"},
                  "reconciliationPendingCount": 2,
                  "unmatchedBankTransactionTotal": {"amount": "30.00", "currency": "PLN"},
                  "ksefSync": {"status": "known", "lastSuccessAt": "2026-07-23T07:59:00Z"},
                  "bankImport": {"status": "unknown", "lastSuccessAt": null},
                  "certificateAlerts": []
                }
                """.utf8
            )
        )
        let api = GeneratedDashboardAPI(load: { expected })

        #expect(try await api.dashboard() == expected)
    }

    @Test func generatedDashboardAPIPropagatesTypedFailure() async {
        let api = GeneratedDashboardAPI {
            throw DashboardLoaderError.unavailable
        }

        await #expect(throws: DashboardLoaderError.unavailable) {
            _ = try await api.dashboard()
        }
    }

    @Test func generatedInvoiceDetailAPIDelegatesToLoader() async throws {
        let expected = try JSONDecoder().decode(
            InvoiceDetailDTO.self,
            from: Data(
                """
                {
                  "id": "inv-1",
                  "organizationID": "org-1",
                  "direction": "receivable",
                  "counterpartyName": "Beta",
                  "invoiceNumber": "FV/1",
                  "issueDate": "2026-07-23",
                  "grossAmount": {"amount": "10.00", "currency": "PLN"},
                  "openAmount": {"amount": "10.00", "currency": "PLN"},
                  "paymentState": "unpaid",
                  "resourceVersion": "v1"
                }
                """.utf8
            )
        )
        let expectedID = InvoiceID(rawValue: "inv-1")
        let api = GeneratedInvoiceDetailAPI { id in
            #expect(id == expectedID)
            return expected
        }

        #expect(try await api.invoice(id: expectedID) == expected)
    }

    @Test func generatedBankTransactionAPIDelegatesToLoader() async throws {
        let expected = try JSONDecoder().decode(
            BankTransactionSummary.self,
            from: Data(
                """
                {
                  "id": "bank-1",
                  "organizationID": "org-1",
                  "bookingDate": "2026-07-23",
                  "amount": {"amount": "10.00", "currency": "PLN"},
                  "availableAmount": {"amount": "10.00", "currency": "PLN"},
                  "credit": true,
                  "resourceVersion": "v1"
                }
                """.utf8
            )
        )
        let expectedID = BankTransactionID(rawValue: "bank-1")
        let api = GeneratedBankTransactionAPI { id in
            #expect(id == expectedID)
            return expected
        }

        #expect(try await api.bankTransaction(id: expectedID) == expected)
    }
}
