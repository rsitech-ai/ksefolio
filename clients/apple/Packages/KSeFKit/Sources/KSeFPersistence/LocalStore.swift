import Foundation
import GRDB
import KSeFDomain
import KSeFSync

public enum PersistenceError: Error, Equatable {
    /// A stored row contained a monetary value that no longer parses.
    case corruptStoredMoney(invoiceID: String)
    /// Change-feed suggestion upsert lacked organizationID and none was supplied.
    case suggestionMissingOrganization(suggestionID: String)
    /// A tenant-scoped change contained a payload belonging to another organization.
    case resourceOrganizationMismatch(
        resourceType: String,
        resourceID: String,
        expectedOrganizationID: String,
        actualOrganizationID: String
    )
    /// A change envelope and its decoded payload named different resources.
    case resourceIDMismatch(
        resourceType: String,
        envelopeResourceID: String,
        payloadResourceID: String
    )
    /// A pending_action row failed to decode.
    case corruptPendingAction(id: String)
}

/// Counts of rows removed by a retention prune (design §18 / client policy).
public struct CachePruneResult: Sendable, Equatable {
    public let invoices: Int
    public let bankTransactions: Int
    public let suggestions: Int

    public init(invoices: Int, bankTransactions: Int, suggestions: Int) {
        self.invoices = invoices
        self.bankTransactions = bankTransactions
        self.suggestions = suggestions
    }

    public var total: Int { invoices + bankTransactions + suggestions }
}

/// SQLite-backed `SyncStore`. Every `apply(page:)` writes all changes and the
/// new cursor inside one GRDB write transaction, so a crash mid-apply never
/// advances the cursor.
public final class LocalStore: SyncStore, PendingMutationStore {
    private let database: EncryptedDatabase
    private var pool: DatabasePool { database.pool }

    public init(database: EncryptedDatabase) {
        self.database = database
    }

    /// Closes the pool and deletes the encrypted file (remote wipe / §29).
    public func destroyEncryptedStore() throws {
        try database.destroy()
    }

    // MARK: - SyncStore

