import AppIntents
import Foundation
import KSeFAPI
import KSeFDomain

/// Minimized invoice entity for Shortcuts / Siri. No bank, IBAN, or raw XML.
public struct InvoiceEntity: AppEntity, Equatable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Invoice")
    public static let defaultQuery = InvoiceEntityQuery()

    public var id: String
    public var invoiceNumber: String
    public var counterpartyName: String
    public var currencyCode: String
    public var grossAmount: String
    public var dueDate: String?

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(invoiceNumber)",
            subtitle: "\(counterpartyName)"
        )
    }

    public init(
        id: String,
        invoiceNumber: String,
        counterpartyName: String,
        currencyCode: String,
        grossAmount: String,
        dueDate: String? = nil
    ) {
        self.id = id
        self.invoiceNumber = invoiceNumber
        self.counterpartyName = counterpartyName
        self.currencyCode = currencyCode
        self.grossAmount = grossAmount
        self.dueDate = dueDate
    }

    public init(_ summary: InvoiceSummary) {
        self.init(
            id: summary.id.rawValue,
            invoiceNumber: summary.invoiceNumber,
            counterpartyName: summary.counterpartyName,
            currencyCode: summary.grossAmount.currency.rawValue,
            grossAmount: summary.grossAmount.rawAmount,
            dueDate: summary.dueDate
        )
    }
}

public struct InvoiceEntityQuery: EntityQuery {
    public init() {}

    @Dependency
    private var environment: AppEnvironment

    @MainActor
    public func entities(for identifiers: [String]) async throws -> [InvoiceEntity] {
        identifiers.compactMap { id in
            environment.invoice(id: InvoiceID(rawValue: id)).map(InvoiceEntity.init)
        }
    }

    @MainActor
    public func suggestedEntities() async throws -> [InvoiceEntity] {
        Array(environment.invoices.prefix(20).map(InvoiceEntity.init))
    }
}

/// Minimized organization entity for Shortcuts / Siri.
public struct OrganizationEntity: AppEntity, Equatable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Organization")
    public static let defaultQuery = OrganizationEntityQuery()

    public var id: String
    public var displayName: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    public init(_ organization: OrganizationDTO) {
        let name: String
        if let nip = organization.nip, !nip.isEmpty {
            name = "\(organization.name) · \(nip)"
        } else {
            name = organization.name
        }
        self.init(id: organization.id, displayName: name)
    }
}

public struct OrganizationEntityQuery: EntityQuery {
    public init() {}

    @Dependency
    private var environment: AppEnvironment

    @MainActor
    public func entities(for identifiers: [String]) async throws -> [OrganizationEntity] {
        let memberships = environment.organizations
        return identifiers.compactMap { id in
            memberships.first(where: { $0.id == id }).map(OrganizationEntity.init)
        }
    }

    @MainActor
    public func suggestedEntities() async throws -> [OrganizationEntity] {
        let memberships = environment.organizations
        if memberships.isEmpty {
            // ponytail: intents may resolve before first bootstrap; empty beats a fake org.
            return []
        }
        return memberships.map(OrganizationEntity.init)
    }
}
