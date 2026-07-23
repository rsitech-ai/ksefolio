import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

private enum DashboardFixtureError: Error {
    case unexpected
}

@Suite struct DashboardUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "getDashboard",
            operationInput: "fixture",
            causeDescription: "fixture",
            underlyingError: underlyingError
        )
    }

    @Test func mapsNetworkAuthorizationServerAndDecodeFailures() {
        let forbidden = ProblemDetails(
            type: "about:blank",
            title: "Forbidden",
            status: 403,
            code: "capability.missing"
        )
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "fixture")
        )

        #expect(DashboardUserMessage.classify(URLError(.notConnectedToInternet)) == .network)
        #expect(DashboardUserMessage.classify(APIError.problem(forbidden)) == .forbidden)
        #expect(DashboardUserMessage.classify(APIError.invalidResponse) == .server)
        #expect(DashboardUserMessage.classify(invalidData) == .invalidData)
        #expect(
            DashboardUserMessage.classify(
                generatedClientError(underlyingError: URLError(.timedOut))
            ) == .network
        )
        #expect(
            DashboardUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(DashboardUserMessage.classify(DashboardFixtureError.unexpected) == .unknown)
    }

    @Test func exposesOnlyBoundedCatalogKeys() {
        #expect(
            DashboardUserMessage.network.localizationKey
                == "Could not reach the server. Check your connection and try again."
        )
        #expect(
            DashboardUserMessage.forbidden.localizationKey
                == "You do not have permission to view Overview."
        )
        #expect(
            DashboardUserMessage.invalidData.localizationKey
                == "The server returned Overview data the app could not read. Try again."
        )
        #expect(
            DashboardUserMessage.server.localizationKey
                == "The server could not load Overview. Try again."
        )
        #expect(
            DashboardUserMessage.unknown.localizationKey
                == "Overview could not be loaded. Try again."
        )
    }
}
