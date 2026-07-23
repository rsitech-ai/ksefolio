import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

private enum ContentFixtureError: Error {
    case unexpected
}

@Suite
struct ContentUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "getInvoice",
            operationInput: "private content request",
            causeDescription: "private generated-client diagnostics",
            underlyingError: underlyingError
        )
    }

    private func problem(status: Int, code: String) -> APIError {
        APIError.problem(
            ProblemDetails(
                type: "about:blank",
                title: "Fixture",
                status: status,
                code: code,
                detail: "untrusted taxpayer or database detail",
                traceID: "private-trace-id"
            )
        )
    }

    @Test
    func classifiesContentFailuresWithoutUsingRawDetails() {
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "private payload")
        )

        #expect(ContentUserMessage.classify(URLError(.timedOut)) == .network)
        #expect(
            ContentUserMessage.classify(problem(status: 401, code: "notAuthenticated"))
                == .authentication
        )
        #expect(
            ContentUserMessage.classify(problem(status: 403, code: "notAuthorized"))
                == .forbidden
        )
        #expect(
            ContentUserMessage.classify(problem(status: 404, code: "notFound"))
                == .notFound
        )
        #expect(
            ContentUserMessage.classify(problem(status: 429, code: "rateLimited"))
                == .rateLimited
        )
        #expect(
            ContentUserMessage.classify(problem(status: 503, code: "serviceUnavailable"))
                == .server
        )
        #expect(ContentUserMessage.classify(APIError.invalidResponse) == .server)
        #expect(ContentUserMessage.classify(invalidData) == .invalidData)
        #expect(
            ContentUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(ContentUserMessage.classify(SessionError.notEnrolled) == .notEnrolled)
        #expect(ContentUserMessage.classify(SessionError.sessionRevoked) == .sessionRevoked)
        #expect(
            ContentUserMessage.classify(ContentFixtureError.unexpected)
                == .unknown
        )
    }

    @Test
    func exposesOnlyBoundedRecoveryCopy() {
        let messages: [ContentUserMessage] = [
            .network,
            .authentication,
            .forbidden,
            .invalidData,
            .notFound,
            .rateLimited,
            .server,
            .notEnrolled,
            .sessionRevoked,
            .unknown,
        ]

        for message in messages {
            #expect(!message.localizationKey.contains("private"))
            #expect(!message.localizationKey.contains("database"))
            #expect(!message.localizationKey.contains("taxpayer"))
            #expect(!message.localizationKey.contains("notAuthorized"))
            #expect(!message.localizationKey.contains("trace"))
        }
    }

    @Test
    func recognizesCancellationThroughTransportAndGeneratedClientWrappers() {
        #expect(ContentUserMessage.isCancellation(CancellationError()))
        #expect(
            ContentUserMessage.isCancellation(
                APIError.transport(URLError(.cancelled))
            )
        )
        #expect(
            ContentUserMessage.isCancellation(
                generatedClientError(
                    underlyingError: APIError.transport(URLError(.cancelled))
                )
            )
        )
        #expect(
            !ContentUserMessage.isCancellation(
                APIError.transport(URLError(.timedOut))
            )
        )
    }
}
