import Foundation
import KSeFDomain

/// Pulls the durable change feed until the server's high-water mark.
///
/// Invariants:
/// - The cursor advances only after a page is transactionally committed by the
///   store (the store persists data and cursor together).
/// - Cursors are per-organization; callers must pass the active org and ensure
///   the feed request is scoped with `X-KSeF-Organization`.
/// - SSE events never feed data here; they only cause callers to invoke
///   `synchronize(organizationID:)` again. The cursor is the sole
///   synchronization authority.
public actor ClientSyncEngine {
    private let feed: any ChangeFeed
    private let store: any SyncStore
    private let pageLimit: Int
    private var stateContinuations: [UUID: AsyncStream<ClientSyncState>.Continuation] = [:]
    private var currentState: ClientSyncState = .idle

    public init(feed: any ChangeFeed, store: any SyncStore, pageLimit: Int = 200) {
        self.feed = feed
        self.store = store
        self.pageLimit = pageLimit
    }

    public var state: AsyncStream<ClientSyncState> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.yield(currentState)
            stateContinuations[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeContinuation(id) }
            }
        }
    }

    /// Runs one synchronization pass to the high-water mark for `organizationID`.
    /// Safe to call repeatedly; resumes from that org's durable cursor every time.
    public func synchronize(organizationID: OrganizationID) async throws -> SyncOutcome {
        transition(to: .syncing)
        do {
            var cursor = try await store.savedCursor(for: organizationID)
            var pagesApplied = 0
            var changesApplied = 0

            while true {
                try Task.checkCancellation()
                let page = try await feed.changes(after: cursor, limit: pageLimit)
                if !page.changes.isEmpty || cursor != page.nextCursor {
                    try await store.apply(page: page, for: organizationID)
                    pagesApplied += 1
                    changesApplied += page.changes.count
                }
                cursor = page.nextCursor
                if page.isCaughtUp { break }
            }

            let finalCursor = cursor ?? ""
            transition(to: .caughtUp(cursor: finalCursor))
            return SyncOutcome(
                pagesApplied: pagesApplied,
                changesApplied: changesApplied,
                cursor: finalCursor
            )
        } catch {
            transition(to: .failed(message: "\(error)"))
            throw error
        }
    }

    private func transition(to newState: ClientSyncState) {
        currentState = newState
        for continuation in stateContinuations.values {
            continuation.yield(newState)
        }
    }

    private func removeContinuation(_ id: UUID) {
        stateContinuations[id] = nil
    }
}