    public func savedCursor(for organizationID: OrganizationID) async throws -> String? {
        try await pool.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT cursor FROM sync_state WHERE organization_id = ?",
                arguments: [organizationID.rawValue]
            )
        }
    }

    public func apply(page: ChangePage, for organizationID: OrganizationID) async throws {
        try await pool.write { db in
            for change in page.changes {
                try LocalStore.apply(change, for: organizationID, in: db)
            }
            try db.execute(
                sql: """
                    INSERT INTO sync_state (organization_id, cursor) VALUES (?, ?)
                    ON CONFLICT(organization_id) DO UPDATE SET cursor = excluded.cursor
                    """,
                arguments: [organizationID.rawValue, page.nextCursor]
            )
        }
    }

    private static func apply(
        _ change: ResourceChange,
        for organizationID: OrganizationID,
        in db: Database
    ) throws {
        switch change.operation {
        case .delete:
            switch change.resourceType {
            case "invoice":
                try db.execute(
                    sql: "DELETE FROM invoice_summary WHERE organization_id = ? AND id = ?",
                    arguments: [organizationID.rawValue, change.resourceID]
                )
            case "bankTransaction":
                try db.execute(
                    sql: "DELETE FROM bank_transaction WHERE organization_id = ? AND id = ?",
                    arguments: [organizationID.rawValue, change.resourceID]
                )
            case "suggestion":
                try db.execute(
                    sql: """
                        DELETE FROM reconciliation_suggestion
                        WHERE organization_id = ? AND id = ?
                        """,
                    arguments: [organizationID.rawValue, change.resourceID]
                )
            default:
                break
            }
            try db.execute(
                sql: """
                    DELETE FROM stale_resource
                    WHERE organization_id = ? AND resource_type = ? AND resource_id = ?
                    """,
                arguments: [
                    organizationID.rawValue,
                    change.resourceType,
                    change.resourceID,
                ]
            )
        case .upsert:
            guard let payload = change.payload else {
                try markStale(change, organizationID: organizationID, in: db)
                return
            }
            switch change.resourceType {
            case "invoice":
                let summary = try JSONDecoder().decode(InvoiceSummary.self, from: payload)
                try requireResourceID(summary.id.rawValue, change: change)
                try requireOrganization(
                    summary.organizationID,
                    expected: organizationID,
                    change: change
                )
                try upsert(summary, in: db)
                try clearStale(change, organizationID: organizationID, in: db)
            case "bankTransaction":
                let summary = try JSONDecoder().decode(BankTransactionSummary.self, from: payload)
                try requireResourceID(summary.id.rawValue, change: change)
                try requireOrganization(
                    summary.organizationID,
                    expected: organizationID,
                    change: change
                )
                try upsert(summary, in: db)
                try clearStale(change, organizationID: organizationID, in: db)
            case "suggestion":
                let suggestion = try JSONDecoder().decode(ReconciliationSuggestion.self, from: payload)
                try requireResourceID(suggestion.id.rawValue, change: change)
                guard let payloadOrganizationID = suggestion.organizationID else {
                    throw PersistenceError.suggestionMissingOrganization(
                        suggestionID: suggestion.id.rawValue
                    )
                }
                try requireOrganization(
                    payloadOrganizationID,
                    expected: organizationID,
                    change: change
                )
                try upsert(suggestion, organizationID: organizationID, in: db)
                try clearStale(change, organizationID: organizationID, in: db)
            default:
                // ponytail: unknown resource types stay stale until a local table exists.
                try markStale(change, organizationID: organizationID, in: db)
            }
        }
    }

    private static func requireOrganization(
        _ actual: OrganizationID,
        expected: OrganizationID,
        change: ResourceChange
    ) throws {
        try requireOrganization(
            actual,
            expected: expected,
            resourceType: change.resourceType,
            resourceID: change.resourceID
        )
    }

    private static func requireOrganization(
        _ actual: OrganizationID,
        expected: OrganizationID,
        resourceType: String,
        resourceID: String
    ) throws {
        guard actual == expected else {
            throw PersistenceError.resourceOrganizationMismatch(
                resourceType: resourceType,
                resourceID: resourceID,
                expectedOrganizationID: expected.rawValue,
                actualOrganizationID: actual.rawValue
            )
        }
    }

    private static func requireResourceID(
        _ payloadResourceID: String,
        change: ResourceChange
    ) throws {
        guard payloadResourceID == change.resourceID else {
            throw PersistenceError.resourceIDMismatch(
                resourceType: change.resourceType,
                envelopeResourceID: change.resourceID,
                payloadResourceID: payloadResourceID
            )
        }
    }

    private static func markStale(
        _ change: ResourceChange,
        organizationID: OrganizationID,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
                INSERT INTO stale_resource (
                    organization_id, resource_type, resource_id, resource_version
                )
                VALUES (?, ?, ?, ?)
                ON CONFLICT(organization_id, resource_type, resource_id)
                DO UPDATE SET resource_version = excluded.resource_version
                """,
            arguments: [
                organizationID.rawValue,
                change.resourceType,
                change.resourceID,
                change.resourceVersion,
            ]
        )
    }

    private static func clearStale(
        _ change: ResourceChange,
        organizationID: OrganizationID,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
                DELETE FROM stale_resource
                WHERE organization_id = ? AND resource_type = ? AND resource_id = ?
                """,
            arguments: [
                organizationID.rawValue,
                change.resourceType,
                change.resourceID,
            ]
        )
    }

    private static func upsert(_ invoice: InvoiceSummary, in db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO invoice_summary (
                    id, organization_id, direction, counterparty_name, counterparty_nip,
                    invoice_number, ksef_number, issue_date, due_date,
                    gross_amount, gross_currency, open_amount, open_currency,
                    payment_state, resource_version
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    organization_id = excluded.organization_id,
                    direction = excluded.direction,
                    counterparty_name = excluded.counterparty_name,
                    counterparty_nip = excluded.counterparty_nip,
                    invoice_number = excluded.invoice_number,
                    ksef_number = excluded.ksef_number,
                    issue_date = excluded.issue_date,
                    due_date = excluded.due_date,
                    gross_amount = excluded.gross_amount,
                    gross_currency = excluded.gross_currency,
                    open_amount = excluded.open_amount,
                    open_currency = excluded.open_currency,
                    payment_state = excluded.payment_state,
                    resource_version = excluded.resource_version
                """,
            arguments: [
                invoice.id.rawValue,
                invoice.organizationID.rawValue,
                invoice.direction.rawValue,
                invoice.counterpartyName,
                invoice.counterpartyNIP,
                invoice.invoiceNumber,
                invoice.ksefNumber,
                invoice.issueDate,
                invoice.dueDate,
                invoice.grossAmount.rawAmount,
                invoice.grossAmount.currency.rawValue,
                invoice.openAmount.rawAmount,
                invoice.openAmount.currency.rawValue,
                invoice.paymentState.rawValue,
                invoice.resourceVersion,
            ]
        )
    }

    private static func upsert(_ bank: BankTransactionSummary, in db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO bank_transaction (
                    id, organization_id, booking_date, amount, currency, credit,
                    remittance, counterparty_name, available_amount, resource_version
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    organization_id = excluded.organization_id,
                    booking_date = excluded.booking_date,
                    amount = excluded.amount,
                    currency = excluded.currency,
                    credit = excluded.credit,
                    remittance = excluded.remittance,
                    counterparty_name = excluded.counterparty_name,
                    available_amount = excluded.available_amount,
                    resource_version = excluded.resource_version
                """,
            arguments: [
                bank.id.rawValue,
                bank.organizationID.rawValue,
                bank.bookingDate,
                bank.amount.rawAmount,
                bank.amount.currency.rawValue,
                bank.credit,
                bank.remittance,
                bank.counterpartyName,
                bank.availableAmount.rawAmount,
                bank.resourceVersion,
            ]
        )
    }

    // MARK: - Queries

    public func invoices(organizationID: OrganizationID) async throws -> [InvoiceSummary] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM invoice_summary
                    WHERE organization_id = ?
                    ORDER BY issue_date DESC, id
                    """,
                arguments: [organizationID.rawValue]
            )
            return try rows.map(LocalStore.summary(from:))
        }
    }

    public func searchInvoices(
        text: String,
        organizationID: OrganizationID
    ) async throws -> [InvoiceSummary] {
        guard let pattern = FTS5Pattern(matchingAllPrefixesIn: text) else { return [] }
        return try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT invoice_summary.* FROM invoice_summary
                    JOIN invoice_fts ON invoice_fts.rowid = invoice_summary.rowid
                    WHERE invoice_fts MATCH ? AND invoice_summary.organization_id = ?
                    ORDER BY rank
                    """,
                arguments: [pattern, organizationID.rawValue]
            )
            return try rows.map(LocalStore.summary(from:))
        }
    }

    public func invoice(
        id: InvoiceID,
        organizationID: OrganizationID
    ) async throws -> InvoiceSummary? {
        try await pool.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM invoice_summary WHERE organization_id = ? AND id = ?",
                arguments: [organizationID.rawValue, id.rawValue]
            ).map(LocalStore.summary(from:))
        }
    }

    public func bankTransactions(organizationID: OrganizationID) async throws -> [BankTransactionSummary] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM bank_transaction
                    WHERE organization_id = ?
                    ORDER BY booking_date DESC, id
                    """,
                arguments: [organizationID.rawValue]
            )
            return try rows.map(LocalStore.bankTransaction(from:))
        }
    }

    // MARK: - Reconciliation cache (change feed + optional API force-refresh)

    /// Force-refresh path: replace org-scoped pending suggestions from the inbox API.
    public func replaceSuggestions(
        _ suggestions: [ReconciliationSuggestion],
        organizationID: OrganizationID
    ) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "DELETE FROM reconciliation_suggestion WHERE organization_id = ?",
                arguments: [organizationID.rawValue]
            )
            for suggestion in suggestions {
                if let payloadOrganizationID = suggestion.organizationID {
                    try LocalStore.requireOrganization(
                        payloadOrganizationID,
                        expected: organizationID,
                        resourceType: "suggestion",
                        resourceID: suggestion.id.rawValue
                    )
                }
                try LocalStore.upsert(suggestion, organizationID: organizationID, in: db)
            }
        }
    }

    public func suggestions(organizationID: OrganizationID) async throws -> [ReconciliationSuggestion] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM reconciliation_suggestion
                    WHERE organization_id = ?
                    ORDER BY confidence DESC, id
                    """,
                arguments: [organizationID.rawValue]
            )
            return try rows.map(LocalStore.suggestion(from:))
        }
    }

    public func removeSuggestion(
        id: SuggestionID,
        organizationID: OrganizationID
    ) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    DELETE FROM reconciliation_suggestion
                    WHERE organization_id = ? AND id = ?
                    """,
                arguments: [organizationID.rawValue, id.rawValue]
            )
        }
    }

    // MARK: - Cache retention (client_policy.cacheRetentionDays)

    /// Drops invoice / bank / suggestion rows older than `retentionDays`
    /// relative to `asOf`. Invoices use `issue_date`, banks `booking_date`;
    /// suggestions are pruned when either linked row is past retention.
    /// ISO `yyyy-MM-dd` strings compare lexicographically.
    @discardableResult
    public func pruneExpiredCache(
        organizationID: OrganizationID,
        retentionDays: Int,
        asOf: Date = Date()
    ) async throws -> CachePruneResult {
        guard retentionDays > 0 else {
            return CachePruneResult(invoices: 0, bankTransactions: 0, suggestions: 0)
        }
        let cutoff = Self.isoDateString(asOf: asOf, daysBack: retentionDays)
        let org = organizationID.rawValue
        return try await pool.write { db in
            try db.execute(
                sql: """
                    DELETE FROM reconciliation_suggestion
                    WHERE organization_id = ?
                      AND (
                        invoice_id IN (
                            SELECT id FROM invoice_summary
                            WHERE organization_id = ? AND issue_date < ?
                        )
                        OR bank_transaction_id IN (
                            SELECT id FROM bank_transaction
                            WHERE organization_id = ? AND booking_date < ?
                        )
                      )
                    """,
                arguments: [org, org, cutoff, org, cutoff]
            )
            let suggestions = db.changesCount
            try db.execute(
                sql: """
                    DELETE FROM invoice_summary
                    WHERE organization_id = ? AND issue_date < ?
                    """,
                arguments: [org, cutoff]
            )
            let invoices = db.changesCount
            try db.execute(
                sql: """
                    DELETE FROM bank_transaction
                    WHERE organization_id = ? AND booking_date < ?
                    """,
                arguments: [org, cutoff]
            )
            let banks = db.changesCount
            return CachePruneResult(
                invoices: invoices,
                bankTransactions: banks,
                suggestions: suggestions
            )
        }
    }

    /// Removes all org-scoped cache rows (organizationRemoved path).
    public func wipeOrganization(_ organizationID: OrganizationID) async throws {
        let org = organizationID.rawValue
        try await pool.write { db in
            try db.execute(
                sql: "DELETE FROM stale_resource WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM reconciliation_suggestion WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM invoice_summary WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM bank_transaction WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM sync_state WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM pending_action WHERE organization_id = ?",
                arguments: [org]
            )
            try db.execute(
                sql: "DELETE FROM local_note WHERE organization_id = ?",
                arguments: [org]
            )
        }
    }

    private static func isoDateString(asOf: Date, daysBack: Int) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let cutoff = calendar.date(byAdding: .day, value: -daysBack, to: asOf) ?? asOf
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: cutoff)
    }

    // MARK: - PendingMutationStore (offline queue)

    public func insert(_ mutation: PendingMutation) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    INSERT INTO pending_action (
                        id, organization_id, kind, payload, idempotency_key,
                        expected_resource_version, created_at, status,
                        attempt_count, last_error_code
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    mutation.id.uuidString,
                    mutation.organizationID.rawValue,
                    mutation.kind.rawValue,
                    mutation.payload,
                    mutation.idempotencyKey.uuidString,
                    mutation.expectedResourceVersion,
                    mutation.createdAt,
                    mutation.status.rawValue,
                    mutation.attemptCount,
                    mutation.lastErrorCode,
                ]
            )
        }
    }

    public func update(_ mutation: PendingMutation) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE pending_action SET
                        status = ?,
                        attempt_count = ?,
                        last_error_code = ?,
                        expected_resource_version = ?,
                        payload = ?
                    WHERE id = ?
                    """,
                arguments: [
                    mutation.status.rawValue,
                    mutation.attemptCount,
                    mutation.lastErrorCode,
                    mutation.expectedResourceVersion,
                    mutation.payload,
                    mutation.id.uuidString,
                ]
            )
        }
    }

    public func delete(id: UUID) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "DELETE FROM pending_action WHERE id = ?",
                arguments: [id.uuidString]
            )
        }
    }

    public func mutation(id: UUID) async throws -> PendingMutation? {
        try await pool.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM pending_action WHERE id = ?",
                arguments: [id.uuidString]
            ).map(LocalStore.pendingMutation(from:))
        }
    }

    public func drainable(organizationID: OrganizationID) async throws -> [PendingMutation] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM pending_action
                    WHERE organization_id = ?
                      AND status IN ('queued', 'submitting', 'failed')
                    ORDER BY created_at ASC, id ASC
                    """,
                arguments: [organizationID.rawValue]
            )
            return try rows.map(LocalStore.pendingMutation(from:))
        }
    }

    public func pendingCount(organizationID: OrganizationID) async throws -> Int {
        try await pool.read { db in
            try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM pending_action
                    WHERE organization_id = ?
                      AND status IN ('queued', 'submitting', 'failed', 'conflict')
                    """,
                arguments: [organizationID.rawValue]
            ) ?? 0
        }
    }

    public func mutations(organizationID: OrganizationID) async throws -> [PendingMutation] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM pending_action
                    WHERE organization_id = ?
                    ORDER BY created_at ASC, id ASC
                    """,
                arguments: [organizationID.rawValue]
            )
            return try rows.map(LocalStore.pendingMutation(from:))
        }
    }

    public func acceptLocalNote(
        idempotencyKey: UUID,
        organizationID: OrganizationID,
        invoiceID: InvoiceID,
        body: String,
        createdAt: Date
    ) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    INSERT INTO local_note
                        (id, organization_id, invoice_id, body, created_at)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO NOTHING
                    """,
                arguments: [
                    idempotencyKey.uuidString,
                    organizationID.rawValue,
                    invoiceID.rawValue,
                    body,
                    createdAt,
                ]
            )
        }
    }

    public func localNotes(
        organizationID: OrganizationID,
        invoiceID: InvoiceID
    ) async throws -> [(id: String, body: String, createdAt: Date)] {
        try await pool.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, body, created_at FROM local_note
                    WHERE organization_id = ? AND invoice_id = ?
                    ORDER BY created_at ASC
                    """,
                arguments: [organizationID.rawValue, invoiceID.rawValue]
            )
            return rows.map { row in
                (id: row["id"], body: row["body"], createdAt: row["created_at"])
            }
        }
    }

    private static func pendingMutation(from row: Row) throws -> PendingMutation {
        guard
            let id = UUID(uuidString: row["id"]),
            let idempotencyKey = UUID(uuidString: row["idempotency_key"]),
            let kind = PendingMutationKind(rawValue: row["kind"]),
            let status = PendingMutationStatus(rawValue: row["status"])
        else {
            throw PersistenceError.corruptPendingAction(id: row["id"])
        }
        return PendingMutation(
            id: id,
            organizationID: OrganizationID(rawValue: row["organization_id"]),
            kind: kind,
            payload: row["payload"],
            idempotencyKey: idempotencyKey,
            expectedResourceVersion: row["expected_resource_version"],
            createdAt: row["created_at"],
            status: status,
            attemptCount: row["attempt_count"],
            lastErrorCode: row["last_error_code"]
        )
    }

    private static func upsert(
        _ suggestion: ReconciliationSuggestion,
        organizationID: OrganizationID,
        in db: Database
    ) throws {
        let featuresJSON = try JSONEncoder().encode(suggestion.features)
        try db.execute(
            sql: """
                INSERT INTO reconciliation_suggestion (
                    id, organization_id, bank_transaction_id, invoice_id,
                    confidence, engine_version, features_json,
                    proposed_amount, proposed_currency, resource_version
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    organization_id = excluded.organization_id,
                    bank_transaction_id = excluded.bank_transaction_id,
                    invoice_id = excluded.invoice_id,
                    confidence = excluded.confidence,
                    engine_version = excluded.engine_version,
                    features_json = excluded.features_json,
                    proposed_amount = excluded.proposed_amount,
                    proposed_currency = excluded.proposed_currency,
                    resource_version = excluded.resource_version
                """,
            arguments: [
                suggestion.id.rawValue,
                organizationID.rawValue,
                suggestion.bankTransactionID.rawValue,
                suggestion.invoiceID.rawValue,
                suggestion.confidence,
                suggestion.engineVersion,
                featuresJSON,
                suggestion.proposedAmount?.rawAmount,
                suggestion.proposedAmount?.currency.rawValue,
                suggestion.resourceVersion,
            ]
        )
    }

    private static func suggestion(from row: Row) throws -> ReconciliationSuggestion {
        let featuresData: Data = row["features_json"]
        let features = (try? JSONDecoder().decode([FeatureContribution].self, from: featuresData)) ?? []
        let proposed: Money?
        if let amount: String = row["proposed_amount"],
           let currency: String = row["proposed_currency"]
        {
            proposed = Money(rawAmount: amount, currency: CurrencyCode(rawValue: currency))
        } else {
            proposed = nil
        }
        return ReconciliationSuggestion(
            id: SuggestionID(rawValue: row["id"]),
            organizationID: OrganizationID(rawValue: row["organization_id"]),
            bankTransactionID: BankTransactionID(rawValue: row["bank_transaction_id"]),
            invoiceID: InvoiceID(rawValue: row["invoice_id"]),
            confidence: row["confidence"],
            engineVersion: row["engine_version"],
            features: features,
            proposedAmount: proposed,
            resourceVersion: row["resource_version"]
        )
    }

    private static func bankTransaction(from row: Row) throws -> BankTransactionSummary {
        let id: String = row["id"]
        guard
            let amount = Money(
                rawAmount: row["amount"],
                currency: CurrencyCode(rawValue: row["currency"])
            )
        else {
            throw PersistenceError.corruptStoredMoney(invoiceID: id)
        }
        let availableRaw: String = row["available_amount"] ?? amount.rawAmount
        let available = Money(
            rawAmount: availableRaw,
            currency: CurrencyCode(rawValue: row["currency"])
        ) ?? amount
        return BankTransactionSummary(
            id: BankTransactionID(rawValue: id),
            organizationID: OrganizationID(rawValue: row["organization_id"]),
            bookingDate: row["booking_date"],
            amount: amount,
            availableAmount: available,
            credit: row["credit"],
            remittance: row["remittance"],
            counterpartyName: row["counterparty_name"],
            resourceVersion: row["resource_version"]
        )
    }

    private static func summary(from row: Row) throws -> InvoiceSummary {
        let id: String = row["id"]
        guard
            let gross = Money(
                rawAmount: row["gross_amount"],
                currency: CurrencyCode(rawValue: row["gross_currency"])
            ),
            let open = Money(
                rawAmount: row["open_amount"],
                currency: CurrencyCode(rawValue: row["open_currency"])
            )
        else {
            throw PersistenceError.corruptStoredMoney(invoiceID: id)
        }
        return InvoiceSummary(
            id: InvoiceID(rawValue: id),
            organizationID: OrganizationID(rawValue: row["organization_id"]),
            direction: InvoiceDirection(rawValue: row["direction"]),
            counterpartyName: row["counterparty_name"],
            counterpartyNIP: row["counterparty_nip"],
            invoiceNumber: row["invoice_number"],
            ksefNumber: row["ksef_number"],
            issueDate: row["issue_date"],
            dueDate: row["due_date"],
            grossAmount: gross,
            openAmount: open,
            paymentState: PaymentState(rawValue: row["payment_state"]),
            resourceVersion: row["resource_version"]
        )
    }
}
