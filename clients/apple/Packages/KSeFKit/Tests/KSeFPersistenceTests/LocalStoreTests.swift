import Foundation
import GRDB
import Testing

import KSeFDomain
import KSeFSync
import KSeFTestSupport

@testable import KSeFPersistence

private func makeDatabase(
    passphrase: Data = randomPassphrase()
) throws -> (database: EncryptedDatabase, url: URL, passphrase: Data) {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ksef-test-\(UUID().uuidString).sqlite")
    let database = try EncryptedDatabase(url: url, passphrase: passphrase)
    return (database, url, passphrase)
}

private func randomPassphrase() -> Data {
    Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
}

private func upsertChange(
    sequence: Int64,
    invoice: InvoiceSummary
) throws -> ResourceChange {
    ResourceChange(
        sequence: sequence,
        resourceType: "invoice",
        resourceID: invoice.id.rawValue,
        operation: .upsert,
        resourceVersion: invoice.resourceVersion,
        payload: try JSONEncoder().encode(invoice)
    )
}

@Suite struct EncryptedDatabaseTests {
    @Test func migrationCreatesSchema() throws {
        let (database, _, _) = try makeDatabase()
        let tables = try database.pool.read { db in
            try String.fetchAll(
                db, sql: "SELECT name FROM sqlite_master WHERE type IN ('table','view')"
            )
        }
        for expected in [
            "invoice_summary", "sync_state", "pending_action", "stale_resource",
            "reconciliation_suggestion", "bank_transaction", "local_note",
        ] {
            #expect(tables.contains(expected), "missing table \(expected)")
        }
        let ftsExists = try database.pool.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE name = 'invoice_fts')"
            ) ?? false
        }
        #expect(ftsExists)
    }

    @Test func reopeningWithWrongPassphraseFails() throws {
        let (_, url, _) = try makeDatabase()
        #expect(throws: (any Error).self) {
            _ = try EncryptedDatabase(url: url, passphrase: randomPassphrase())
        }
    }

    @Test func reopeningWithSamePassphraseSucceeds() throws {
        let (first, url, passphrase) = try makeDatabase()
        try first.pool.close()
        let reopened = try EncryptedDatabase(url: url, passphrase: passphrase)
        let count = try reopened.pool.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM invoice_summary") ?? -1
        }
        #expect(count == 0)
    }
}

@Suite struct LocalStoreTests {
    private let demoOrg = OrganizationID(rawValue: "org-demo")

    @Test func appliesPageAndCursorTogether() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let invoiceA = SyntheticFixtures.invoice(id: "inv-1")
        let invoiceB = SyntheticFixtures.invoice(id: "inv-2", counterparty: "Beta Handel SA")
        let page = ChangePage(
            changes: [
                try upsertChange(sequence: 1, invoice: invoiceA),
                try upsertChange(sequence: 2, invoice: invoiceB),
            ],
            nextCursor: "2",
            highWaterMark: "2"
        )

        #expect(try await store.savedCursor(for: demoOrg) == nil)
        try await store.apply(page: page, for: demoOrg)

