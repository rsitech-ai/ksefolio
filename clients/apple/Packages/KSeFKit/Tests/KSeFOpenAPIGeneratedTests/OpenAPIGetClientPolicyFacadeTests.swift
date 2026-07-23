import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getClientPolicy output → same DTO as hand-written path.
struct OpenAPIGetClientPolicyFacadeTests {
    private static let clientPolicyJSON = Data(
        """
        {
          "aiPolicy": "onDeviceOnly",
          "spotlightIndexingAllowed": false,
          "cacheRetentionDays": 30,
          "notificationPreviewAllowed": true,
          "requireLocalAuthForSensitiveActions": true
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ClientPolicy.self,
            from: Self.clientPolicyJSON
        )
        let handwritten = try JSONDecoder().decode(
            ClientPolicyDTO.self,
            from: Self.clientPolicyJSON
        )

        let facade = OpenAPIGetClientPolicyFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let policy = try await facade.clientPolicy()
        #expect(policy == handwritten)
        #expect(policy.aiPolicy == "onDeviceOnly")
        #expect(policy.cacheRetentionDays == 30)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-policy-1"
        )
        let facade = OpenAPIGetClientPolicyFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.clientPolicy()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
