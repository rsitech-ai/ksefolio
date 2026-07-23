import Foundation
import KSeFDomain
import KSeFSync

/// In-memory store with transactional apply semantics and an optional
/// injectable crash, used to prove cursor-atomicity behavior.
public actor InMemorySyncStore: SyncStore {
    public struct SimulatedCrash: Error, Equatable {
        public init() {}
    }

    public private(set) var records: [String: ResourceChange] = [:]
    /// Per-organization durable cursors (mirrors LocalStore `sync_state`).
    public private(set) var cursors: [String: String] = [:]
    public private(set) var applyCount = 0
    /// When set, the Nth apply (1-based) fails AFTER mutating nothing —
    /// modeling a crash before the transaction commits.
    public var crashOnApplyNumber: Int?

    public init() {}

    public func setCrashOnApplyNumber(_ n: Int?) {
        crashOnApplyNumber = n
    }

    public func savedCursor(for organizationID: OrganizationID) async throws -> String? {
        cursors[organizationID.rawValue]
    }

    public func apply(page: ChangePage, for organizationID: OrganizationID) async throws {
        applyCount += 1
        if applyCount == crashOnApplyNumber {
            throw SimulatedCrash()
        }
        // Transaction: stage everything, then commit records and cursor together.
        var staged = records
        for change in page.changes {
            let key = "\(change.resourceType)/\(change.resourceID)"
            switch change.operation {
            case .upsert: staged[key] = change
            case .delete: staged[key] = nil
            }
        }
        records = staged
        cursors[organizationID.rawValue] = page.nextCursor
    }
}

/// Serves a fixed sequence of changes in pages, like the server feed.
public struct ScriptedChangeFeed: ChangeFeed {
    public let allChanges: [ResourceChange]

    public init(allChanges: [ResourceChange]) {
        self.allChanges = allChanges
    }

    public func changes(after cursor: String?, limit: Int) async throws -> ChangePage {
        let afterSequence = cursor.flatMap { Int64($0) } ?? -1
        let pending = allChanges.filter { $0.sequence > afterSequence }
        let page = Array(pending.prefix(limit))
        let nextCursor = page.last.map { String($0.sequence) } ?? (cursor ?? "0")
        let highWaterMark = allChanges.last.map { String($0.sequence) } ?? "0"
        return ChangePage(
            changes: page,
            nextCursor: nextCursor,
            highWaterMark: highWaterMark
        )
    }
}

/// Synthetic fixtures only. These resemble no real business.
public enum SyntheticFixtures {
    public static func invoice(
        id: String,
        direction: InvoiceDirection = .receivable,
        counterparty: String = "Testowa Firma Sp. z o.o.",
        counterpartyNIP: String? = nil,
        ksefNumber: String? = nil,
        gross: String = "1230.00",
        open: String = "1230.00",
        issueDate: String = "2026-06-15",
        dueDate: String? = "2026-07-15",
        state: PaymentState = .unpaid
    ) -> InvoiceSummary {
        InvoiceSummary(
            id: InvoiceID(rawValue: id),
            organizationID: OrganizationID(rawValue: "org-demo"),
            direction: direction,
            counterpartyName: counterparty,
            counterpartyNIP: counterpartyNIP,
            invoiceNumber: "FV/2026/\(id)",
            ksefNumber: ksefNumber,
            issueDate: issueDate,
            dueDate: dueDate,
            grossAmount: Money(rawAmount: gross, currency: .pln)!,
            openAmount: Money(rawAmount: open, currency: .pln)!,
            paymentState: state,
            resourceVersion: "v1"
        )
    }

    public static func changes(count: Int) -> [ResourceChange] {
        (0..<count).map { index in
            ResourceChange(
                sequence: Int64(index + 1),
                resourceType: "invoice",
                resourceID: "inv-\(index + 1)",
                operation: .upsert,
                resourceVersion: "v1"
            )
        }
    }
}
