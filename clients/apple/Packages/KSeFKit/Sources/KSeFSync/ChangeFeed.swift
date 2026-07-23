import Foundation
import KSeFDomain

/// One ordered change from the server feed.
public struct ResourceChange: Sendable, Equatable, Codable {
    public enum Operation: String, Sendable, Codable {
        case upsert
        case delete
    }

    public let sequence: Int64
    public let resourceType: String
    public let resourceID: String
    public let operation: Operation
    public let resourceVersion: String
    /// Minimal JSON payload; nil means the client must fetch by ID.
    public let payload: Data?

    public init(
        sequence: Int64,
        resourceType: String,
        resourceID: String,
        operation: Operation,
        resourceVersion: String,
        payload: Data? = nil
    ) {
        self.sequence = sequence
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.operation = operation
        self.resourceVersion = resourceVersion
        self.payload = payload
    }
}

public struct ChangePage: Sendable, Equatable {
    public let changes: [ResourceChange]
    public let nextCursor: String
    public let highWaterMark: String

    public init(changes: [ResourceChange], nextCursor: String, highWaterMark: String) {
        self.changes = changes
        self.nextCursor = nextCursor
        self.highWaterMark = highWaterMark
    }

    public var isCaughtUp: Bool { nextCursor == highWaterMark }
}

/// Server change feed. Implemented by the generated API client in production
/// and by scripted feeds in tests.
public protocol ChangeFeed: Sendable {
    func changes(after cursor: String?, limit: Int) async throws -> ChangePage
}

/// Local store that applies a change page and persists the new cursor in the
/// SAME transaction. If the process dies mid-apply, the cursor must not have
/// advanced, so re-applying the page must be safe (upserts are idempotent).
///
/// Cursors are keyed by organization: the change feed is per-org on the
/// server (`X-KSeF-Organization`), so clients must never reuse an org A's
/// cursor against org B.
public protocol SyncStore: Sendable {
    func savedCursor(for organizationID: OrganizationID) async throws -> String?
    func apply(page: ChangePage, for organizationID: OrganizationID) async throws
}

public struct SyncOutcome: Sendable, Equatable {
    public let pagesApplied: Int
    public let changesApplied: Int
    public let cursor: String

    public init(pagesApplied: Int, changesApplied: Int, cursor: String) {
        self.pagesApplied = pagesApplied
        self.changesApplied = changesApplied
        self.cursor = cursor
    }
}

public enum ClientSyncState: Sendable, Equatable {
    case idle
    case syncing
    case caughtUp(cursor: String)
    case failed(message: String)
}
