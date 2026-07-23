import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

private enum ReconciliationFixtureError: Error {
    case unexpected
}

@Suite struct ReconciliationUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "confirmReconciliationSuggestion",
            operationInput: "secret fixture input",
            causeDescription: "internal generated-client failure",
            underlyingError: underlyingError
        )
    }

    private func problem(
        status: Int,
        code: String,
        detail: String = "untrusted server detail with trace data"
    ) -> APIError {
        APIError.problem(
            ProblemDetails(
                type: "about:blank",
                title: "Fixture",
                status: status,
                code: code,
                detail: detail,
                traceID: "trace-secret"
            )
        )
    }

    @Test func classifiesReviewFailuresWithoutExposingTheirPayloads() {
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "secret response body")
        )

        #expect(
            ReconciliationUserMessage.classify(URLError(.notConnectedToInternet))
                == .network
        )
        #expect(
            ReconciliationUserMessage.classify(
                problem(status: 401, code: "notAuthenticated")
            ) == .authentication
        )
        #expect(
            ReconciliationUserMessage.classify(
                problem(status: 403, code: "notAuthorized")
            ) == .forbidden
        )
        #expect(
            ReconciliationUserMessage.classify(
                problem(status: 409, code: "RESOURCE_VERSION_CONFLICT")
            ) == .conflict
        )
        #expect(
            ReconciliationUserMessage.classify(problem(status: 422, code: "fxMismatch"))
                == .currencyMismatch
        )
        #expect(
            ReconciliationUserMessage.classify(problem(status: 429, code: "rateLimited"))
                == .rateLimited
        )
        #expect(
            ReconciliationUserMessage.classify(problem(status: 503, code: "serviceUnavailable"))
                == .server
        )
        #expect(ReconciliationUserMessage.classify(invalidData) == .invalidData)
        #expect(ReconciliationUserMessage.classify(LocalAuthError.cancelled) == .cancelled)
        #expect(
            ReconciliationUserMessage.classify(
                LocalAuthError.failed("Biometry lockout diagnostics")
            ) == .localAuthentication
        )
        #expect(
            ReconciliationUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(
            ReconciliationUserMessage.classify(ReconciliationFixtureError.unexpected)
                == .unknown
        )
    }

    @Test func classifiesPersistedMutationCodesWithoutRenderingTheCode() {
        #expect(ReconciliationUserMessage.classify(errorCode: "transport") == .network)
        #expect(
            ReconciliationUserMessage.classify(errorCode: "notAuthenticated")
                == .authentication
        )
        #expect(
            ReconciliationUserMessage.classify(errorCode: "notAuthorized")
                == .forbidden
        )
        #expect(
            ReconciliationUserMessage.classify(errorCode: "capability.missing")
                == .forbidden
        )
        #expect(ReconciliationUserMessage.classify(errorCode: "conflict:8") == .conflict)
        #expect(ReconciliationUserMessage.classify(errorCode: "fxMismatch") == .currencyMismatch)
        #expect(ReconciliationUserMessage.classify(errorCode: "rateLimited") == .rateLimited)
        #expect(ReconciliationUserMessage.classify(errorCode: "invalidData") == .invalidData)
        #expect(
            ReconciliationUserMessage.classify(errorCode: "unexpectedMutationFailure")
                == .unknown
        )
        #expect(
            ReconciliationUserMessage.classify(errorCode: "secret backend implementation code")
                == .unknown
        )
        #expect(ReconciliationUserMessage.classify(errorCode: nil) == .unknown)
    }

    @Test func durableMutationFallbackCodesNeverContainRawErrors() throws {
        let transport = APIError.transport(URLError(.timedOut))
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "secret mutation response")
        )

        #expect(
            try MutationSubmissionFailure.result(for: transport)
                == .failed(retryable: true, code: "transport")
        )
        #expect(
            try MutationSubmissionFailure.result(for: APIError.invalidResponse)
                == .failed(retryable: true, code: "invalidResponse")
        )
        #expect(
            try MutationSubmissionFailure.result(for: invalidData)
                == .failed(retryable: true, code: "invalidData")
        )
        #expect(
            try MutationSubmissionFailure.result(for: ReconciliationFixtureError.unexpected)
                == .failed(retryable: true, code: "unexpectedMutationFailure")
        )
    }

    @Test func mutationSubmissionPreservesSecureWipeControlFlow() {
        for code in ["sessionRevoked", "deviceRevoked", "organizationRemoved"] {
            let error = problem(status: 401, code: code)
            do {
                _ = try MutationSubmissionFailure.result(for: error)
                Issue.record("expected \(code) to be rethrown")
            } catch let APIError.problem(problem) {
                #expect(problem.code == code)
            } catch {
                Issue.record("unexpected error \(error)")
            }
        }

        #expect(throws: SessionError.sessionRevoked) {
            _ = try MutationSubmissionFailure.result(for: SessionError.sessionRevoked)
        }
    }

    @Test func mutationSubmissionKeepsConflictAndRetrySemantics() throws {
        #expect(
            try MutationSubmissionFailure.result(
                for: problem(status: 409, code: "RESOURCE_VERSION_CONFLICT")
            ) == .conflict(serverVersion: nil)
        )
        #expect(
            try MutationSubmissionFailure.result(
                for: problem(status: 403, code: "notAuthorized")
            ) == .failed(retryable: false, code: "notAuthorized")
        )
        #expect(
            try MutationSubmissionFailure.result(
                for: problem(status: 429, code: "rateLimited")
            ) == .failed(retryable: true, code: "rateLimited")
        )
        #expect(
            try MutationSubmissionFailure.result(
                for: problem(status: 503, code: "serviceUnavailable")
            ) == .failed(retryable: true, code: "serviceUnavailable")
        )
    }

    @Test func exposesOnlyBoundedCatalogKeys() {
        let messages: [ReconciliationUserMessage] = [
            .network,
            .authentication,
            .forbidden,
            .conflict,
            .currencyMismatch,
            .rateLimited,
            .invalidData,
            .server,
            .cancelled,
            .localAuthentication,
            .unknown,
        ]

        for message in messages {
            #expect(!message.localizationKey.contains("trace-secret"))
            #expect(!message.localizationKey.contains("untrusted"))
            #expect(!message.localizationKey.contains("capability.missing"))
            #expect(!message.localizationKey.contains("secret backend"))
        }

        #expect(
            ReconciliationUserMessage.network.localizationKey
                == "Could not reach the server. Check your connection and try again."
        )
        #expect(
            ReconciliationUserMessage.conflict.localizationKey
                == "This suggestion changed on the server. Refresh and review again."
        )
        #expect(
            ReconciliationUserMessage.currencyMismatch.localizationKey
                == "Currency mismatch — confirm blocked (no FX conversion)."
        )
        #expect(
            ReconciliationUserMessage.unknown.localizationKey
                == "Review failed. Try again."
        )
    }
}
