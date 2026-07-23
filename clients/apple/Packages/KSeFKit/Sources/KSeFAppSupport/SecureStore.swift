import Foundation
import Security
import Synchronization

/// Small keyed secret store. `KeychainStore` is the production conformance;
/// `InMemorySecureStore` backs tests and previews where the keychain is
/// unavailable.
public protocol SecureStore: Sendable {
    func load(account: String) throws -> Data?
    func save(_ data: Data, account: String) throws
    func delete(account: String) throws
}

public struct SecureStoreError: Error, Equatable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }
}

/// Generic-password keychain items, device-only accessibility. One service
/// namespace, secrets keyed by account.
public struct KeychainStore: SecureStore {
    public let service: String

    public init(service: String = "dev.ksefolio.community.KSeFolio") {
        self.service = service
    }

    public func load(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw SecureStoreError(status: status)
        }
    }

    public func save(_ data: Data, account: String) throws {
        var attributes = baseQuery(account: account)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        switch addStatus {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let update: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(
                baseQuery(account: account) as CFDictionary,
                update as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw SecureStoreError(status: updateStatus)
            }
        default:
            throw SecureStoreError(status: addStatus)
        }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureStoreError(status: status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Non-persistent conformance for tests and SwiftUI previews.
public final class InMemorySecureStore: SecureStore {
    private let storage = Mutex<[String: Data]>([:])

    public init() {}

    public func load(account: String) throws -> Data? {
        storage.withLock { $0[account] }
    }

    public func save(_ data: Data, account: String) throws {
        storage.withLock { $0[account] = data }
    }

    public func delete(account: String) throws {
        storage.withLock { $0[account] = nil }
    }
}
