import Foundation

/// Presents an authorization URL and resumes with the redirect callback.
///
/// Apps supply `ASWebAuthenticationSession` (see Shared `ASWebAuthPresenter`).
/// Tests inject `ClosureWebAuthPresenter`.
public protocol WebAuthPresenting: Sendable {
    func present(url: URL, callbackURLScheme: String) async throws -> URL
}

/// Deterministic presenter for unit tests.
public struct ClosureWebAuthPresenter: WebAuthPresenting {
    private let handler: @Sendable (URL, String) async throws -> URL

    public init(_ handler: @escaping @Sendable (URL, String) async throws -> URL) {
        self.handler = handler
    }

    public func present(url: URL, callbackURLScheme: String) async throws -> URL {
        try await handler(url, callbackURLScheme)
    }
}
