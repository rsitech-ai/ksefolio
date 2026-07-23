import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: thirteenth mutating write — createDeletionRequest (account
/// deletion / wipe; legal hold on org financial records) body + accepted /
/// problem.
///
/// Sibling of createOrganizationExport on the privacy write path.
/// Hand-written `KSeFAPIClient.createDeletionRequest` stays shipping
/// default; apps unlinked. Write path extended, not cutover.
struct OpenAPICreateDeletionRequestFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let deletionJSON = Data(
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

    @Test func facadeStubMapsBodyAndAcceptedResponse() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.DeletionRequest.self,
            from: Self.deletionJSON
        )
        let handwritten = try JSONDecoder().decode(
            DeletionRequestDTO.self,
            from: Self.deletionJSON
        )

        let facade = OpenAPICreateDeletionRequestFacade { input in
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.acknowledgeLegalHold == true)
            return .accepted(.init(body: .json(generated)))
        }

        let request = try await facade.createDeletionRequest(
            DeletionRequestCreateDTO(acknowledgeLegalHold: true)
        )
        #expect(request == handwritten)
        #expect(request.status == "recorded")
        #expect(request.sessionsCleared == 2)
        #expect(request.operatorProcess == "self_host_operator_review")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-deletion-create-1"
        )
        let facade = OpenAPICreateDeletionRequestFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.createDeletionRequest(
                DeletionRequestCreateDTO(acknowledgeLegalHold: true)
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
