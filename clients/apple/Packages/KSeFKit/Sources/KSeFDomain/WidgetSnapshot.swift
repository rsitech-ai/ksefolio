import Foundation

/// Minimized, privacy-safe dashboard values for WidgetKit.
/// Never carries invoice rows, IBAN, bank titles, or raw XML.
public struct WidgetSnapshot: Sendable, Equatable, Codable {
    public static let schemaVersion = 1

    /// App Group id for signed builds. Documented in `clients/apple/project.yml`.
    public static let appGroupID = "group.dev.ksefolio.community"
    public static let fileName = "widget-snapshot.json"

    public var version: Int
    public var organizationID: String
    public var updatedAt: Date
    public var currencyCode: String
    /// Decimal amount strings (server-preserved). Nil when redacted.
    public var receivablesTotal: String?
    public var payablesTotal: String?
    public var overdueCount: Int?
    public var reviewQueueCount: Int?
    public var ksefSyncStatus: String
    public var ksefLastSuccessAt: String?
    public var bankImportStatus: String
    public var bankImportLastSuccessAt: String?
    /// When true, amount/count fields are placeholders for lock-screen surfaces.
    public var isRedacted: Bool

    public init(
        version: Int = WidgetSnapshot.schemaVersion,
        organizationID: String,
        updatedAt: Date = Date(),
        currencyCode: String,
        receivablesTotal: String?,
        payablesTotal: String?,
        overdueCount: Int?,
        reviewQueueCount: Int?,
        ksefSyncStatus: String,
        ksefLastSuccessAt: String?,
        bankImportStatus: String,
        bankImportLastSuccessAt: String?,
        isRedacted: Bool = false
    ) {
        self.version = version
        self.organizationID = organizationID
        self.updatedAt = updatedAt
        self.currencyCode = currencyCode
        self.receivablesTotal = receivablesTotal
        self.payablesTotal = payablesTotal
        self.overdueCount = overdueCount
        self.reviewQueueCount = reviewQueueCount
        self.ksefSyncStatus = ksefSyncStatus
        self.ksefLastSuccessAt = ksefLastSuccessAt
        self.bankImportStatus = bankImportStatus
        self.bankImportLastSuccessAt = bankImportLastSuccessAt
        self.isRedacted = isRedacted
    }

    /// Lock-screen / privacy presentation: drop amounts and exact counts.
    public func redacted() -> WidgetSnapshot {
        WidgetSnapshot(
            version: version,
            organizationID: organizationID,
            updatedAt: updatedAt,
            currencyCode: currencyCode,
            receivablesTotal: nil,
            payablesTotal: nil,
            overdueCount: nil,
            reviewQueueCount: nil,
            ksefSyncStatus: ksefSyncStatus == "unknown" ? "unknown" : "available",
            ksefLastSuccessAt: nil,
            bankImportStatus: bankImportStatus == "unknown" ? "unknown" : "available",
            bankImportLastSuccessAt: nil,
            isRedacted: true
        )
    }
}

/// Deep-link URLs widgets open. Scheme `ksef` matches design §28.
public enum WidgetDeepLink: Sendable {
    public static let scheme = "ksef"

    public static func overview(organizationID: String) -> URL {
        url(organizationID: organizationID, path: "overview")
    }

    public static func review(organizationID: String) -> URL {
        url(organizationID: organizationID, path: "reconciliation")
    }

    public static func sync(organizationID: String) -> URL {
        url(organizationID: organizationID, path: "operations/sync")
    }

    private static func url(organizationID: String, path: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "organization"
        components.path = "/\(organizationID)/\(path)"
        return components.url!
    }
}
