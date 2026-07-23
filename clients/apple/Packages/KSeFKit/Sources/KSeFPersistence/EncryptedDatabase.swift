import Foundation
import GRDB

/// Owns the encrypted GRDB pool and the schema migrations.
///
/// Key management lives in the app layer; this type only consumes the
/// passphrase bytes handed to it.
public struct EncryptedDatabase: Sendable {
    public let url: URL
    public let pool: DatabasePool

    /// Opens (or creates) the encrypted database file and migrates it.
    public init(url: URL, passphrase: Data) throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            try db.usePassphrase(passphrase)
        }
        let pool = try DatabasePool(path: url.path, configuration: configuration)
        try EncryptedDatabase.migrator.migrate(pool)
        self.url = url
        self.pool = pool
    }

    /// Closes the pool and deletes the database file plus SQLite sidecars.
    /// Design §29: secure cache wipe on remote session/org revocation.
    public func destroy() throws {
        try pool.close()
        try Self.removeFiles(at: url)
    }

    /// Deletes an already-closed database path (and `-wal`/`-shm` sidecars).
    public static func removeFiles(at url: URL) throws {
        let fm = FileManager.default
        for path in [url.path, url.path + "-wal", url.path + "-shm"] {
            if fm.fileExists(atPath: path) {
                try fm.removeItem(atPath: path)
            }
        }
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "invoice_summary") { t in
                t.primaryKey("id", .text)
                t.column("organization_id", .text).notNull().indexed()
                t.column("direction", .text).notNull()
                t.column("counterparty_name", .text).notNull()
                t.column("counterparty_nip", .text)
                t.column("invoice_number", .text).notNull()
                t.column("ksef_number", .text)
                t.column("issue_date", .text).notNull()
                t.column("due_date", .text).indexed()
                t.column("gross_amount", .text).notNull()
                t.column("gross_currency", .text).notNull()
                t.column("open_amount", .text).notNull()
                t.column("open_currency", .text).notNull()
                t.column("payment_state", .text).notNull().indexed()
                t.column("resource_version", .text).notNull()
            }
            try db.create(table: "sync_state") { t in
                t.primaryKey("id", .integer).check { $0 == 1 }
                t.column("cursor", .text).notNull()
            }
            try db.create(table: "pending_action") { t in
                t.primaryKey("id", .text)
                t.column("kind", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("created_at", .datetime).notNull()
            }
            try db.create(table: "stale_resource") { t in
                t.column("resource_type", .text).notNull()
                t.column("resource_id", .text).notNull()
                t.column("resource_version", .text).notNull()
                t.primaryKey(["resource_type", "resource_id"])
            }
            try db.create(virtualTable: "invoice_fts", using: FTS5()) { t in
                t.synchronize(withTable: "invoice_summary")
                t.tokenizer = .unicode61()
                t.column("counterparty_name")
                t.column("invoice_number")
                t.column("ksef_number")
            }
        }
        // ponytail: bank/suggestion resources are not on the change feed yet;
        // v2 caches API-fetched inbox rows with org scoping until sync emits them.
        migrator.registerMigration("v2_reconciliation_cache") { db in
            try db.create(table: "reconciliation_suggestion") { t in
                t.primaryKey("id", .text)
                t.column("organization_id", .text).notNull().indexed()
                t.column("bank_transaction_id", .text).notNull()
                t.column("invoice_id", .text).notNull()
                t.column("confidence", .integer).notNull()
                t.column("engine_version", .text).notNull()
                t.column("features_json", .blob).notNull()
                t.column("proposed_amount", .text)
                t.column("proposed_currency", .text)
                t.column("resource_version", .text).notNull()
            }
        }
        migrator.registerMigration("v3_bank_transaction_cache") { db in
            try db.create(table: "bank_transaction") { t in
                t.primaryKey("id", .text)
                t.column("organization_id", .text).notNull().indexed()
                t.column("booking_date", .text).notNull()
                t.column("amount", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("credit", .boolean).notNull()
                t.column("remittance", .text)
                t.column("counterparty_name", .text)
                t.column("resource_version", .text).notNull()
            }
        }
        // Change-feed cursors are per organization (server feed is org-scoped).
        // ponytail: discard the v1 single global cursor — clients re-sync per org.
        migrator.registerMigration("v4_per_org_sync_cursors") { db in
            try db.drop(table: "sync_state")
            try db.create(table: "sync_state") { t in
                t.primaryKey("organization_id", .text)
                t.column("cursor", .text).notNull()
            }
        }
        // Offline mutation queue (design §19.4). Extends the unused v1 shell.
        migrator.registerMigration("v5_pending_action_queue") { db in
            try db.alter(table: "pending_action") { t in
                t.add(column: "organization_id", .text).notNull().defaults(to: "")
                t.add(column: "idempotency_key", .text).notNull().defaults(to: "")
                t.add(column: "expected_resource_version", .text)
                t.add(column: "status", .text).notNull().defaults(to: "queued")
                t.add(column: "attempt_count", .integer).notNull().defaults(to: 0)
                t.add(column: "last_error_code", .text)
            }
            try db.create(
                index: "pending_action_org_status_created",
                on: "pending_action",
                columns: ["organization_id", "status", "created_at"]
            )
            try db.create(table: "local_note") { t in
                t.primaryKey("id", .text)
                t.column("organization_id", .text).notNull().indexed()
                t.column("invoice_id", .text).notNull().indexed()
                t.column("body", .text).notNull()
                t.column("created_at", .datetime).notNull()
            }
        }
        migrator.registerMigration("v6_bank_available_amount") { db in
            try db.alter(table: "bank_transaction") { t in
                t.add(column: "available_amount", .text)
            }
        }
        // Stale feed hints are tenant-owned. Existing rows predate organization
        // scoping and cannot be attributed safely, so discard and rebuild them.
        migrator.registerMigration("v7_org_scoped_stale_resources") { db in
            try db.drop(table: "stale_resource")
            try db.create(table: "stale_resource") { t in
                t.column("organization_id", .text).notNull()
                t.column("resource_type", .text).notNull()
                t.column("resource_id", .text).notNull()
                t.column("resource_version", .text).notNull()
                t.primaryKey(["organization_id", "resource_type", "resource_id"])
            }
        }
        return migrator
    }
}
