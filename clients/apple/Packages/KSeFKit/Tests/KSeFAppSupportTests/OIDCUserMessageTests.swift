import Foundation
import KSeFAPI
import KSeFAppSupport
import OpenAPIRuntime
import Testing

@Suite struct OIDCUserMessageTests {
    @Test func mapsCancelAndStateMismatch() {
        #expect(OIDCUserMessage.classify(OIDCFlowError.cancelled) == .cancelled)
        #expect(OIDCUserMessage.classify(OIDCFlowError.stateMismatch) == .invalidState)
        #expect(OIDCUserMessage.classify(OIDCFlowError.missingAuthorizationCode) == .missingAuthorizationCode)
        #expect(OIDCUserMessage.classify(OIDCFlowError.notConfigured) == .notConfigured)
        #expect(OIDCUserMessage.classify(OIDCFlowError.invalidServerURL) == .invalidServerURL)
        #expect(
            OIDCUserMessage.classify(OIDCFlowError.presentationUnavailable)
                == .presentationUnavailable
        )
    }

    @Test func mapsNetworkAndTokenExchange() {
        #expect(OIDCUserMessage.classify(URLError(.notConnectedToInternet)) == .network)
        #expect(OIDCUserMessage.classify(APIError.transport(URLError(.timedOut))) == .network)
        #expect(OIDCUserMessage.classify(APIError.invalidResponse) == .tokenExchange)
        let problem = ProblemDetails(
            type: "about:blank",
            title: "Bad Request",
            status: 400,
            code: "invalid_grant",
            detail: "token exchange failed"
        )
        #expect(OIDCUserMessage.classify(APIError.problem(problem)) == .tokenExchange)
    }

    @Test func mapsASWebAuthenticationNetworkFailures() {
        let ns = NSError(
            domain: "com.apple.AuthenticationServices.WebAuthenticationSession",
            code: 1,
            userInfo: nil
        )
        #expect(OIDCUserMessage.classify(ns) == .network)
    }

    @Test func localizationKeysAreStableEnglishSources() {
        #expect(OIDCUserMessage.cancelled.localizationKey == "Sign-in was cancelled.")
        #expect(
            OIDCUserMessage.network.localizationKey
                == "Could not reach the identity provider. Check your network and try again."
        )
        #expect(
            OIDCUserMessage.invalidState.localizationKey
                == "Sign-in could not be verified (invalid state). Try again."
        )
        #expect(
            OIDCUserMessage.tokenExchange.localizationKey
                == "Could not complete sign-in with the server. Try again."
        )
    }

    @Test func issuerDisplayHostSanitizesURLAndRejectsEmpty() {
        let fromHost = OIDCConfiguration(
            serverBaseURL: URL(string: "http://api.test")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            issuerDisplayHost: "  login.example.com  "
        )
        #expect(fromHost.issuerDisplayHost == "login.example.com")

        let fromIssuerURL = OIDCConfiguration(
            serverBaseURL: URL(string: "http://api.test")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            issuerDisplayHost: "https://login.example.com/realms/ksefolio"
        )
        #expect(fromIssuerURL.issuerDisplayHost == "login.example.com")

        let blank = OIDCConfiguration(
            serverBaseURL: URL(string: "http://api.test")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            issuerDisplayHost: "   "
        )
        #expect(blank.issuerDisplayHost == nil)
    }
}

@Suite struct EnrollmentUserMessageTests {
    @Test func mapsTransportAndRejectedTokens() {
        #expect(
            EnrollmentUserMessage.classify(URLError(.notConnectedToInternet))
                == .network
        )
        #expect(
            EnrollmentUserMessage.classify(APIError.transport(URLError(.timedOut)))
                == .network
        )
        let rejected = ProblemDetails(
            type: "about:blank",
            title: "Unauthorized",
            status: 401,
            code: "invalidEnrollmentToken"
        )
        #expect(
            EnrollmentUserMessage.classify(APIError.problem(rejected))
                == .invalidToken
        )
    }

    @Test func mapsSecureStorageAndUnexpectedServerResponses() {
        #expect(
            EnrollmentUserMessage.classify(SecureStoreError(status: errSecMissingEntitlement))
                == .secureStorage
        )
        #expect(
            EnrollmentUserMessage.classify(APIError.invalidResponse)
                == .server
        )
    }

    @Test func localizationKeysAreStableEnglishSources() {
        #expect(
            EnrollmentUserMessage.network.localizationKey
                == "Could not reach the server. Check the address and your network, then try again."
        )
        #expect(
            EnrollmentUserMessage.invalidToken.localizationKey
                == "The enrollment token was rejected. Check it and try again."
        )
        #expect(
            EnrollmentUserMessage.secureStorage.localizationKey
                == "Secure storage is unavailable. Install a signed build or contact your administrator."
        )
    }
}

@Suite struct SynchronizationUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "listSyncRuns",
            operationInput: "fixture",
            causeDescription: "fixture",
            underlyingError: underlyingError
        )
    }

    @Test func mapsTransportWithoutExposingNSErrorDetails() {
        let error = APIError.transport(URLError(.cannotConnectToHost))
        let message = SynchronizationUserMessage.classify(error)

        #expect(message == .network)
        #expect(
            message.localizationKey
                == "Could not reach the server. Check your connection and try again."
        )
        #expect(!message.localizationKey.contains("NSURLError"))
        #expect(!message.localizationKey.contains("transport("))
    }

    @Test func mapsServerAndUnknownFailuresToClosedMessages() {
        let problem = ProblemDetails(
            type: "about:blank",
            title: "Service unavailable",
            status: 503,
            code: "serviceUnavailable"
        )
        #expect(
            SynchronizationUserMessage.classify(APIError.problem(problem))
                == .server
        )
        #expect(
            SynchronizationUserMessage.classify(APIError.invalidResponse)
                == .server
        )
        #expect(
            SynchronizationUserMessage.classify(CocoaError(.fileReadUnknown))
                == .unknown
        )
    }

    @Test func mapsAuthorizationAndGeneratedDecodeFailuresWithoutLeakingDetails() {
        let forbidden = ProblemDetails(
            type: "about:blank",
            title: "Forbidden",
            status: 403,
            code: "capability.missing",
            detail: "internal capability detail"
        )
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "unexpected sync payload")
        )

        #expect(
            SynchronizationUserMessage.classify(APIError.problem(forbidden))
                == .forbidden
        )
        #expect(
            SynchronizationUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(
            SynchronizationUserMessage.forbidden.localizationKey
                == "You do not have permission to synchronize this organization."
        )
        #expect(
            SynchronizationUserMessage.invalidData.localizationKey
                == "The server returned synchronization data the app could not read. Try again."
        )
        #expect(!SynchronizationUserMessage.forbidden.localizationKey.contains("capability"))
        #expect(!SynchronizationUserMessage.invalidData.localizationKey.contains("payload"))
    }

    @Test func recognizesCancellationThroughGeneratedAndTransportWrappers() {
        #expect(SynchronizationUserMessage.isCancellation(CancellationError()))
        #expect(
            SynchronizationUserMessage.isCancellation(
                generatedClientError(underlyingError: CancellationError())
            )
        )
        #expect(
            SynchronizationUserMessage.isCancellation(
                APIError.transport(URLError(.cancelled))
            )
        )
        #expect(!SynchronizationUserMessage.isCancellation(URLError(.timedOut)))
    }
}
