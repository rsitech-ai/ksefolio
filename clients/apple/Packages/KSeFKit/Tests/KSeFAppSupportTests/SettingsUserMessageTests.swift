import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

private enum SettingsFixtureError: Error {
    case unexpected
}

@Suite
struct SettingsUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "getClientPolicy",
            operationInput: "private settings request",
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
                detail: "untrusted settings or database detail",
                traceID: "private-trace-id"
            )
        )
    }

    @Test
    func classifiesSettingsFailuresWithoutUsingRawDetails() {
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "private payload")
        )

        #expect(SettingsUserMessage.classify(URLError(.timedOut)) == .network)
        #expect(
            SettingsUserMessage.classify(problem(status: 401, code: "notAuthenticated"))
                == .authentication
        )
        #expect(
            SettingsUserMessage.classify(problem(status: 403, code: "notAuthorized"))
                == .forbidden
        )
        #expect(
            SettingsUserMessage.classify(problem(status: 404, code: "notFound"))
                == .notFound
        )
        #expect(
            SettingsUserMessage.classify(problem(status: 429, code: "rateLimited"))
                == .rateLimited
        )
        #expect(
            SettingsUserMessage.classify(problem(status: 503, code: "serviceUnavailable"))
                == .server
        )
        #expect(SettingsUserMessage.classify(APIError.invalidResponse) == .server)
        #expect(SettingsUserMessage.classify(invalidData) == .invalidData)
        #expect(
            SettingsUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(SettingsUserMessage.classify(SessionError.notEnrolled) == .notEnrolled)
        #expect(SettingsUserMessage.classify(SessionError.sessionRevoked) == .sessionRevoked)
        #expect(SettingsUserMessage.classify(LocalAuthError.cancelled) == .localAuthCancelled)
        #expect(
            SettingsUserMessage.classify(LocalAuthError.failed("private biometric detail"))
                == .localAuthFailed
        )
        #expect(
            SettingsUserMessage.classify(SettingsFixtureError.unexpected)
                == .unknown
        )
    }

    @Test
    func exposesOnlyBoundedRecoveryCopy() {
        let messages: [SettingsUserMessage] = [
            .network,
            .authentication,
            .forbidden,
            .invalidData,
            .notFound,
            .rateLimited,
            .server,
            .notEnrolled,
            .sessionRevoked,
            .localAuthCancelled,
            .localAuthFailed,
            .unknown,
        ]

        for message in messages {
            #expect(!message.localizationKey.contains("private"))
            #expect(!message.localizationKey.contains("database"))
            #expect(!message.localizationKey.contains("notAuthorized"))
            #expect(!message.localizationKey.contains("trace"))
        }
    }

    @Test
    func recognizesCancellationThroughTransportAndGeneratedClientWrappers() {
        #expect(SettingsUserMessage.isCancellation(CancellationError()))
        #expect(
            SettingsUserMessage.isCancellation(
                APIError.transport(URLError(.cancelled))
            )
        )
        #expect(
            SettingsUserMessage.isCancellation(
                generatedClientError(
                    underlyingError: APIError.transport(URLError(.cancelled))
                )
            )
        )
        #expect(
            !SettingsUserMessage.isCancellation(
                APIError.transport(URLError(.timedOut))
            )
        )
    }
}