        #expect(try await store.savedCursor(for: demoOrg) == "2")
        let stored = try await store.invoices(organizationID: demoOrg)
        #expect(stored.count == 2)
        #expect(
            try await store.invoice(id: invoiceA.id, organizationID: demoOrg) == invoiceA
        )
    }

    @Test func cursorsAreIsolatedPerOrganization() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let pageA = ChangePage(changes: [], nextCursor: "cur-a", highWaterMark: "cur-a")
        let pageB = ChangePage(changes: [], nextCursor: "cur-b", highWaterMark: "cur-b")

        try await store.apply(page: pageA, for: orgA)
        try await store.apply(page: pageB, for: orgB)

        #expect(try await store.savedCursor(for: orgA) == "cur-a")
        #expect(try await store.savedCursor(for: orgB) == "cur-b")

        try await store.apply(
            page: ChangePage(changes: [], nextCursor: "cur-a-2", highWaterMark: "cur-a-2"),
            for: orgA
        )
        #expect(try await store.savedCursor(for: orgA) == "cur-a-2")
        #expect(try await store.savedCursor(for: orgB) == "cur-b")
    }

    @Test func invoiceLookupIsOrganizationScoped() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let otherOrg = OrganizationID(rawValue: "org-other")
        let invoice = SyntheticFixtures.invoice(id: "inv-scoped")

        try await store.apply(
            page: ChangePage(
                changes: [try upsertChange(sequence: 1, invoice: invoice)],
                nextCursor: "1",
                highWaterMark: "1"
            ),
            for: demoOrg
        )

        #expect(
            try await store.invoice(id: invoice.id, organizationID: demoOrg) == invoice
        )
        #expect(
            try await store.invoice(id: invoice.id, organizationID: otherOrg) == nil
        )
    }

    @Test func changeFeedRejectsInvoiceFromAnotherOrganizationAndPreservesCursor() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let otherOrg = OrganizationID(rawValue: "org-other")
        let invoice = SyntheticFixtures.invoice(id: "inv-wrong-org")
        let page = ChangePage(
            changes: [try upsertChange(sequence: 1, invoice: invoice)],
            nextCursor: "1",
            highWaterMark: "1"
        )

        await #expect(
            throws: PersistenceError.resourceOrganizationMismatch(
                resourceType: "invoice",
                resourceID: invoice.id.rawValue,
                expectedOrganizationID: otherOrg.rawValue,
                actualOrganizationID: demoOrg.rawValue
            )
        ) {
            try await store.apply(page: page, for: otherOrg)
        }
        #expect(try await store.savedCursor(for: otherOrg) == nil)
        #expect(try await store.invoices(organizationID: demoOrg).isEmpty)
        #expect(try await store.invoices(organizationID: otherOrg).isEmpty)
    }

    @Test func changeFeedRejectsMismatchedResourceIDAndPreservesCursor() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let invoice = SyntheticFixtures.invoice(id: "payload-invoice")
        let change = ResourceChange(
            sequence: 1,
            resourceType: "invoice",
            resourceID: "envelope-invoice",
            operation: .upsert,
            resourceVersion: invoice.resourceVersion,
            payload: try JSONEncoder().encode(invoice)
        )

        await #expect(
            throws: PersistenceError.resourceIDMismatch(
                resourceType: "invoice",
                envelopeResourceID: change.resourceID,
                payloadResourceID: invoice.id.rawValue
            )
        ) {
            try await store.apply(
                page: ChangePage(
                    changes: [change],
                    nextCursor: "1",
                    highWaterMark: "1"
                ),
                for: demoOrg
            )
        }
        #expect(try await store.savedCursor(for: demoOrg) == nil)
        #expect(try await store.invoices(organizationID: demoOrg).isEmpty)
    }

    @Test func deleteOnlyRemovesRowsFromTheChangeFeedOrganization() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let otherOrg = OrganizationID(rawValue: "org-other")
        let invoice = SyntheticFixtures.invoice(id: "inv-delete-scope")

        try await store.apply(
            page: ChangePage(
                changes: [try upsertChange(sequence: 1, invoice: invoice)],
                nextCursor: "1",
                highWaterMark: "1"
            ),
            for: demoOrg
        )
        try await store.apply(
            page: ChangePage(
                changes: [
                    ResourceChange(
                        sequence: 1,
                        resourceType: "invoice",
                        resourceID: invoice.id.rawValue,
                        operation: .delete,
                        resourceVersion: "v2"
                    )
                ],
                nextCursor: "1",
                highWaterMark: "1"
            ),
            for: otherOrg
        )

        #expect(
            try await store.invoice(id: invoice.id, organizationID: demoOrg) == invoice
        )
    }

    @Test func staleResourcesAreIsolatedPerOrganization() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let otherOrg = OrganizationID(rawValue: "org-other")
        let change = ResourceChange(
            sequence: 1,
            resourceType: "futureResource",
            resourceID: "shared-id",
            operation: .upsert,
            resourceVersion: "v1"
        )

        try await store.apply(
            page: ChangePage(changes: [change], nextCursor: "1", highWaterMark: "1"),
            for: demoOrg
        )
        try await store.apply(
            page: ChangePage(changes: [change], nextCursor: "1", highWaterMark: "1"),
            for: otherOrg
        )

        let organizations = try await database.pool.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT organization_id FROM stale_resource
                    WHERE resource_type = ? AND resource_id = ?
                    ORDER BY organization_id
                    """,
                arguments: [change.resourceType, change.resourceID]
            )
        }
        #expect(organizations == [demoOrg.rawValue, otherOrg.rawValue].sorted())
    }

    @Test func localNoteAcceptanceIsIdempotentForOneAttempt() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let key = UUID()
        let invoiceID = InvoiceID(rawValue: "inv-note")
        let createdAt = Date(timeIntervalSince1970: 1_774_435_200)

        try await store.acceptLocalNote(
            idempotencyKey: key,
            organizationID: demoOrg,
            invoiceID: invoiceID,
            body: "persist once",
            createdAt: createdAt
        )
        try await store.acceptLocalNote(
            idempotencyKey: key,
            organizationID: demoOrg,
            invoiceID: invoiceID,
            body: "persist once",
            createdAt: createdAt
        )

        let notes = try await store.localNotes(
            organizationID: demoOrg,
            invoiceID: invoiceID
        )
        #expect(notes.map(\.id) == [key.uuidString])
        #expect(notes.map(\.body) == ["persist once"])
    }

    @Test func invalidPayloadRollsBackWholePage() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let first = ChangePage(
            changes: [try upsertChange(sequence: 1, invoice: SyntheticFixtures.invoice(id: "inv-1"))],
            nextCursor: "1",
            highWaterMark: "1"
        )
        try await store.apply(page: first, for: demoOrg)

        let goodInvoice = SyntheticFixtures.invoice(id: "inv-2")
        let badPage = ChangePage(
            changes: [
                try upsertChange(sequence: 2, invoice: goodInvoice),
                ResourceChange(
                    sequence: 3,
                    resourceType: "invoice",
                    resourceID: "inv-3",
                    operation: .upsert,
                    resourceVersion: "v1",
                    payload: Data(#"{"id":"inv-3"}"#.utf8)
                ),
            ],
            nextCursor: "3",
            highWaterMark: "3"
        )

        await #expect(throws: DecodingError.self) {
            try await store.apply(page: badPage, for: demoOrg)
        }
        #expect(try await store.savedCursor(for: demoOrg) == "1")
        #expect(
            try await store.invoice(id: goodInvoice.id, organizationID: demoOrg) == nil
        )
    }

    @Test func deleteRemovesRowAndPayloadlessChangeIsStale() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let invoice = SyntheticFixtures.invoice(id: "inv-1")
        try await store.apply(
            page: ChangePage(
                changes: [try upsertChange(sequence: 1, invoice: invoice)],
                nextCursor: "1",
                highWaterMark: "1"
            ),
            for: demoOrg
        )

        try await store.apply(
            page: ChangePage(
                changes: [
                    ResourceChange(
                        sequence: 2,
                        resourceType: "invoice",
                        resourceID: "inv-1",
                        operation: .delete,
                        resourceVersion: "v2"
                    ),
                    ResourceChange(
                        sequence: 3,
                        resourceType: "invoice",
                        resourceID: "inv-9",
                        operation: .upsert,
                        resourceVersion: "v7"
                    ),
                ],
                nextCursor: "3",
                highWaterMark: "3"
            ),
            for: demoOrg
        )

        #expect(
            try await store.invoice(id: invoice.id, organizationID: demoOrg) == nil
        )
        let stale = try database.pool.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM stale_resource")
        }
        #expect(stale.count == 1)
        let row = try #require(stale.first)
        #expect(row["resource_id"] as String == "inv-9")
        #expect(row["resource_version"] as String == "v7")
    }

    @Test func searchFindsByCounterpartyPrefix() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let organizationID = OrganizationID(rawValue: "org-demo")
        try await store.apply(
            page: ChangePage(
                changes: [
                    try upsertChange(
                        sequence: 1,
                        invoice: SyntheticFixtures.invoice(
                            id: "inv-alpha", counterparty: "Testowa Firma Sp. z o.o."
                        )
                    ),
                    try upsertChange(
                        sequence: 2,
                        invoice: SyntheticFixtures.invoice(
                            id: "inv-beta", counterparty: "Beta Handel SA"
                        )
                    ),
                ],
                nextCursor: "2",
                highWaterMark: "2"
            ),
            for: demoOrg
        )

        let byPrefix = try await store.searchInvoices(
            text: "Testo", organizationID: organizationID
        )
        #expect(byPrefix.map(\.id.rawValue) == ["inv-alpha"])

        let byNumber = try await store.searchInvoices(
            text: "FV/2026/inv-beta", organizationID: organizationID
        )
        #expect(byNumber.map(\.id.rawValue) == ["inv-beta"])

        let miss = try await store.searchInvoices(
            text: "Gamma", organizationID: organizationID
        )
        #expect(miss.isEmpty)
    }

    @Test func cachesReconciliationSuggestionsPerOrganization() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let suggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            bankTransactionID: BankTransactionID(rawValue: "btx-1"),
            invoiceID: InvoiceID(rawValue: "inv-1"),
            confidence: 90,
            engineVersion: "v1",
            features: [FeatureContribution(code: "EXACT_OPEN_AMOUNT", points: 30)],
            proposedAmount: Money(rawAmount: "100.00", currency: .pln),
            resourceVersion: "1"
        )

        try await store.replaceSuggestions([suggestion], organizationID: orgA)
        #expect(try await store.suggestions(organizationID: orgA).count == 1)
        #expect(try await store.suggestions(organizationID: orgB).isEmpty)

        try await store.removeSuggestion(id: suggestion.id, organizationID: orgA)
        #expect(try await store.suggestions(organizationID: orgA).isEmpty)
    }

    @Test func replacingSuggestionsRejectsExplicitForeignOrganization() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let suggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-foreign"),
            organizationID: orgB,
            bankTransactionID: BankTransactionID(rawValue: "btx-1"),
            invoiceID: InvoiceID(rawValue: "inv-1"),
            confidence: 90,
            engineVersion: "v1",
            resourceVersion: "1"
        )

        await #expect(
            throws: PersistenceError.resourceOrganizationMismatch(
                resourceType: "suggestion",
                resourceID: suggestion.id.rawValue,
                expectedOrganizationID: orgA.rawValue,
                actualOrganizationID: orgB.rawValue
            )
        ) {
            try await store.replaceSuggestions([suggestion], organizationID: orgA)
        }
        #expect(try await store.suggestions(organizationID: orgA).isEmpty)
        #expect(try await store.suggestions(organizationID: orgB).isEmpty)
    }

    @Test func appliesBankAndSuggestionChangesIdempotently() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let org = OrganizationID(rawValue: "org-demo")
        let amount = try #require(Money(rawAmount: "123.45", currency: .pln))
        let bank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-1"),
            organizationID: org,
            bookingDate: "2026-07-01",
            amount: amount,
            credit: true,
            remittance: "FV/1",
            counterpartyName: "Kontrahent",
            resourceVersion: "1"
        )
        let suggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            organizationID: org,
            bankTransactionID: bank.id,
            invoiceID: InvoiceID(rawValue: "inv-1"),
            confidence: 100,
            engineVersion: "v1",
            features: [FeatureContribution(code: "EXACT_OPEN_AMOUNT", points: 30)],
            resourceVersion: "1"
        )
        let page = ChangePage(
            changes: [
                ResourceChange(
                    sequence: 1,
                    resourceType: "bankTransaction",
                    resourceID: bank.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(bank)
                ),
                ResourceChange(
                    sequence: 2,
                    resourceType: "suggestion",
                    resourceID: suggestion.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(suggestion)
                ),
            ],
            nextCursor: "2",
            highWaterMark: "2"
        )

        try await store.apply(page: page, for: org)
        try await store.apply(page: page, for: org) // idempotent re-apply

        #expect(try await store.bankTransactions(organizationID: org).count == 1)
        #expect(try await store.suggestions(organizationID: org).count == 1)
        #expect(try await store.savedCursor(for: org) == "2")

        try await store.apply(
            page: ChangePage(
                changes: [
                    ResourceChange(
                        sequence: 3,
                        resourceType: "suggestion",
                        resourceID: suggestion.id.rawValue,
                        operation: .delete,
                        resourceVersion: "2"
                    ),
                    ResourceChange(
                        sequence: 4,
                        resourceType: "bankTransaction",
                        resourceID: bank.id.rawValue,
                        operation: .delete,
                        resourceVersion: "2"
                    ),
                ],
                nextCursor: "4",
                highWaterMark: "4"
            ),
            for: org
        )
        #expect(try await store.suggestions(organizationID: org).isEmpty)
        #expect(try await store.bankTransactions(organizationID: org).isEmpty)
    }

    @Test func pruneExpiredCacheHonorsRetentionDays() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let org = OrganizationID(rawValue: "org-demo")
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let oldInvoice = SyntheticFixtures.invoice(id: "inv-old", issueDate: "2025-01-01")
        let freshInvoice = SyntheticFixtures.invoice(id: "inv-fresh", issueDate: "2026-07-01")
        let oldBank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-old"),
            organizationID: org,
            bookingDate: "2025-02-01",
            amount: amount,
            credit: true,
            remittance: nil,
            counterpartyName: nil,
            resourceVersion: "1"
        )
        let freshBank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-fresh"),
            organizationID: org,
            bookingDate: "2026-07-10",
            amount: amount,
            credit: true,
            remittance: nil,
            counterpartyName: nil,
            resourceVersion: "1"
        )
        let oldSuggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-old"),
            organizationID: org,
            bankTransactionID: oldBank.id,
            invoiceID: oldInvoice.id,
            confidence: 80,
            engineVersion: "v1",
            resourceVersion: "1"
        )
        let freshSuggestion = ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-fresh"),
            organizationID: org,
            bankTransactionID: freshBank.id,
            invoiceID: freshInvoice.id,
            confidence: 90,
            engineVersion: "v1",
            resourceVersion: "1"
        )
        let page = ChangePage(
            changes: [
                try upsertChange(sequence: 1, invoice: oldInvoice),
                try upsertChange(sequence: 2, invoice: freshInvoice),
                ResourceChange(
                    sequence: 3,
                    resourceType: "bankTransaction",
                    resourceID: oldBank.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(oldBank)
                ),
                ResourceChange(
                    sequence: 4,
                    resourceType: "bankTransaction",
                    resourceID: freshBank.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(freshBank)
                ),
                ResourceChange(
                    sequence: 5,
                    resourceType: "suggestion",
                    resourceID: oldSuggestion.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(oldSuggestion)
                ),
                ResourceChange(
                    sequence: 6,
                    resourceType: "suggestion",
                    resourceID: freshSuggestion.id.rawValue,
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(freshSuggestion)
                ),
            ],
            nextCursor: "6",
            highWaterMark: "6"
        )
        try await store.apply(page: page, for: org)

        let asOf = try #require(
            ISO8601DateFormatter().date(from: "2026-07-21T12:00:00Z")
        )
        let result = try await store.pruneExpiredCache(
            organizationID: org,
            retentionDays: 30,
            asOf: asOf
        )
        #expect(result.invoices == 1)
        #expect(result.bankTransactions == 1)
        #expect(result.suggestions == 1)

        let invoices = try await store.invoices(organizationID: org)
        #expect(invoices.map(\.id.rawValue) == ["inv-fresh"])
        let banks = try await store.bankTransactions(organizationID: org)
        #expect(banks.map(\.id.rawValue) == ["btx-fresh"])
        let suggestions = try await store.suggestions(organizationID: org)
        #expect(suggestions.map(\.id.rawValue) == ["sug-fresh"])
    }

    @Test func destroyEncryptedStoreRemovesDatabaseFile() async throws {
        let (database, url, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let invoice = SyntheticFixtures.invoice(id: "inv-wipe")
        try await store.apply(
            page: ChangePage(
                changes: [try upsertChange(sequence: 1, invoice: invoice)],
                nextCursor: "1",
                highWaterMark: "1"
            ),
            for: demoOrg
        )
        #expect(FileManager.default.fileExists(atPath: url.path))

        try store.destroyEncryptedStore()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: url.path + "-shm"))
    }

    @Test func wipeOrganizationClearsOnlyThatOrg() async throws {
        let (database, _, _) = try makeDatabase()
        let store = LocalStore(database: database)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let pageA = ChangePage(
            changes: [
                ResourceChange(
                    sequence: 1,
                    resourceType: "invoice",
                    resourceID: "inv-a",
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(
                        InvoiceSummary(
                            id: InvoiceID(rawValue: "inv-a"),
                            organizationID: orgA,
                            direction: .receivable,
                            counterpartyName: "A",
                            counterpartyNIP: nil,
                            invoiceNumber: "1",
                            ksefNumber: nil,
                            issueDate: "2026-06-01",
                            dueDate: nil,
                            grossAmount: Money(rawAmount: "1.00", currency: .pln)!,
                            openAmount: Money(rawAmount: "1.00", currency: .pln)!,
                            paymentState: .unpaid,
                            resourceVersion: "1"
                        )
                    )
                ),
                ResourceChange(
                    sequence: 2,
                    resourceType: "futureResource",
                    resourceID: "shared-stale",
                    operation: .upsert,
                    resourceVersion: "1"
                )
            ],
            nextCursor: "2",
            highWaterMark: "2"
        )
        let pageB = ChangePage(
            changes: [
                ResourceChange(
                    sequence: 1,
                    resourceType: "invoice",
                    resourceID: "inv-b",
                    operation: .upsert,
                    resourceVersion: "1",
                    payload: try JSONEncoder().encode(
                        InvoiceSummary(
                            id: InvoiceID(rawValue: "inv-b"),
                            organizationID: orgB,
                            direction: .receivable,
                            counterpartyName: "B",
                            counterpartyNIP: nil,
                            invoiceNumber: "2",
                            ksefNumber: nil,
                            issueDate: "2026-06-01",
                            dueDate: nil,
                            grossAmount: Money(rawAmount: "1.00", currency: .pln)!,
                            openAmount: Money(rawAmount: "1.00", currency: .pln)!,
                            paymentState: .unpaid,
                            resourceVersion: "1"
                        )
                    )
                ),
                ResourceChange(
                    sequence: 2,
                    resourceType: "futureResource",
                    resourceID: "shared-stale",
                    operation: .upsert,
                    resourceVersion: "1"
                )
            ],
            nextCursor: "2",
            highWaterMark: "2"
        )
        try await store.apply(page: pageA, for: orgA)
        try await store.apply(page: pageB, for: orgB)

        try await store.wipeOrganization(orgA)
        #expect(try await store.invoices(organizationID: orgA).isEmpty)
        #expect(try await store.savedCursor(for: orgA) == nil)
        #expect(try await store.invoices(organizationID: orgB).count == 1)
        #expect(try await store.savedCursor(for: orgB) == "2")
        let staleOrganizations = try await database.pool.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT organization_id FROM stale_resource
                    WHERE resource_type = ? AND resource_id = ?
                    ORDER BY organization_id
                    """,
                arguments: ["futureResource", "shared-stale"]
            )
        }
        #expect(staleOrganizations == [orgB.rawValue])
    }

    @Test func pendingActionSurvivesReopenAndDrains() async throws {
        let (database, url, passphrase) = try makeDatabase()
        let store = LocalStore(database: database)
        let org = OrganizationID(rawValue: "org-demo")
        let mutation = PendingMutation(
            organizationID: org,
            kind: .localNote,
            payload: try JSONEncoder().encode(
                LocalNoteMutationPayload(invoiceID: "inv-1", body: "parked")
            ),
            status: .queued
        )
        try await store.insert(mutation)
        try database.pool.close()

        let reopened = try EncryptedDatabase(url: url, passphrase: passphrase)
        let store2 = LocalStore(database: reopened)
        let loaded = try #require(await store2.mutation(id: mutation.id))
        #expect(loaded.status == .queued)
        #expect(loaded.idempotencyKey == mutation.idempotencyKey)

        let submitter = ScriptedMutationSubmitter(behaviors: [])
        let queue = MutationQueue(store: store2, submitter: submitter)
        let outcome = try await queue.drain(organizationID: org)
        #expect(outcome.submitted == 1)
        #expect(try await store2.pendingCount(organizationID: org) == 0)
        let notes = try await store2.localNotes(
            organizationID: org, invoiceID: InvoiceID(rawValue: "inv-1")
        )
        #expect(notes.map(\.body) == ["parked"])
    }
}
