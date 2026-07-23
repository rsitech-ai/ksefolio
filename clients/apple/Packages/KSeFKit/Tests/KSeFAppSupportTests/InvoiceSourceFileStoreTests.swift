import Foundation
import Testing
import KSeFAppSupport
import KSeFDomain

@Suite struct InvoiceSourceFileStoreTests {
    @Test func storesUnderOrganizationAndInvoiceScope() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payloadA = Data("<Faktura>A</Faktura>".utf8)
        let payloadB = Data("<Faktura>B</Faktura>".utf8)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let invoiceA = InvoiceID(rawValue: "inv-src-1")
        let invoiceB = InvoiceID(rawValue: "inv-src-2")

        let orgAInvoiceA = try InvoiceSourceFileStore.store(
            organizationID: orgA,
            invoiceID: invoiceA,
            data: payloadA,
            suggestedName: "FV/2026/001.xml",
            rootDirectory: root
        )
        let orgAInvoiceB = try InvoiceSourceFileStore.store(
            organizationID: orgA,
            invoiceID: invoiceB,
            data: payloadB,
            suggestedName: "FV/2026/001.xml",
            rootDirectory: root
        )
        let orgBInvoiceA = try InvoiceSourceFileStore.store(
            organizationID: orgB,
            invoiceID: invoiceA,
            data: payloadB,
            suggestedName: "FV/2026/001.xml",
            rootDirectory: root
        )

        #expect(orgAInvoiceA.lastPathComponent == "FV_2026_001.xml")
        #expect(orgAInvoiceA != orgAInvoiceB)
        #expect(orgAInvoiceA != orgBInvoiceA)
        #expect(try Data(contentsOf: orgAInvoiceA) == payloadA)
        #expect(try Data(contentsOf: orgAInvoiceB) == payloadB)
        #expect(try Data(contentsOf: orgBInvoiceA) == payloadB)
    }

    @Test func organizationAndGlobalRemovalDeleteOnlyIntendedScope() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")
        let invoice = InvoiceID(rawValue: "inv-src-1")
        let payload = Data("<Faktura/>".utf8)
        let orgAURL = try InvoiceSourceFileStore.store(
            organizationID: orgA,
            invoiceID: invoice,
            data: payload,
            suggestedName: nil,
            rootDirectory: root
        )
        let orgBURL = try InvoiceSourceFileStore.store(
            organizationID: orgB,
            invoiceID: invoice,
            data: payload,
            suggestedName: nil,
            rootDirectory: root
        )

        try InvoiceSourceFileStore.removeOrganization(
            orgA,
            rootDirectory: root
        )

        #expect(!FileManager.default.fileExists(atPath: orgAURL.path))
        #expect(FileManager.default.fileExists(atPath: orgBURL.path))

        try InvoiceSourceFileStore.removeAll(rootDirectory: root)

        #expect(!FileManager.default.fileExists(atPath: orgBURL.path))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("InvoiceSourceFileStoreTests-\(UUID().uuidString)")
    }
}
