import Foundation
import Security
import Testing

import KSeFAPI
import KSeFAppSupport
import KSeFDomain
import KSeFPersistence
import KSeFSync

/// Live acceptance suite against a real ksefolio-server. Skipped unless both
/// environment variables are present:
/// - KSEFOLIO_E2E_BASE_URL, e.g. http://127.0.0.1:8080
/// - KSEFOLIO_E2E_ENROLLMENT_TOKEN, a fresh one-time ksefen_… token
private enum LiveEnvironment {
    static var baseURL: URL? {
        ProcessInfo.processInfo.environment["KSEFOLIO_E2E_BASE_URL"].flatMap(URL.init)
    }

    static var enrollmentToken: String? {
        ProcessInfo.processInfo.environment["KSEFOLIO_E2E_ENROLLMENT_TOKEN"]
    }

    static var isConfigured: Bool {
        baseURL != nil && enrollmentToken != nil
    }
}

@Suite struct KSeFEndToEnd {
    /// The whole journey is one test because the enrollment token is
    /// single-use: enroll → bootstrap → sync into an encrypted cache →
    /// compare with /v1/invoices → rotate the refresh token.
    @Test(.enabled(if: LiveEnvironment.isConfigured))
    func enrollSyncCompareAndRotate() async throws {
        let baseURL = try #require(LiveEnvironment.baseURL)
        let enrollmentToken = try #require(LiveEnvironment.enrollmentToken)

        let secureStore = InMemorySecureStore()
        let session = SessionController(baseURL: baseURL, store: secureStore)
        try await session.enroll(enrollmentToken: enrollmentToken, platform: "macos")
        let firstRefreshToken = try #require(
            try secureStore.load(account: SessionController.refreshTokenAccount)
        )

        let client = KSeFAPIClient(
            configuration: APIClientConfiguration(baseURL: baseURL, tokenProvider: session)
        )

        let bootstrap = try await client.bootstrap()
        let organization = try #require(bootstrap.organizations.first)
        let organizationID = OrganizationID(rawValue: organization.id)

        // Temp encrypted cache, fresh passphrase, deleted afterwards.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ksefolio-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var passphrase = Data(count: 32)
        try passphrase.withUnsafeMutableBytes { buffer in
            guard SecRandomCopyBytes(kSecRandomDefault, 32, buffer.baseAddress!) == errSecSuccess
            else { throw SecureStoreError(status: errSecParam) }
        }
        let database = try EncryptedDatabase(
            url: directory.appendingPathComponent("cache.db"),
            passphrase: passphrase
        )
        let store = LocalStore(database: database)

        await client.setOrganizationID(organization.id)
        let engine = ClientSyncEngine(feed: client, store: store)
        let outcome = try await engine.synchronize(organizationID: organizationID)
        #expect(outcome.cursor == bootstrap.changeCursor)

        let cached = try await store.invoices(organizationID: organizationID)
        // Pages end when a fetch comes back empty.
        var served: [InvoiceSummary] = []
        var cursor: String?
        while true {
            let page = try await client.listInvoices(cursor: cursor, limit: 100)
            if page.invoices.isEmpty { break }
            served.append(contentsOf: page.invoices)
            cursor = page.nextCursor
        }
        let servedForOrganization = served.filter { $0.organizationID == organizationID }

        #expect(!cached.isEmpty)
        #expect(Set(cached) == Set(servedForOrganization))

        // Rotation: the stored refresh token must change and the session must
        // keep serving authorized requests afterwards.
        try await session.refreshNow()
        let rotatedRefreshToken = try #require(
            try secureStore.load(account: SessionController.refreshTokenAccount)
        )
        #expect(rotatedRefreshToken != firstRefreshToken)
        _ = try await client.clientPolicy()
    }
}
