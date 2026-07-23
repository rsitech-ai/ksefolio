import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: eleventh mutating write — updateClientPolicy (org client
/// policy PATCH) body + closed aiPolicy + ok / forbidden / problem.
///
/// Sibling of getClientPolicy on the generated path. Hand-written
/// `KSeFAPIClient.updateClientPolicy` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPIUpdateClientPolicyFacadeTests {
    private static let policyJSON = Data(
        """
        {
          "aiPolicy": "aiDisabled",
          "spotlightIndexingAllowed": true,
          "cacheRetentionDays": 30,
          "notificationPreviewAllowed": false,
          "requireLocalAuthForSensitiveActions": true
        }
        """.utf8
    )

    @Test func facadeStubMapsBodyAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ClientPolicy.self,
            from: Self.policyJSON
        )
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: Self.policyJSON
        )

        let facade = OpenAPIUpdateClientPolicyFacade { input in
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.aiPolicy == .aiDisabled)
            #expect(body.cacheRetentionDays == 30)
            #expect(body.spotlightIndexingAllowed == true)
            #expect(body.notificationPreviewAllowed == false)
            #expect(body.requireLocalAuthForSensitiveActions == true)
            return .ok(.init(body: .json(generated)))
        }

        let patched = try await facade.updateClientPolicy(
            ClientPolicyUpdateDTO(
                aiPolicy: "aiDisabled",
                spotlightIndexingAllowed: true,
                cacheRetentionDays: 30,
                notificationPreviewAllowed: false,
                requireLocalAuthForSensitiveActions: true
            )
        )
        #expect(patched == handwritten)
        #expect(patched.aiPolicy == "aiDisabled")
        #expect(patched.cacheRetentionDays == 30)
    }

    @Test func facadeRejectsUnsupportedAiPolicy() async throws {
        let facade = OpenAPIUpdateClientPolicyFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedClientPolicyAiPolicy("cloudAI")) {
            _ = try await facade.updateClientPolicy(
                ClientPolicyUpdateDTO(aiPolicy: "cloudAI")
            )
        }
    }

    @Test func facadeMapsForbiddenToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "client_policy.manage_denied",
            detail: "Missing client_policy.manage",
            traceID: "trace-policy-forbidden"
        )
        let facade = OpenAPIUpdateClientPolicyFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.updateClientPolicy(
                ClientPolicyUpdateDTO(cacheRetentionDays: 14)
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.code == "client_policy.manage_denied")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-policy-update-1"
        )
        let facade = OpenAPIUpdateClientPolicyFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.updateClientPolicy(
                ClientPolicyUpdateDTO(cacheRetentionDays: 7)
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
