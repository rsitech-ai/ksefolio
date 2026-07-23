import CryptoKit
import Foundation
import KSeFDomain

/// Writes downloaded invoice source bytes under complete file protection.
/// Never logs contents. Organization and invoice directories prevent one
/// tenant or colliding server filename from overwriting another.
public enum InvoiceSourceFileStore: Sendable {
    /// Directory: Application Support / InvoiceSources /
    public static func directory(rootDirectory: URL? = nil) throws -> URL {
        let dir: URL
        if let rootDirectory {
            dir = rootDirectory
        } else {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            dir = root.appendingPathComponent("InvoiceSources", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Persist bytes atomically with complete file protection. Returns the file URL.
    public static func store(
        organizationID: OrganizationID,
        invoiceID: InvoiceID,
        data: Data,
        suggestedName: String?,
        rootDirectory: URL? = nil
    ) throws -> URL {
        let root = try directory(rootDirectory: rootDirectory)
        let organizationDirectory = root.appendingPathComponent(
            scopedComponent(prefix: "org", rawValue: organizationID.rawValue),
            isDirectory: true
        )
        let invoiceDirectory = organizationDirectory.appendingPathComponent(
            scopedComponent(prefix: "invoice", rawValue: invoiceID.rawValue),
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: invoiceDirectory,
            withIntermediateDirectories: true
        )
        let name = sanitizeFilename(suggestedName) ?? "source.xml"
        let url = invoiceDirectory.appendingPathComponent(name, isDirectory: false)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Removes raw invoice sources for one organization without touching other
    /// organization caches or the encrypted pending-action database.
    public static func removeOrganization(
        _ organizationID: OrganizationID,
        rootDirectory: URL? = nil
    ) throws {
        let root = try unresolvedDirectory(rootDirectory: rootDirectory)
        let directory = root.appendingPathComponent(
            scopedComponent(prefix: "org", rawValue: organizationID.rawValue),
            isDirectory: true
        )
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// Removes every downloaded raw invoice source, including files written by
    /// the pre-organization-scoped layout.
    public static func removeAll(rootDirectory: URL? = nil) throws {
        let root = try unresolvedDirectory(rootDirectory: rootDirectory)
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    private static func unresolvedDirectory(rootDirectory: URL?) throws -> URL {
        if let rootDirectory {
            return rootDirectory
        }
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        return root.appendingPathComponent("InvoiceSources", isDirectory: true)
    }

    private static func scopedComponent(prefix: String, rawValue: String) -> String {
        let digest = SHA256.hash(data: Data(rawValue.utf8))
        return "\(prefix)-\(digest.map { String(format: "%02x", $0) }.joined())"
    }

    private static func sanitizeFilename(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = String(trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? nil : cleaned
    }
}
