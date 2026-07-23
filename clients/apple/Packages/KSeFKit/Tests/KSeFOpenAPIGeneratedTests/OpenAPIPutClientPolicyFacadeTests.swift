import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: twentieth mutating write — putClientPolicy (org client
/// policy PUT full-replace) body + closed aiPolicy + ok / forbidden / problem.
///
/// Sibling of updateClientPolicy on the generated path. Hand-written
/// `KSeFAPIClient.putClientPolicy` stays shipping default; apps unlinked.
/// Write path extended, not cutover. Last safe mutating write (credential /
/// auth / KSeF connection manage held out).
struct OpenAPIPutClientPolicyFacadeTests {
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

        let facade = OpenAPIPutClientPolicyFacade { input in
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

        let replaced = try await facade.putClientPolicy(
            ClientPolicyUpdateDTO(
                aiPolicy: "aiDisabled",
                spotlightIndexingAllowed: true,
                cacheRetentionDays: 30,
                notificationPreviewAllowed: false,
                requireLocalAuthForSensitiveActions: true
            )
        )
        #expect(replaced == handwritten)
        #expect(replaced.aiPolicy == "aiDisabled")
        #expect(replaced.cacheRetentionDays == 30)
    }

    @Test func facadeRejectsUnsupportedAiPolicy() async throws {
        let facade = OpenAPIPutClientPolicyFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedClientPolicyAiPolicy("cloudAI")) {
            _ = try await facade.putClientPolicy(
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
            traceID: "trace-policy-put-forbidden"
        )
        let facade = OpenAPIPutClientPolicyFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.putClientPolicy(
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
            traceID: "trace-policy-put-1"
        )
        let facade = OpenAPIPutClientPolicyFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.putClientPolicy(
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
