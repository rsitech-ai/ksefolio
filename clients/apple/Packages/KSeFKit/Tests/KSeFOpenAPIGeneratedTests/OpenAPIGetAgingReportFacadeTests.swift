import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getAgingReport output → same DTO as hand-written path.
struct OpenAPIGetAgingReportFacadeTests {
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

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.AgingReport.self,
            from: Self.agingReportJSON
        )
        let handwritten = try JSONDecoder().decode(
            AgingReportDTO.self,
            from: Self.agingReportJSON
        )

        let facade = OpenAPIGetAgingReportFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let report = try await facade.agingReport()
        #expect(report == handwritten)
        #expect(report.currency == "PLN")
        #expect(report.receivables.total == "150.00")
        #expect(report.receivables.buckets.count == 5)
        #expect(report.receivables.buckets[0].key == "not_due")
        #expect(report.receivables.buckets[4].amount == "50.00")
        #expect(report.payables.total == "25.00")
        #expect(report.payables.buckets[1].key == "1_30")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "capability.missing",
            detail: "No dashboard.read",
            traceID: "trace-aging-1"
        )
        let facade = OpenAPIGetAgingReportFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.agingReport()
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
            String(decoding: Self.agingReportJSON, as: UTF8.self)
                .replacingOccurrences(
                    of: "\"not_due\"",
                    with: "\"future_aging_bucket\""
                )
                .utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let generated = try decoder.decode(
            Components.Schemas.AgingReport.self,
            from: json
        )
        let report = try generated.asDomain()

        #expect(report.receivables.buckets[0].key == "future_aging_bucket")
        #expect(report.receivables.buckets[0].displayLabel == "future_aging_bucket")
        #expect(report.receivables.buckets[0].amount == "100.00")
    }

    @Test func programmaticEmptyBucketKeyFailsMapping() {
        let bucket = Components.Schemas.AgingBucket(
            key: .init(),
            amount: "100.00"
        )

        #expect(
            throws: OpenAPIMappingError.missingOpenEnumValue(
                schema: "AgingBucketKey"
            )
        ) {
            try bucket.asDomain()
        }
    }
}
