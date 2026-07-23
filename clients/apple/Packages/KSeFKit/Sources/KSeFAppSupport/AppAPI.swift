import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Application-owned boundary for the authoritative Overview projection.
///
/// Keeping this interface in AppSupport lets the shipping composition move to
/// generated OpenAPI one vertical slice at a time without exposing generated
/// transport types to SwiftUI views.
package protocol DashboardAPI: Sendable {
    func dashboard() async throws -> DashboardOverviewDTO
}

package struct GeneratedDashboardAPI: DashboardAPI {
    package typealias Loader = @Sendable () async throws -> DashboardOverviewDTO

    private let load: Loader

    package init(load: @escaping Loader) {
        self.load = load
    }

    package init(client: Client) {
        let facade = OpenAPIGetDashboardFacade(client: client)
        self.init(load: facade.dashboard)
    }

    package init(
        baseURL: URL,
        tokenProvider: any AuthTokenProviding,
        organizationProvider: any OrganizationIDProviding
    ) {
        self.init(
            client: OpenAPILiveClientFactory.makeClient(
                serverURL: baseURL,
                tokenProvider: tokenProvider,
                organizationProvider: organizationProvider
            )
        )
    }

    package func dashboard() async throws -> DashboardOverviewDTO {
        try await load()
    }
}

/// Application-owned boundary for authoritative invoice detail reads.
package protocol InvoiceDetailAPI: Sendable {
    func invoice(id: InvoiceID) async throws -> InvoiceDetailDTO
}

package struct GeneratedInvoiceDetailAPI: InvoiceDetailAPI {
    package typealias Loader = @Sendable (InvoiceID) async throws -> InvoiceDetailDTO

    private let load: Loader

    package init(load: @escaping Loader) {
        self.load = load
    }

    package init(client: Client) {
        let facade = OpenAPIGetInvoiceFacade(client: client)
        self.init(load: facade.invoice)
    }

    package func invoice(id: InvoiceID) async throws -> InvoiceDetailDTO {
        try await load(id)
    }
}

/// Application-owned boundary for authoritative bank-transaction detail reads.
package protocol BankTransactionAPI: Sendable {
    func bankTransaction(id: BankTransactionID) async throws -> BankTransactionSummary
}

package struct GeneratedBankTransactionAPI: BankTransactionAPI {
    package typealias Loader =
        @Sendable (BankTransactionID) async throws -> BankTransactionSummary

    private let load: Loader

    package init(load: @escaping Loader) {
        self.load = load
    }

    package init(client: Client) {
        let facade = OpenAPIGetBankTransactionFacade(client: client)
        self.init(load: facade.bankTransaction)
    }

    package func bankTransaction(
        id: BankTransactionID
    ) async throws -> BankTransactionSummary {
        try await load(id)
    }
}
