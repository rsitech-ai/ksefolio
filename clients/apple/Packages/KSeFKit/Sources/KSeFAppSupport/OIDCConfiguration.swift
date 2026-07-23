import Foundation

/// Deployment settings for the backend OIDC facade (not the upstream IdP).
public struct OIDCConfiguration: Sendable, Equatable {
    /// Backend API base URL (e.g. `https://api.example.com`).
    public var serverBaseURL: URL
    /// Native redirect URI registered on the server allowlist.
    public var redirectURI: URL
    /// When false, the UI should hide the OIDC sign-in path.
    public var isEnabled: Bool
    /// Optional IdP host for UI only (never a secret). e.g. `login.example.com`.
    public var issuerDisplayHost: String?

    public init(
        serverBaseURL: URL,
        redirectURI: URL,
        isEnabled: Bool = true,
        issuerDisplayHost: String? = nil
    ) {
        self.serverBaseURL = serverBaseURL
        self.redirectURI = redirectURI
        self.isEnabled = isEnabled
        self.issuerDisplayHost = Self.sanitizedHost(issuerDisplayHost)
    }

    /// Reads optional Info.plist / process environment for community builds.
    ///
    /// - `KSEFOLIO_OIDC_ENABLED` or Info.plist `KSeFolioOIDCEnabled` — enables OIDC UI
    /// - `KSEFOLIO_OIDC_REDIRECT_URI` — defaults to `ksef://auth/callback`
    /// - `KSEFOLIO_OIDC_ISSUER_HOST` / `KSeFolioOIDCIssuerHost` — display-only IdP host
    /// - `KSEFOLIO_OIDC_ISSUER` / `KSeFolioOIDCIssuer` — issuer URL; host extracted for display
    public static func fromEnvironment(serverBaseURL: URL) -> OIDCConfiguration {
        let env = ProcessInfo.processInfo.environment
        let plistEnabled = Bundle.main.object(forInfoDictionaryKey: "KSeFolioOIDCEnabled") as? String
        let enabledRaw = (env["KSEFOLIO_OIDC_ENABLED"] ?? plistEnabled ?? "false").lowercased()
        let enabled = enabledRaw == "1" || enabledRaw == "true" || enabledRaw == "yes"
        let redirect =
            env["KSEFOLIO_OIDC_REDIRECT_URI"].flatMap(URL.init(string:))
            ?? (Bundle.main.object(forInfoDictionaryKey: "KSeFolioOIDCRedirectURI") as? String)
            .flatMap(URL.init(string:))
            ?? URL(string: "ksef://auth/callback")!
        let explicitHost =
            env["KSEFOLIO_OIDC_ISSUER_HOST"]
            ?? Bundle.main.object(forInfoDictionaryKey: "KSeFolioOIDCIssuerHost") as? String
        let issuerURLString =
            env["KSEFOLIO_OIDC_ISSUER"]
            ?? Bundle.main.object(forInfoDictionaryKey: "KSeFolioOIDCIssuer") as? String
        let hostFromIssuer = issuerURLString.flatMap(URL.init(string:))?.host
        return OIDCConfiguration(
            serverBaseURL: serverBaseURL,
            redirectURI: redirect,
            isEnabled: enabled,
            issuerDisplayHost: explicitHost ?? hostFromIssuer
        )
    }

    /// Host-only display; strips whitespace and rejects empty / URL-shaped secrets.
    private static func sanitizedHost(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        // Prefer URL host when a full issuer URL was pasted into the host field.
        if let host = URL(string: trimmed)?.host, !host.isEmpty {
            return host
        }
        if trimmed.contains("://") { return nil }
        return trimmed
    }

    public func authorizeURL(
        pkce: PKCEPair,
        state: String,
        nonce: String,
        platform: String
    ) throws -> URL {
        var components = URLComponents(
            url: serverBaseURL.appending(path: "/v1/auth/authorize"),
            resolvingAgainstBaseURL: false
        )
        guard components != nil else { throw OIDCFlowError.invalidServerURL }
        components?.queryItems = [
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "platform", value: platform),
        ]
        guard let url = components?.url else { throw OIDCFlowError.invalidServerURL }
        return url
    }
}

public enum OIDCFlowError: Error, Equatable {
    case invalidServerURL
    case stateMismatch
    case missingAuthorizationCode
    case cancelled
    case notConfigured
    case presentationUnavailable
}
