import Foundation
import Synchronization
import Testing

import KSeFAPI

@testable import KSeFAppSupport

/// URLProtocol stub for the token endpoint: pops one queued response per
/// request. Stubs are keyed by host, so parallel tests use distinct hosts.
final class TokenEndpointStub: URLProtocol {
    struct Response {
        let statusCode: Int
        let body: Data
    }

    static let queues = Mutex<[String: [Response]]>([:])
    static let requestBodies = Mutex<[String: [Data]]>([:])

    static func enqueue(host: String, _ response: Response) {
        queues.withLock { $0[host, default: []].append(response) }
    }

    static func bodies(host: String) -> [Data] {
        requestBodies.withLock { $0[host] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if let stream = request.httpBodyStream {
            Self.requestBodies.withLock {
                $0[host, default: []].append(Self.drain(stream))
            }
        }
        guard let stub = Self.queues.withLock({ $0[host]?.isEmpty == false ? $0[host]?.removeFirst() : nil }),
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: stub.statusCode,
                  httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Type": "application/json"]
              )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func drain(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private func tokenBody(
    accessToken: String,
    refreshToken: String,
    expiresIn: Int = 900
) -> Data {
    Data(
        """
        {"accessToken":"\(accessToken)","expiresIn":\(expiresIn),\
        "refreshToken":"\(refreshToken)","deviceSessionID":"ds-1"}
        """.utf8
    )
}

private func makeSession(
    host: String,
    store: any SecureStore
) throws -> SessionController {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [TokenEndpointStub.self]
    return SessionController(
        baseURL: try #require(URL(string: "http://\(host)")),
        store: store,
        session: URLSession(configuration: configuration)
    )
}

@Suite struct SessionControllerTests {
    @Test func enrollPersistsRefreshTokenAndServesAccessToken() async throws {
        let host = "enroll.test"
        TokenEndpointStub.enqueue(
            host: host, .init(statusCode: 200, body: tokenBody(accessToken: "at-1", refreshToken: "rt-1"))
        )
        let store = InMemorySecureStore()
        let session = try makeSession(host: host, store: store)

        try await session.enroll(enrollmentToken: "ksefen_demo", platform: "macos")

        #expect(
            try store.load(account: SessionController.refreshTokenAccount)
                == Data("rt-1".utf8)
        )
        // Fresh access token is served from memory: no extra request queued.
        #expect(try await session.validAccessToken() == "at-1")

        let body = try #require(TokenEndpointStub.bodies(host: host).first)
        let json = try #require(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        #expect(json["grantType"] as? String == "enrollment_token")
        #expect(json["enrollmentToken"] as? String == "ksefen_demo")
        #expect(json["platform"] as? String == "macos")
    }

    @Test func refreshRotatesAndPersistsNewToken() async throws {
        let host = "rotate.test"
        let store = InMemorySecureStore()
        try store.save(Data("rt-old".utf8), account: SessionController.refreshTokenAccount)
        TokenEndpointStub.enqueue(
            host: host, .init(statusCode: 200, body: tokenBody(accessToken: "at-2", refreshToken: "rt-new"))
        )
        let session = try makeSession(host: host, store: store)

        // No access token in memory, so this refreshes with the stored token.
        #expect(try await session.validAccessToken() == "at-2")
        #expect(
            try store.load(account: SessionController.refreshTokenAccount)
                == Data("rt-new".utf8)
        )

        let body = try #require(TokenEndpointStub.bodies(host: host).first)
        let json = try #require(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        #expect(json["refreshToken"] as? String == "rt-old")
    }

    @Test func expiredAccessTokenTriggersRotation() async throws {
        let host = "expiry.test"
        let store = InMemorySecureStore()
        TokenEndpointStub.enqueue(
            host: host,
            .init(
                statusCode: 200,
                // Already inside the 30 s refresh leeway.
                body: tokenBody(accessToken: "at-short", refreshToken: "rt-1", expiresIn: 5)
            )
        )
        TokenEndpointStub.enqueue(
            host: host, .init(statusCode: 200, body: tokenBody(accessToken: "at-fresh", refreshToken: "rt-2"))
        )
        let session = try makeSession(host: host, store: store)

        try await session.enroll(enrollmentToken: "ksefen_demo", platform: "ios")
        #expect(try await session.validAccessToken() == "at-fresh")
        #expect(
            try store.load(account: SessionController.refreshTokenAccount)
                == Data("rt-2".utf8)
        )
    }

