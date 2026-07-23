import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getCashFlowReport output → same DTO as hand-written path.
struct OpenAPIGetCashFlowReportFacadeTests {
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

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.CashFlowReport.self,
            from: Self.cashFlowReportJSON
        )
        let handwritten = try JSONDecoder().decode(
            CashFlowReportDTO.self,
            from: Self.cashFlowReportJSON
        )

        let facade = OpenAPIGetCashFlowReportFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let report = try await facade.cashFlowReport()
        #expect(report == handwritten)
        #expect(report.currency == "PLN")
        #expect(report.receivables.total == "120.00")
        #expect(report.receivables.buckets.count == 4)
        #expect(report.receivables.buckets[0].key == "1_7")
        #expect(report.receivables.buckets[0].amount == "40.00")
        #expect(report.receivables.buckets[1].key == "8_14")
        #expect(report.payables.total == "50.00")
        #expect(report.payables.buckets[2].key == "15_30")
        #expect(report.payables.buckets[2].amount == "35.00")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "capability.missing",
            detail: "No dashboard.read",
            traceID: "trace-cash-flow-1"
        )
        let facade = OpenAPIGetCashFlowReportFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.cashFlowReport()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func unknownBucketKeyDecodesAndReachesDisplayFallback() throws {
        let json = Data(
            String(decoding: Self.cashFlowReportJSON, as: UTF8.self)
                .replacingOccurrences(
                    of: "\"1_7\"",
                    with: "\"future_cash_bucket\""
                )
                .utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let generated = try decoder.decode(
            Components.Schemas.CashFlowReport.self,
            from: json
        )
        let report = try generated.asDomain()

        #expect(report.receivables.buckets[0].key == "future_cash_bucket")
        #expect(report.receivables.buckets[0].displayLabel == "future_cash_bucket")
        #expect(report.receivables.buckets[0].amount == "40.00")
    }

    @Test func programmaticEmptyBucketKeyFailsMapping() {
        let bucket = Components.Schemas.CashFlowBucket(
            key: .init(),
            amount: "40.00"
        )

        #expect(
            throws: OpenAPIMappingError.missingOpenEnumValue(
                schema: "CashFlowBucketKey"
            )
        ) {
            try bucket.asDomain()
        }
    }
}
