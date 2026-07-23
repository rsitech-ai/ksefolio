import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getClientBootstrap output → same DTO as hand-written path.
struct OpenAPIGetClientBootstrapFacadeTests {
    private static let bootstrapJSON = Data(
        """
        {
          "changeCursor": "cur-42",
          "organizations": [
            {"id": "org-1", "name": "Testowa Firma Sp. z o.o.", "nip": "5260250274"},
            {"id": "org-2", "name": "Druga Organizacja", "nip": "5250000000"}
          ],
          "capabilities": ["invoice.read", "settlement.create"],
          "policy": {
            "aiPolicy": "onDeviceOnly",
            "spotlightIndexingAllowed": false,
            "cacheRetentionDays": 30,
            "notificationPreviewAllowed": true,
            "requireLocalAuthForSensitiveActions": true
          },
          "server": {
            "version": "1.4.0",
            "minimumClientVersion": "1.0.0",
            "openAPIHash": "sha256:abc"
          },
          "invoices": [
            {
              "id": "inv-1",
              "organizationID": "org-1",
              "direction": "receivable",
              "counterpartyName": "Beta Handel SA",
              "invoiceNumber": "FV/2026/001",
              "issueDate": "2026-06-15",
              "dueDate": "2026-07-15",
              "grossAmount": {"amount": "1230.00", "currency": "PLN"},
              "openAmount": {"amount": "1230.00", "currency": "PLN"},
              "paymentState": "unpaid",
              "resourceVersion": "v1"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Bootstrap.self,
            from: Self.bootstrapJSON
        )
        let handwritten = try JSONDecoder().decode(
            BootstrapDTO.self,
            from: Self.bootstrapJSON
        )

        let facade = OpenAPIGetClientBootstrapFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let bootstrap = try await facade.bootstrap()
        #expect(bootstrap == handwritten)
        #expect(bootstrap.organizations.count == 2)
        #expect(bootstrap.organizations[0].id == "org-1")
        #expect(bootstrap.capabilities.contains("invoice.read"))
        #expect(bootstrap.server.openAPIHash == "sha256:abc")
        #expect(bootstrap.invoices?.count == 1)
        #expect(bootstrap.invoices?.first?.invoiceNumber == "FV/2026/001")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-bootstrap-1"
        )
        let facade = OpenAPIGetClientBootstrapFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.bootstrap()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
