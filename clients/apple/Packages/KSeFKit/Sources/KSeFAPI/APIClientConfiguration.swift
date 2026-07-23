import Foundation

/// Supplies a currently valid access token. Refresh/rotation policy lives in
/// the app layer; the client just asks before every request.
public protocol AuthTokenProviding: Sendable {
    func validAccessToken() async throws -> String
}

public struct APIClientConfiguration: Sendable {
    public let baseURL: URL
    public let tokenProvider: any AuthTokenProviding

    public init(baseURL: URL, tokenProvider: any AuthTokenProviding) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
    }
}

/// RFC 9457 problem details with the backend's stable `code`.
public struct ProblemDetails: Sendable, Equatable, Codable {
    public let type: String
    public let title: String
    public let status: Int
    public let code: String
    public let detail: String?
    public let traceID: String?

    public init(
        type: String,
        title: String,
        status: Int,
        code: String,
        detail: String? = nil,
        traceID: String? = nil
    ) {
        self.type = type
        self.title = title
        self.status = status
        self.code = code
        self.detail = detail
        self.traceID = traceID
    }
}

public enum APIError: Error {
    case problem(ProblemDetails)
    case transport(any Error)
    case invalidResponse

    /// True when the server rejected a mutation for a stale resourceVersion.
    public var isVersionConflict: Bool {
        guard case .problem(let problem) = self else { return false }
        return problem.isVersionConflict
    }
}

extension ProblemDetails {
    /// Matches both the OpenAPI-style code and the current server code.
    public var isVersionConflict: Bool {
        status == 409
            && (code == "resource.versionConflict" || code == "RESOURCE_VERSION_CONFLICT")
    }

    /// Codes that require wiping the encrypted cache, Keychain refresh, and
    /// widget snapshot (design §17 / §29).
    public var requiresSecureWipe: Bool {
        switch code {
        case "sessionRevoked", "deviceRevoked", "organizationRemoved":
            return true
        default:
            return false
        }
    }

    public var isFxMismatch: Bool { code == "fxMismatch" }
}
