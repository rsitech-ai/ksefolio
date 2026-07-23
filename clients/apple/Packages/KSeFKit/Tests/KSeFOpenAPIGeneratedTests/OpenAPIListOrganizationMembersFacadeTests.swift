import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listOrganizationMembers output → same DTO as hand-written path.
struct OpenAPIListOrganizationMembersFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let organizationMembersJSON = Data(
        """
        {
          "members": [
            {
              "userID": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "email": "owner@example.com",
              "displayName": "Owner",
              "role": "owner",
              "createdAt": "2026-07-01T10:00:00Z"
            },
            {
              "userID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "email": "acct@example.com",
              "displayName": "Accountant",
              "role": "accountant",
              "createdAt": "2026-07-02T10:00:00Z"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.OrganizationMemberList.self,
            from: Self.organizationMembersJSON
        )
        let handwritten = try JSONDecoder().decode(
            OrganizationMemberListDTO.self,
            from: Self.organizationMembersJSON
        )

        let facade = OpenAPIListOrganizationMembersFacade { input in
            #expect(input.path.organizationID == "org-members-1")
            return .ok(.init(body: .json(generated)))
        }

        let list = try await facade.listOrganizationMembers(
            organizationID: "org-members-1"
        )
        #expect(list == handwritten)
        #expect(list.members.count == 2)
        #expect(list.members[0].role == "owner")
        #expect(list.members[1].createdAt == "2026-07-02T10:00:00Z")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-members-1"
        )
        let facade = OpenAPIListOrganizationMembersFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listOrganizationMembers(organizationID: "org-1")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
