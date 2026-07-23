import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

@Suite
struct FinancialActionUserMessageTests {
    @Test
    func classifiesFinancialFailuresWithoutExposingRawDetails() {
        let cases: [(any Error, FinancialActionUserMessage)] = [
            (
                APIError.problem(ProblemDetails(
                    type: "about:blank",
                    title: "Unauthorized",
                    status: 401,
                    code: "notAuthenticated",
                    detail: "raw auth detail"
                )),
                .authentication
            ),
            (
                APIError.problem(ProblemDetails(
                    type: "about:blank",
                    title: "Forbidden",
                    status: 403,
                    code: "notAuthorized",
                    detail: "raw capability detail"
                )),
                .forbidden
            ),
            (
                APIError.problem(ProblemDetails(
                    type: "about:blank",
                    title: "Busy",
                    status: 429,
                    code: "rateLimited",
                    detail: "raw retry detail"
                )),
                .rateLimited
            ),
            (LocalAuthError.cancelled, .localAuthCancelled),
            (LocalAuthError.failed("biometric internals"), .localAuthFailed),
            (SessionError.notEnrolled, .notEnrolled),
            (SessionError.sessionRevoked, .sessionRevoked),
            (DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "raw")), .invalidData),
            (URLError(.cannotConnectToHost), .network),
            (CocoaError(.fileReadNoPermission), .fileAccess),
            (FixtureFinancialError.secret("raw internal failure"), .unknown),
        ]

        for (error, expected) in cases {
            #expect(FinancialActionUserMessage.classify(error) == expected)
            #expect(!FinancialActionUserMessage.classify(error).localizedString.contains("raw"))
            #expect(!FinancialActionUserMessage.classify(error).localizedString.contains("biometric"))
        }
    }

    @Test
    func recognizesCancellationThroughGeneratedAndTransportWrappers() {
        let generated = ClientError(
            operationID: "reverseSettlement",
            operationInput: "sensitive input",
            causeDescription: "cancelled",
            underlyingError: CancellationError()
        )
        let transport = APIError.transport(URLError(.cancelled))
        let pickerCancellation = NSError(
            domain: NSCocoaErrorDomain,
            code: NSUserCancelledError
        )

        #expect(FinancialActionUserMessage.isCancellation(generated))
        #expect(FinancialActionUserMessage.isCancellation(transport))
        #expect(FinancialActionUserMessage.isCancellation(pickerCancellation))
        #expect(FinancialActionUserMessage.isCancellation(LocalAuthError.cancelled))
        #expect(!FinancialActionUserMessage.isCancellation(URLError(.timedOut)))
    }

    @Test
    func exposesOnlyBoundedCatalogKeys() {
        let keys = Set([
            FinancialActionUserMessage.network.localizationKey,
            FinancialActionUserMessage.authentication.localizationKey,
            FinancialActionUserMessage.forbidden.localizationKey,
            FinancialActionUserMessage.invalidData.localizationKey,
            FinancialActionUserMessage.rateLimited.localizationKey,
            FinancialActionUserMessage.server.localizationKey,
            FinancialActionUserMessage.notEnrolled.localizationKey,
            FinancialActionUserMessage.sessionRevoked.localizationKey,
            FinancialActionUserMessage.localAuthCancelled.localizationKey,
            FinancialActionUserMessage.localAuthFailed.localizationKey,
            FinancialActionUserMessage.fileAccess.localizationKey,
            FinancialActionUserMessage.unknown.localizationKey,
        ])

        #expect(keys.count == 12)
        #expect(keys.allSatisfy { !$0.isEmpty })
    }
}

private enum FixtureFinancialError: Error {
    case secret(String)
}
