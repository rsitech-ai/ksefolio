import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getDashboard output → same DTO as hand-written path.
struct OpenAPIGetDashboardFacadeTests {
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

    private static let dashboardWithUnknownResponseEnumsJSON = Data(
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
          "ksefSync": {"status": "degraded", "lastSuccessAt": null},
          "bankImport": {"status": "known", "lastSuccessAt": null},
          "certificateAlerts": [
            {
              "credentialID": "cred-1",
              "subject": "CN=Test",
              "certificateFingerprint": "aa:bb:cc",
              "validUntil": "2026-08-01T00:00:00Z",
              "daysRemaining": 10,
              "severity": "notice"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.DashboardOverview.self,
            from: Self.dashboardJSON
        )
        let handwritten = try JSONDecoder().decode(
            DashboardOverviewDTO.self,
            from: Self.dashboardJSON
        )

        let facade = OpenAPIGetDashboardFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let overview = try await facade.dashboard()
        #expect(overview == handwritten)
        #expect(overview.currency == "PLN")
        #expect(overview.receivablesTotal.rawAmount == "150.00")
        #expect(overview.ksefSync.isUnknown)
        #expect(overview.bankImport.lastSuccessAt == "2026-07-21T12:00:00Z")
        #expect(overview.certificateAlerts.count == 1)
        #expect(overview.certificateAlerts[0].severity == "warning")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "capability.missing",
            detail: "No dashboard.read",
            traceID: "trace-dashboard-1"
        )
        let facade = OpenAPIGetDashboardFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.dashboard()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func unknownResponseEnumsDecodeAndReachDomainFallbacks() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let generated = try decoder.decode(
            Components.Schemas.DashboardOverview.self,
            from: Self.dashboardWithUnknownResponseEnumsJSON
        )
        let overview = try generated.asDomain()

        #expect(overview.ksefSync.status == "degraded")
        #expect(!overview.ksefSync.isKnown)
        #expect(overview.ksefSync.isUnknown)
        #expect(overview.certificateAlerts[0].severity == "notice")
    }
}
