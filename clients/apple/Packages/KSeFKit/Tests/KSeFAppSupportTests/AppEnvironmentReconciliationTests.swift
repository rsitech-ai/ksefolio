import Foundation
import Testing

import KSeFDomain
@testable import KSeFAppSupport

private actor SuspendedReviewAuthenticator: LocalAuthenticating {
    private var continuations: [CheckedContinuation<LocalAuthResult, Never>] = []
    private(set) var callCount = 0

    func authenticate(reason _: String) async -> LocalAuthResult {
        callCount += 1
        return await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func waitUntilCalled() async {
        while callCount == 0 {
            await Task.yield()
        }
    }

    func resumeAll(with result: LocalAuthResult) {
        let pending = continuations
        continuations = []
        for continuation in pending {
            continuation.resume(returning: result)
        }
    }
}

@Suite(.serialized) struct AppEnvironmentReconciliationTests {
    @MainActor
    @Test func reservesSuggestionBeforeLocalAuthenticationCanSuspend() async {
        let defaultsKey = LocalAuthPreference.skipDefaultsKey
        let previous = UserDefaults.standard.object(forKey: defaultsKey)
        UserDefaults.standard.set(false, forKey: defaultsKey)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }

        let authenticator = SuspendedReviewAuthenticator()
        let environment = AppEnvironment(
            secureStore: InMemorySecureStore(),
            localAuth: LocalAuthGate(authenticator: authenticator)
        )
        let suggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-concurrent"),
            bankTransactionID: BankTransactionID(rawValue: "bank-1"),
            invoiceID: InvoiceID(rawValue: "invoice-1"),
            confidence: 90,
            engineVersion: "v1",
            resourceVersion: "1"
        )

        let first = Task { await environment.confirmSuggestion(suggestion) }
        await authenticator.waitUntilCalled()
        #expect(environment.submittingSuggestionIDs == [suggestion.id])

        let second = Task { await environment.rejectSuggestion(suggestion) }
        await Task.yield()
        await Task.yield()

        #expect(await authenticator.callCount == 1)
        #expect(environment.submittingSuggestionIDs == [suggestion.id])

        await authenticator.resumeAll(with: .cancelled)
        await first.value
        await second.value

        #expect(environment.submittingSuggestionIDs.isEmpty)
        #expect(
            environment.reviewErrorMessage
                == ReconciliationUserMessage.cancelled.localizedString
        )
    }
}