    @Test func sessionRevokedClearsStoredState() async throws {
        let host = "revoked.test"
        let store = InMemorySecureStore()
        try store.save(Data("rt-stolen".utf8), account: SessionController.refreshTokenAccount)
        TokenEndpointStub.enqueue(
            host: host,
            .init(
                statusCode: 401,
                body: Data(
                    """
                    {"type":"about:blank","title":"sessionRevoked","status":401,\
                    "code":"sessionRevoked","detail":"Refresh token reuse detected"}
                    """.utf8
                )
            )
        )
        let session = try makeSession(host: host, store: store)

        await #expect(throws: SessionError.sessionRevoked) {
            try await session.validAccessToken()
        }
        #expect(try store.load(account: SessionController.refreshTokenAccount) == nil)
        // With no stored token the controller reports not-enrolled.
        await #expect(throws: SessionError.notEnrolled) {
            try await session.validAccessToken()
        }
    }

    @Test(arguments: ["deviceRevoked", "organizationRemoved"])
    func wipeProblemCodesClearRefresh(_ code: String) async throws {
        let host = "wipe-\(code).test"
        let store = InMemorySecureStore()
        try store.save(Data("rt-dead".utf8), account: SessionController.refreshTokenAccount)
        TokenEndpointStub.enqueue(
            host: host,
            .init(
                statusCode: 401,
                body: Data(
                    """
                    {"type":"about:blank","title":"\(code)","status":401,\
                    "code":"\(code)","detail":"remote wipe"}
                    """.utf8
                )
            )
        )
        let session = try makeSession(host: host, store: store)
        await #expect(throws: SessionError.sessionRevoked) {
            try await session.validAccessToken()
        }
        #expect(try store.load(account: SessionController.refreshTokenAccount) == nil)
    }

    @Test func missingRefreshTokenThrowsNotEnrolled() async throws {
        let session = try makeSession(host: "empty.test", store: InMemorySecureStore())
        await #expect(throws: SessionError.notEnrolled) {
            try await session.validAccessToken()
        }
        let enrolled = try await session.isEnrolled
        #expect(!enrolled)
    }

    @Test func oidcSignInExchangesCodeAndStoresRefresh() async throws {
        let host = "oidc.test"
        let store = InMemorySecureStore()
        TokenEndpointStub.enqueue(
            host: host,
            .init(statusCode: 200, body: tokenBody(accessToken: "at", refreshToken: "rt-oidc"))
        )
        let session = try makeSession(host: host, store: store)
        let config = OIDCConfiguration(
            serverBaseURL: URL(string: "http://\(host)")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            isEnabled: true
        )
        let presenter = ClosureWebAuthPresenter { authorizeURL, scheme in
            #expect(scheme == "ksef")
            let items = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)?
                .queryItems ?? []
            let state = items.first(where: { $0.name == "state" })?.value ?? ""
            return URL(string: "ksef://auth/callback?code=ksefac_abc&state=\(state)")!
        }
        try await session.signInWithOIDC(
            configuration: config,
            platform: "macos",
            presenter: presenter
        )
        #expect(try store.load(account: SessionController.refreshTokenAccount) == Data("rt-oidc".utf8))
        let access = try await session.validAccessToken()
        #expect(access == "at")

        let bodies = TokenEndpointStub.bodies(host: host)
        #expect(bodies.count == 1)
        let json = try JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any]
        #expect(json?["grantType"] as? String == "authorization_code")
        #expect(json?["code"] as? String == "ksefac_abc")
    }

    @Test func oidcRejectsStateMismatch() async throws {
        let session = try makeSession(host: "oidc-bad-state.test", store: InMemorySecureStore())
        let config = OIDCConfiguration(
            serverBaseURL: URL(string: "http://oidc-bad-state.test")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            isEnabled: true
        )
        let presenter = ClosureWebAuthPresenter { _, _ in
            URL(string: "ksef://auth/callback?code=x&state=wrong")!
        }
        await #expect(throws: OIDCFlowError.stateMismatch) {
            try await session.signInWithOIDC(
                configuration: config,
                platform: "ios",
                presenter: presenter
            )
        }
    }
}
