import Foundation
import KSeFAPI
import Security

public enum SessionError: Error, Equatable {
    /// No refresh token is stored; the user must enroll or sign in first.
    case notEnrolled
    /// The server revoked this session family; local state was cleared.
    case sessionRevoked
}

/// Owns the auth session for one server: access token in memory, refresh
/// token in the secure store, rotation on every refresh.
///
/// Conforms to `AuthTokenProviding`, so the same instance backs the
/// authenticated `KSeFAPIClient` while using a private unauthenticated client
/// for the token endpoint itself.
public actor SessionController: AuthTokenProviding {
    public static let refreshTokenAccount = "refresh-token"

    private let store: any SecureStore
    private let authClient: KSeFAPIClient

    private var accessToken: String?
    private var accessTokenExpiry: Date?
    /// Memory copy of the stored refresh token; source of truth once loaded.
    private var refreshToken: String?
    private var refreshTask: Task<String, any Error>?

    /// Refresh this early before the server-side expiry to absorb clock skew
    /// and in-flight latency.
    private let expiryLeeway: TimeInterval = 30

    public init(baseURL: URL, store: any SecureStore, session: URLSession = .shared) {
        self.store = store
        self.authClient = KSeFAPIClient(
            configuration: APIClientConfiguration(
                baseURL: baseURL,
                tokenProvider: NoTokenProvider()
            ),
            session: session
        )
    }

    /// True when a refresh token is available, i.e. a session exists.
    public var isEnrolled: Bool {
        get throws {
            if refreshToken != nil { return true }
            return try store.load(account: Self.refreshTokenAccount) != nil
        }
    }

    // MARK: - AuthTokenProviding

    public func validAccessToken() async throws -> String {
        if let accessToken,
           let accessTokenExpiry,
           accessTokenExpiry.timeIntervalSinceNow > expiryLeeway
        {
            return accessToken
        }
        return try await coalescedRefresh()
    }

    /// Forces one rotation now, regardless of access-token freshness.
    @discardableResult
    public func refreshNow() async throws -> String {
        try await coalescedRefresh()
    }

    // MARK: - Lifecycle

    public func enroll(enrollmentToken: String, platform: String) async throws {
        let tokens = try await authClient.authToken(
            enrollmentToken: enrollmentToken,
            platform: platform
        )
        try adopt(tokens)
    }

    /// Authorization Code + PKCE via the backend OIDC facade (design §17).
    public func signInWithOIDC(
        configuration: OIDCConfiguration,
        platform: String,
        presenter: any WebAuthPresenting
    ) async throws {
        guard configuration.isEnabled else { throw OIDCFlowError.notConfigured }
        let pkce = try PKCEPair.generate()
        let state = try randomURLSafe(byteCount: 16)
        let nonce = try randomURLSafe(byteCount: 16)
        let authorizeURL = try configuration.authorizeURL(
            pkce: pkce,
            state: state,
            nonce: nonce,
            platform: platform
        )
        let scheme = configuration.redirectURI.scheme ?? "ksef"
        let callback = try await presenter.present(
            url: authorizeURL,
            callbackURLScheme: scheme
        )
        let code = try extractCode(from: callback, expectedState: state)
        let tokens = try await authClient.authToken(
            authorizationCode: code,
            codeVerifier: pkce.verifier,
            redirectURI: configuration.redirectURI.absoluteString,
            platform: platform
        )
        try adopt(tokens)
    }

    public func signOut() throws {
        accessToken = nil
        accessTokenExpiry = nil
        refreshToken = nil
        refreshTask?.cancel()
        refreshTask = nil
        try store.delete(account: Self.refreshTokenAccount)
    }

    // MARK: - Refresh

    /// Coalesces concurrent callers onto one in-flight refresh: with rotating
    /// tokens, two parallel refreshes would trip the server's reuse detection
    /// and revoke the whole family.
    private func coalescedRefresh() async throws -> String {
        if let refreshTask {
            return try await refreshTask.value
        }
        let task = Task { try await self.performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        guard let current = try currentRefreshToken() else {
            throw SessionError.notEnrolled
        }
        do {
            let tokens = try await authClient.authToken(refreshToken: current)
            try adopt(tokens)
            return tokens.accessToken
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            // sessionRevoked / deviceRevoked / organizationRemoved — caller
            // must destroy the encrypted cache (design §17 / §29).
            try? signOut()
            throw SessionError.sessionRevoked
        }
    }

    private func currentRefreshToken() throws -> String? {
        if let refreshToken { return refreshToken }
        guard let data = try store.load(account: Self.refreshTokenAccount) else {
            return nil
        }
        let loaded = String(decoding: data, as: UTF8.self)
        refreshToken = loaded
        return loaded
    }

    /// Persists the rotated refresh token before the new access token becomes
    /// visible to callers. Memory is updated first, so even if the keychain
    /// write throws, later refreshes use the rotated token (the session
    /// degrades to "lost on quit", never to a dead session now).
    private func adopt(_ tokens: TokenResponseDTO) throws {
        refreshToken = tokens.refreshToken
        try store.save(Data(tokens.refreshToken.utf8), account: Self.refreshTokenAccount)
        accessToken = tokens.accessToken
        accessTokenExpiry = Date(timeIntervalSinceNow: TimeInterval(tokens.expiresIn))
    }

    private func extractCode(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = items.first(where: { $0.name == "state" })?.value
        guard state == expectedState else { throw OIDCFlowError.stateMismatch }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw OIDCFlowError.missingAuthorizationCode
        }
        return code
    }

    private func randomURLSafe(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw PKCEError.entropyUnavailable(status) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Token endpoints are unauthenticated; the auth client must never ask for a
/// bearer token.
private struct NoTokenProvider: AuthTokenProviding {
    func validAccessToken() async throws -> String {
        throw SessionError.notEnrolled
    }
}
