import Foundation

/// Reads/writes the minimized widget snapshot.
///
/// Prefer the App Group container when the OS returns one (signed builds with
/// `group.dev.ksefolio.community`). Otherwise write under Application Support
/// so unsigned/Debug main-app builds still exercise the path; the widget
/// extension cannot read that sandbox and shows an empty timeline until
/// App Group entitlements are available.
///
/// ponytail: Data Protection / atomic file write only — no CryptoKit seal.
/// Ceiling: App Group plaintext JSON after unlock. Upgrade: sealed box with
/// a key in a shared Keychain access group when signing is on.
public struct WidgetSnapshotStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Resolves App Group when available, else app-sandbox Application Support.
    public static func `default`(
        fileManager: FileManager = .default
    ) throws -> WidgetSnapshotStore {
        if let group = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroupID
        ) {
            return WidgetSnapshotStore(
                fileURL: group.appendingPathComponent(WidgetSnapshot.fileName)
            )
        }
        let directory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("KSeFolio", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return WidgetSnapshotStore(
            fileURL: directory.appendingPathComponent(WidgetSnapshot.fileName)
        )
    }

    public func write(_ snapshot: WidgetSnapshot) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        #if os(iOS)
        try data.write(
            to: fileURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        #else
        try data.write(to: fileURL, options: [.atomic])
        #endif
    }

    public func read() throws -> WidgetSnapshot? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Clears the snapshot (unenroll / reset).
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}
