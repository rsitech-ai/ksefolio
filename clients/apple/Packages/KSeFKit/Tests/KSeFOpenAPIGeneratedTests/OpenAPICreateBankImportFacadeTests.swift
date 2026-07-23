import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: ninth mutating write — createBankImport (bank statement
/// upload / importBankStatement path) body + idempotency + accepted /
/// problem.
///
/// Closest remaining financial-recon write after classifyBankTransaction.
/// Hand-written `KSeFAPIClient.createBankImport` stays shipping default;
/// apps unlinked. Write path extended, not cutover.
struct OpenAPICreateBankImportFacadeTests {
    private static let importJSON = Data(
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

    @Test func facadeStubMapsBodyHeadersAndAcceptedResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankImport.self,
            from: Self.importJSON
        )
        let handwritten = try JSONDecoder().decode(
            BankImportDTO.self,
            from: Self.importJSON
        )
        let key = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!

        let facade = OpenAPICreateBankImportFacade { input in
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.formatHint == "camt.053")
            #expect(body.contentBase64 == "QUJD")
            #expect(body.profileId == nil)
            #expect(body.csvProfileJson == nil)
            return .accepted(.init(body: .json(generated)))
        }

        let imported = try await facade.createBankImport(
            BankImportCreateDTO(formatHint: "camt.053", contentBase64: "QUJD"),
            idempotencyKey: key
        )
        #expect(imported == handwritten)
        #expect(imported.id == "imp-1")
        #expect(imported.status == "committed")
        #expect(imported.resourceVersion == "1")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "bank.import_denied",
            detail: "Missing bank.import",
            traceID: "trace-bank-import-1"
        )
        let facade = OpenAPICreateBankImportFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.createBankImport(
                BankImportCreateDTO(formatHint: "mt940", contentBase64: "QUJD")
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
