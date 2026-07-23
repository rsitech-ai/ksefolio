import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated reconcileObjectStore output → same DTO as hand-written path.
///
/// No get-by-id for reconciliation suggestions; financial recon GETs already
/// façaded. Next remaining report-only reconcile op (`organization.manage`).
struct OpenAPIReconcileObjectStoreFacadeTests {
    private static let reportJSON = Data(
        """
        {
          "orphans": 2,
          "missing": 1,
          "storeObjects": 40,
          "referencedObjects": 38
        }
        """.utf8
    )

    @Test func objectStoreReconcileReportGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ObjectStoreReconcileReport.self,
            from: Self.reportJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ObjectStoreReconcileReportDTO.self,
            from: Self.reportJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.orphans == 2)
        #expect(mapped.missing == 1)
        #expect(mapped.storeObjects == 40)
        #expect(mapped.referencedObjects == 38)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ObjectStoreReconcileReport.self,
            from: Self.reportJSON
        )
        let handwritten = try JSONDecoder().decode(
            ObjectStoreReconcileReportDTO.self,
            from: Self.reportJSON
        )

        let facade = OpenAPIReconcileObjectStoreFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let report = try await facade.reconcileObjectStore()
        #expect(report == handwritten)
    }

    @Test func facadeMapsForbiddenOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No organization.manage",
            traceID: "trace-osr-403"
        )
        let facade = OpenAPIReconcileObjectStoreFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.reconcileObjectStore()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "No organization.manage")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.unauthorized",
            detail: "Missing bearer",
            traceID: "trace-osr-1"
        )
        let facade = OpenAPIReconcileObjectStoreFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.reconcileObjectStore()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
