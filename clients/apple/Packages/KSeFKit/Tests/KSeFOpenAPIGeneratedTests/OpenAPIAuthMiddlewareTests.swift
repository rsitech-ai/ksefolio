import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

import KSeFAPI
import KSeFOpenAPIMappers

private struct FailingTokenProvider: AuthTokenProviding {
    struct TokenMissing: Error {}

    func validAccessToken() async throws -> String {
        throw TokenMissing()
    }
}

private actor GeneratedTokenGate {
    private var tokenContinuation: CheckedContinuation<String, Never>?
    private var requestContinuation: CheckedContinuation<Void, Never>?

    func token() async -> String {
        await withCheckedContinuation { continuation in
            tokenContinuation = continuation
            requestContinuation?.resume()
            requestContinuation = nil
        }
    }

    func waitUntilRequested() async {
        guard tokenContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            requestContinuation = continuation
        }
    }

    func release() {
        tokenContinuation?.resume(returning: "token-org")
        tokenContinuation = nil
    }
}

private struct DelayedGeneratedTokenProvider: AuthTokenProviding {
    let gate: GeneratedTokenGate

    func validAccessToken() async throws -> String {
        await gate.token()
    }
}

/// Auth middleware: `AuthTokenProviding` Bearer (+ optional org); skips `/v1/auth/*`.
struct OpenAPIAuthMiddlewareTests {
    @Test func attachesBearerAuthorizationHeaderFromProvider() async throws {
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: OpenAPIStaticTokenProvider(token: "token-abc")
        )

        _ = try await middleware.intercept(
            HTTPRequest(method: .get, scheme: "https", authority: "api.ksef.test", path: "/v1/invoices"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ksef.test")),
            operationID: "listInvoices"
        ) { request, _, _ in
            #expect(request.headerFields[.authorization] == "Bearer token-abc")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == nil)
            return (HTTPResponse(status: .ok), nil)
        }
    }

    @Test func attachesOrganizationHeaderWhenProvided() async throws {
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: OpenAPIStaticTokenProvider(token: "token-org"),
            organizationID: "org-selected"
        )

        _ = try await middleware.intercept(
            HTTPRequest(method: .get, scheme: "https", authority: "api.ksef.test", path: "/v1/invoices"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ksef.test")),
            operationID: "listInvoices"
        ) { request, _, _ in
            #expect(request.headerFields[.authorization] == "Bearer token-org")
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == "org-selected")
            return (HTTPResponse(status: .ok), nil)
        }
    }

    @Test func resolvesOrganizationHeaderForEveryAuthenticatedRequest() async throws {
        let organizationProvider = OpenAPIMutableOrganizationProvider(
            organizationID: "org-a"
        )
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: OpenAPIStaticTokenProvider(token: "token-org"),
            organizationProvider: organizationProvider
        )

        func expectOrganization(_ expected: String?) async throws {
            _ = try await middleware.intercept(
                HTTPRequest(
                    method: .get,
                    scheme: "https",
                    authority: "api.ksef.test",
                    path: "/v1/invoices"
                ),
                body: nil,
                baseURL: try #require(URL(string: "https://api.ksef.test")),
                operationID: "listInvoices"
            ) { request, _, _ in
                #expect(
                    request.headerFields[.init("X-KSeF-Organization")!] == expected
                )
                return (HTTPResponse(status: .ok), nil)
            }
        }

        try await expectOrganization("org-a")
        await organizationProvider.setOrganizationID("org-b")
        try await expectOrganization("org-b")
        await organizationProvider.setOrganizationID(nil)
        try await expectOrganization(nil)
    }

    @Test func requestKeepsOrganizationThatStartedTokenAcquisition() async throws {
        let organizationProvider = OpenAPIMutableOrganizationProvider(
            organizationID: "org-a"
        )
        let gate = GeneratedTokenGate()
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: DelayedGeneratedTokenProvider(gate: gate),
            organizationProvider: organizationProvider
        )

        let task = Task {
            try await middleware.intercept(
                HTTPRequest(
                    method: .get,
                    scheme: "https",
                    authority: "api.ksef.test",
                    path: "/v1/invoices/inv-a"
                ),
                body: nil,
                baseURL: try #require(URL(string: "https://api.ksef.test")),
                operationID: "getInvoice"
            ) { request, _, _ in
                #expect(
                    request.headerFields[.init("X-KSeF-Organization")!] == "org-a"
                )
                return (HTTPResponse(status: .ok), nil)
            }
        }

        await gate.waitUntilRequested()
        await organizationProvider.setOrganizationID("org-b")
        await gate.release()

        _ = try await task.value
    }

    @Test func bearerTokenConvenienceMatchesProviderPath() async throws {
        let middleware = OpenAPIAuthMiddleware(bearerToken: "token-conv")

        _ = try await middleware.intercept(
            HTTPRequest(method: .get, scheme: "https", authority: "api.ksef.test", path: "/v1/dashboard"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ksef.test")),
            operationID: "getDashboard"
        ) { request, _, _ in
            #expect(request.headerFields[.authorization] == "Bearer token-conv")
            return (HTTPResponse(status: .ok), nil)
        }
    }

    @Test(
        arguments: [
            "authorizeOidc",
            "oidcProviderCallback",
            "exchangeAuthToken",
        ]
    )
    func skipsHeadersOnUnauthenticatedOps(operationID: String) async throws {
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: OpenAPIStaticTokenProvider(token: "must-not-attach"),
            organizationID: "org-selected"
        )

        _ = try await middleware.intercept(
            HTTPRequest(method: .post, scheme: "https", authority: "api.ksef.test", path: "/v1/auth/token"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ksef.test")),
            operationID: operationID
        ) { request, _, _ in
            #expect(request.headerFields[.authorization] == nil)
            #expect(request.headerFields[.init("X-KSeF-Organization")!] == nil)
            return (HTTPResponse(status: .ok), nil)
        }
    }

    @Test func propagatesTokenProviderErrors() async throws {
        let middleware = OpenAPIAuthMiddleware(tokenProvider: FailingTokenProvider())

        await #expect(throws: FailingTokenProvider.TokenMissing.self) {
            _ = try await middleware.intercept(
                HTTPRequest(method: .get, scheme: "https", authority: "api.ksef.test", path: "/v1/invoices"),
                body: nil,
                baseURL: try #require(URL(string: "https://api.ksef.test")),
                operationID: "listInvoices"
            ) { _, _, _ in
                Issue.record("next must not run when token provider fails")
                return (HTTPResponse(status: .ok), nil)
            }
        }
    }

    @Test func unauthenticatedOpsDoNotConsultTokenProvider() async throws {
        let middleware = OpenAPIAuthMiddleware(
            tokenProvider: FailingTokenProvider(),
            organizationID: "org-selected"
        )

        _ = try await middleware.intercept(
            HTTPRequest(method: .post, scheme: "https", authority: "api.ksef.test", path: "/v1/auth/token"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ksef.test")),
            operationID: "exchangeAuthToken"
        ) { request, _, _ in
            #expect(request.headerFields[.authorization] == nil)
            return (HTTPResponse(status: .ok), nil)
        }
    }
}
