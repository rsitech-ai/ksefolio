import Foundation
import Testing

@testable import KSeFAppSupport

@Suite struct InMemorySecureStoreTests {
    @Test func roundTripAndDelete() throws {
        let store = InMemorySecureStore()
        #expect(try store.load(account: "a") == nil)

        try store.save(Data("secret".utf8), account: "a")
        #expect(try store.load(account: "a") == Data("secret".utf8))

        try store.save(Data("rotated".utf8), account: "a")
        #expect(try store.load(account: "a") == Data("rotated".utf8))

        try store.delete(account: "a")
        #expect(try store.load(account: "a") == nil)
        try store.delete(account: "a")
    }
}

@Suite struct KeychainStoreTests {
    /// Round trip against the real keychain, namespaced per run so parallel
    /// or aborted runs never collide.
    @Test func roundTripUpdateAndDelete() throws {
        let store = KeychainStore(service: "dev.ksefolio.tests.\(UUID().uuidString)")
        let account = "refresh-token"
        defer { try? store.delete(account: account) }

        #expect(try store.load(account: account) == nil)

        try store.save(Data("one".utf8), account: account)
        #expect(try store.load(account: account) == Data("one".utf8))

        try store.save(Data("two".utf8), account: account)
        #expect(try store.load(account: account) == Data("two".utf8))

        try store.delete(account: account)
        #expect(try store.load(account: account) == nil)
    }
}
