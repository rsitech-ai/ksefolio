import Foundation
import HTTPTypes
import OpenAPIRuntime

import KSeFAPI

extension HTTPField.Name {
    /// Org-scope header used by hand-written `KSeFAPIClient`.
    static let ksefOrganization = Self("X-KSeF-Organization")!
}

/// Fixed-token `AuthTokenProviding` for tests / fixed-token factory sketches.
///
/// Same ceiling as hand-written `StaticTokenProvider` in API tests — no refresh.
package struct OpenAPIStaticTokenProvider: AuthTokenProviding {
    package let token: String

    package init(token: String) {
        self.token = token
    }

    package func validAccessToken() async throws -> String { token }
}

/// Supplies the organization scope for each authenticated request.
///
/// Organization selection changes during a session, so generated clients must
/// not capture this value only when their middleware is constructed.
package protocol OrganizationIDProviding: Sendable {
    func activeOrganizationID() async -> String?
}

/// Immutable organization scope used by fixed-value convenience initializers.
package struct OpenAPIStaticOrganizationProvider: OrganizationIDProviding {
    package let organizationID: String?

    package init(organizationID: String?) {
        self.organizationID = organizationID
    }

    package func activeOrganizationID() async -> String? {
        organizationID
    }
}

/// Mutable organization scope for a long-lived generated client.
package actor OpenAPIMutableOrganizationProvider: OrganizationIDProviding {
    private var organizationID: String?

    package init(organizationID: String? = nil) {
        self.organizationID = organizationID
    }

    package func activeOrganizationID() -> String? {
        organizationID
    }

    package func setOrganizationID(_ organizationID: String?) {
        self.organizationID = organizationID
    }
}

/// `ClientMiddleware` that attaches Bearer (+ optional org) headers.
///
/// Pass via `Client(..., middlewares: [OpenAPIAuthMiddleware(...)])`.
/// `KSeFAppSupport` uses this for generated Overview and financial-detail
/// reads; the hand-written client still owns enrollment and token-endpoint
/// operations.
///
/// Resolves tokens via `AuthTokenProviding` (same protocol as hand-written
/// `KSeFAPIClient`) and skips unauthenticated OpenAPI ops (`/v1/auth/*`).
/// The injected provider retains app-layer token refresh ownership.
///
/// ponytail: ceiling — app composition is limited to Overview, invoice detail,
/// and bank-transaction detail, not credential/auth management or every
/// generated façade.
package struct OpenAPIAuthMiddleware: ClientMiddleware {
    /// OpenAPI `operationId`s that must not receive Bearer / org headers.
    /// Matches hand-written `authenticated: false` on `/v1/auth/*`.
    package static let unauthenticatedOperationIDs: Set<String> = [
        "authorizeOidc",
        "oidcProviderCallback",
        "exchangeAuthToken",
    ]

    package let tokenProvider: any AuthTokenProviding
    package let organizationProvider: any OrganizationIDProviding

    package init(
        tokenProvider: any AuthTokenProviding,
        organizationProvider: any OrganizationIDProviding
    ) {
        self.tokenProvider = tokenProvider
        self.organizationProvider = organizationProvider
    }

    package init(tokenProvider: any AuthTokenProviding, organizationID: String? = nil) {
        self.init(
            tokenProvider: tokenProvider,
            organizationProvider: OpenAPIStaticOrganizationProvider(
                organizationID: organizationID
            )
        )
    }

    /// Fixed-token convenience for tests and offline factory sketches.
    package init(bearerToken: String, organizationID: String? = nil) {
        self.init(
            tokenProvider: OpenAPIStaticTokenProvider(token: bearerToken),
            organizationID: organizationID
        )
    }

    package func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        if !Self.unauthenticatedOperationIDs.contains(operationID) {
            // Bind request scope before token refresh can suspend. A concurrent
            // organization switch affects only requests that start afterward.
            let organizationID = await organizationProvider.activeOrganizationID()
            let token = try await tokenProvider.validAccessToken()
            request.headerFields[.authorization] = "Bearer \(token)"
            if let organizationID {
                request.headerFields[.ksefOrganization] = organizationID
            }
        }
        return try await next(request, body, baseURL)
    }
}
