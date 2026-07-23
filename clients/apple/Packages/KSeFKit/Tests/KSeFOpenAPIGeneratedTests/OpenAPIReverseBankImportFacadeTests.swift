import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: tenth mutating write — reverseBankImport (append-only
/// bank-import reverse) path + optional reason + idempotency + ok /
/// conflict / problem.
///
/// Sibling of createBankImport on the generated path. Hand-written
/// `KSeFAPIClient.reverseBankImport` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPIReverseBankImportFacadeTests {
    private static let importJSON = Data(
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

    @Test func facadeStubMapsPathBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankImport.self,
            from: Self.importJSON
        )
        let handwritten = try JSONDecoder().decode(
            BankImportDTO.self,
            from: Self.importJSON
        )
        let key = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!

        let facade = OpenAPIReverseBankImportFacade { input in
            #expect(input.path.importID == "imp-1")
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.reason == "recalled")
            return .ok(.init(body: .json(generated)))
        }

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

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "Conflict",
            status: 409,
            code: "bank.import_not_reversible",
            detail: "Import is not in a reversible committed state",
            traceID: "trace-rev-import-conflict"
        )
        let facade = OpenAPIReverseBankImportFacade { _ in
            .conflict(.init(body: .json(problem)))
        }

        do {
            _ = try await facade.reverseBankImport(id: "imp-stale", reason: "undo")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 409)
            #expect(details.code == "bank.import_not_reversible")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "bank.import_reverse_denied",
            detail: "Missing bank.import.reverse",
            traceID: "trace-rev-import-1"
        )
        let facade = OpenAPIReverseBankImportFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.reverseBankImport(id: "imp-1")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
