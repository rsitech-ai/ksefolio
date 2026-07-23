import Foundation
import KSeFDomain
import KSeFSync

/// Wire types matching contracts/public-api.openapi.yaml exactly.
/// `InvoiceSummary` and `Money` are reused from KSeFDomain because their
/// Codable shape already matches the contract.

public struct BootstrapDTO: Sendable, Equatable, Codable {
    public let changeCursor: String
    public let organizations: [OrganizationDTO]
    public let capabilities: [String]
    public let policy: ClientPolicyDTO
    public let server: ServerCompatibilityDTO
    public let invoices: [InvoiceSummary]?

    public init(
        changeCursor: String,
        organizations: [OrganizationDTO],
        capabilities: [String],
        policy: ClientPolicyDTO,
        server: ServerCompatibilityDTO,
        invoices: [InvoiceSummary]? = nil
    ) {
        self.changeCursor = changeCursor
        self.organizations = organizations
        self.capabilities = capabilities
        self.policy = policy
        self.server = server
        self.invoices = invoices
    }
}

public struct OrganizationDTO: Sendable, Equatable, Codable {
    public let id: String
    public let name: String
    public let nip: String?

    public init(id: String, name: String, nip: String? = nil) {
        self.id = id
        self.name = name
        self.nip = nip
    }
}

public struct ServerCompatibilityDTO: Sendable, Equatable, Codable {
    public let version: String
    public let minimumClientVersion: String
    public let openAPIHash: String

    public init(version: String, minimumClientVersion: String, openAPIHash: String) {
        self.version = version
        self.minimumClientVersion = minimumClientVersion
        self.openAPIHash = openAPIHash
    }
}

public struct ClientPolicyDTO: Sendable, Equatable, Codable {
    /// Kept as a raw string so unknown future policies survive decoding;
    /// domain mapping to a safe fallback happens at the feature boundary.
    public let aiPolicy: String
    public let spotlightIndexingAllowed: Bool?
    public let cacheRetentionDays: Int?
    public let notificationPreviewAllowed: Bool?
    /// Org ceiling for LocalAuthentication on high-risk mutations (default true).
    public let requireLocalAuthForSensitiveActions: Bool?

    public init(
        aiPolicy: String,
        spotlightIndexingAllowed: Bool? = nil,
        cacheRetentionDays: Int? = nil,
        notificationPreviewAllowed: Bool? = nil,
        requireLocalAuthForSensitiveActions: Bool? = nil
    ) {
        self.aiPolicy = aiPolicy
        self.spotlightIndexingAllowed = spotlightIndexingAllowed
        self.cacheRetentionDays = cacheRetentionDays
        self.notificationPreviewAllowed = notificationPreviewAllowed
        self.requireLocalAuthForSensitiveActions = requireLocalAuthForSensitiveActions
    }
}

/// Partial update body for `PUT`/`PATCH /v1/client-policy`.
public struct ClientPolicyUpdateDTO: Sendable, Equatable, Codable {
    public var aiPolicy: String?
    public var spotlightIndexingAllowed: Bool?
    public var cacheRetentionDays: Int?
    public var notificationPreviewAllowed: Bool?
    public var requireLocalAuthForSensitiveActions: Bool?

    public init(
        aiPolicy: String? = nil,
        spotlightIndexingAllowed: Bool? = nil,
        cacheRetentionDays: Int? = nil,
        notificationPreviewAllowed: Bool? = nil,
        requireLocalAuthForSensitiveActions: Bool? = nil
    ) {
        self.aiPolicy = aiPolicy
        self.spotlightIndexingAllowed = spotlightIndexingAllowed
        self.cacheRetentionDays = cacheRetentionDays
        self.notificationPreviewAllowed = notificationPreviewAllowed
        self.requireLocalAuthForSensitiveActions = requireLocalAuthForSensitiveActions
    }
}

/// Capability gate for organization policy writes: `client_policy.manage` (admin+).
public enum ClientPolicyCapability {
    public static let manage = "client_policy.manage"
}

public struct ChangePageDTO: Sendable, Equatable, Codable {
    public let changes: [ChangeDTO]
    public let nextCursor: String
    public let highWaterMark: String

    public init(changes: [ChangeDTO], nextCursor: String, highWaterMark: String) {
        self.changes = changes
        self.nextCursor = nextCursor
        self.highWaterMark = highWaterMark
    }

    public func changePage() throws -> ChangePage {
        ChangePage(
            changes: try changes.map { try $0.resourceChange() },
            nextCursor: nextCursor,
            highWaterMark: highWaterMark
        )
    }
}

public struct ChangeDTO: Sendable, Equatable, Codable {
    public let sequence: Int64
    public let resourceType: String
    public let resourceID: String
    public let operation: String
    public let resourceVersion: String
    public let payload: JSONValue?

    public init(
        sequence: Int64,
        resourceType: String,
        resourceID: String,
        operation: String,
        resourceVersion: String,
        payload: JSONValue? = nil
    ) {
        self.sequence = sequence
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.operation = operation
        self.resourceVersion = resourceVersion
        self.payload = payload
    }

    public func resourceChange() throws -> ResourceChange {
        guard let operation = ResourceChange.Operation(rawValue: operation) else {
            throw APIError.invalidResponse
        }
        return ResourceChange(
            sequence: sequence,
            resourceType: resourceType,
            resourceID: resourceID,
            operation: operation,
            resourceVersion: resourceVersion,
            payload: try payload.map { try $0.encodedData() }
        )
    }
}

public struct DeviceRegistrationDTO: Sendable, Equatable, Codable {
    public let platform: String
    public let pushToken: String?
    public let appVersion: String?
    public let osVersion: String?
    public let capabilities: [String]?

    public init(
        platform: String,
        pushToken: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        capabilities: [String]? = nil
    ) {
        self.platform = platform
        self.pushToken = pushToken
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.capabilities = capabilities
    }
}

public struct DeviceDTO: Sendable, Equatable, Codable {
    public let id: String
    public let platform: String
    public let createdAt: String?

    public init(id: String, platform: String, createdAt: String? = nil) {
        self.id = id
        self.platform = platform
        self.createdAt = createdAt
    }
}

/// Device session row from `GET /v1/sessions` (`listSessions`).
public struct DeviceSessionDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let platform: String
    public let createdAt: String
    public let revokedAt: String?
    public let current: Bool

    public init(
        id: String,
        platform: String,
        createdAt: String,
        revokedAt: String? = nil,
        current: Bool
    ) {
        self.id = id
        self.platform = platform
        self.createdAt = createdAt
        self.revokedAt = revokedAt
        self.current = current
    }
}

public struct SessionListDTO: Sendable, Equatable, Codable {
    public let sessions: [DeviceSessionDTO]

    public init(sessions: [DeviceSessionDTO]) {
        self.sessions = sessions
    }
}

public struct InvoicePageDTO: Sendable, Equatable, Codable {
    public let invoices: [InvoiceSummary]
    public let nextCursor: String

    public init(invoices: [InvoiceSummary], nextCursor: String) {
        self.invoices = invoices
        self.nextCursor = nextCursor
    }
}

public struct SettlementEventDTO: Sendable, Equatable, Codable {
    public let id: String
    public let kind: String
    public let amount: Money
    public let occurredAt: String
    public let note: String?
    public let reversesEventID: String?

    public init(
        id: String,
        kind: String,
        amount: Money,
        occurredAt: String,
        note: String? = nil,
        reversesEventID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.occurredAt = occurredAt
        self.note = note
        self.reversesEventID = reversesEventID
    }

    public func isReversible(among events: [SettlementEventDTO]) -> Bool {
        guard kind == "allocation" || kind == "manual" else { return false }
        return !events.contains { $0.kind == "reversal" && $0.reversesEventID == id }
    }
}

/// Contract `InvoiceDetail` is `allOf` InvoiceSummary + detail fields, so the
/// summary decodes from the same flat object.
public struct InvoiceDetailDTO: Sendable, Equatable, Codable {
    public let summary: InvoiceSummary
    public let saleDate: String?
    public let vatAmount: Money?
    public let bankAccounts: [String]?
    public let relatedInvoiceIDs: [String]?
    public let relations: [InvoiceDocumentRelation]?
    public let settlements: [SettlementEventDTO]?

    public init(
        summary: InvoiceSummary,
        saleDate: String? = nil,
        vatAmount: Money? = nil,
        bankAccounts: [String]? = nil,
        relatedInvoiceIDs: [String]? = nil,
        relations: [InvoiceDocumentRelation]? = nil,
        settlements: [SettlementEventDTO]? = nil
    ) {
        self.summary = summary
        self.saleDate = saleDate
        self.vatAmount = vatAmount
        self.bankAccounts = bankAccounts
        self.relatedInvoiceIDs = relatedInvoiceIDs
        self.relations = relations
        self.settlements = settlements
    }

    /// Offline fallback when `GET /v1/invoices/{id}` is unavailable.
    /// ponytail: summary-only shell — no settlements/VAT/bank accounts;
    /// re-fetch on open once the network returns.
    public static func summaryOnly(_ summary: InvoiceSummary) -> InvoiceDetailDTO {
        InvoiceDetailDTO(summary: summary)
    }

    /// Prefer typed `relations`; fall back to flat IDs as generic "related".
    public var documentRelations: [InvoiceDocumentRelation] {
        if let relations, !relations.isEmpty {
            return relations
        }
        return (relatedInvoiceIDs ?? []).map {
            InvoiceDocumentRelation(
                invoiceID: InvoiceID(rawValue: $0),
                kind: "related",
                role: .related
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case saleDate, vatAmount, bankAccounts, relatedInvoiceIDs, relations, settlements
    }

    public init(from decoder: Decoder) throws {
        summary = try InvoiceSummary(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        saleDate = try container.decodeIfPresent(String.self, forKey: .saleDate)
        vatAmount = try container.decodeIfPresent(Money.self, forKey: .vatAmount)
        bankAccounts = try container.decodeIfPresent([String].self, forKey: .bankAccounts)
        relatedInvoiceIDs = try container.decodeIfPresent(
            [String].self, forKey: .relatedInvoiceIDs
        )
        relations = try container.decodeIfPresent(
            [InvoiceDocumentRelation].self, forKey: .relations
        )
        settlements = try container.decodeIfPresent(
            [SettlementEventDTO].self, forKey: .settlements
        )
    }

    public func encode(to encoder: Encoder) throws {
        try summary.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(saleDate, forKey: .saleDate)
        try container.encodeIfPresent(vatAmount, forKey: .vatAmount)
        try container.encodeIfPresent(bankAccounts, forKey: .bankAccounts)
        try container.encodeIfPresent(relatedInvoiceIDs, forKey: .relatedInvoiceIDs)
        try container.encodeIfPresent(relations, forKey: .relations)
        try container.encodeIfPresent(settlements, forKey: .settlements)
    }
}

public struct TokenResponseDTO: Sendable, Equatable, Codable {
    public let accessToken: String
    public let expiresIn: Int
    public let refreshToken: String
}

// MARK: - Banking / reconciliation

public struct BankImportCreateDTO: Sendable, Equatable, Encodable {
    public let formatHint: String
    public let contentBase64: String
    public let profileId: String?
    public let csvProfileJson: String?

    public init(
        formatHint: String,
        contentBase64: String,
        profileId: String? = nil,
        csvProfileJson: String? = nil
    ) {
        self.formatHint = formatHint
        self.contentBase64 = contentBase64
        self.profileId = profileId
        self.csvProfileJson = csvProfileJson
    }
}

public struct BankImportReverseDTO: Sendable, Equatable, Encodable {
    public let reason: String?

    public init(reason: String? = nil) {
        self.reason = reason
    }
}

public struct BankImportDTO: Sendable, Equatable, Codable {
    public let id: String
    public let status: String
    public let formatId: String?
    public let sourceSha256: String
    public let transactionCount: Int?
    public let resourceVersion: String

    public init(
        id: String,
        status: String,
        formatId: String? = nil,
        sourceSha256: String,
        transactionCount: Int? = nil,
        resourceVersion: String
    ) {
        self.id = id
        self.status = status
        self.formatId = formatId
        self.sourceSha256 = sourceSha256
        self.transactionCount = transactionCount
        self.resourceVersion = resourceVersion
    }
}

public struct BankTransactionPageDTO: Sendable, Equatable, Codable {
    public let transactions: [BankTransactionSummary]
    public let nextCursor: String?

    public init(transactions: [BankTransactionSummary], nextCursor: String?) {
        self.transactions = transactions
        self.nextCursor = nextCursor
    }
}

public struct ReconciliationInboxPageDTO: Sendable, Equatable, Codable {
    public let suggestions: [ReconciliationSuggestion]
    public let nextCursor: String?

    public init(suggestions: [ReconciliationSuggestion], nextCursor: String?) {
        self.suggestions = suggestions
        self.nextCursor = nextCursor
    }
}

public struct ReconciliationReviewRequestDTO: Sendable, Equatable, Encodable {
    public let expectedResourceVersion: String
    public let reason: String?
    /// Optional confirm amount for partial payment (design §18.2).
    public let amount: Money?

    public init(
        expectedResourceVersion: String,
        reason: String? = nil,
        amount: Money? = nil
    ) {
        self.expectedResourceVersion = expectedResourceVersion
        self.reason = reason
        self.amount = amount
    }
}

public struct ReconciliationReviewResultDTO: Sendable, Equatable, Codable {
    public let suggestionID: String
    public let status: SuggestionReviewStatus
    public let resourceVersion: String

    public init(
        suggestionID: String,
        status: SuggestionReviewStatus,
        resourceVersion: String
    ) {
        self.suggestionID = suggestionID
        self.status = status
        self.resourceVersion = resourceVersion
    }
}

public struct ManualSettlementRequestDTO: Sendable, Equatable, Encodable {
    public let invoiceID: String
    public let amount: Money
    public let method: String
    public let note: String?
    public let expectedResourceVersion: String
    public let allowOverpayment: Bool
    public init(invoiceID: String, amount: Money, method: String, note: String? = nil, expectedResourceVersion: String, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.amount = amount; self.method = method; self.note = note
        self.expectedResourceVersion = expectedResourceVersion; self.allowOverpayment = allowOverpayment
    }
}
public struct ManualSettlementResultDTO: Sendable, Equatable, Codable {
    public let settlementEventID: String
    public let invoiceID: String
    public let amount: Money
    public let method: String
    public let paymentState: PaymentState
    public let openAmount: Money
    public let excessAmount: Money?
    public let resourceVersion: String

    public init(
        settlementEventID: String,
        invoiceID: String,
        amount: Money,
        method: String,
        paymentState: PaymentState,
        openAmount: Money,
        excessAmount: Money? = nil,
        resourceVersion: String
    ) {
        self.settlementEventID = settlementEventID
        self.invoiceID = invoiceID
        self.amount = amount
        self.method = method
        self.paymentState = paymentState
        self.openAmount = openAmount
        self.excessAmount = excessAmount
        self.resourceVersion = resourceVersion
    }
}

public struct SettlementReverseRequestDTO: Sendable, Equatable, Encodable {
    public let reason: String
    public let expectedResourceVersion: String

    public init(reason: String, expectedResourceVersion: String) {
        self.reason = reason
        self.expectedResourceVersion = expectedResourceVersion
    }
}

public struct SettlementReverseResultDTO: Sendable, Equatable, Codable {
    public let settlementEventID: String
    public let reversesEventID: String
    public let invoiceID: String
    public let amount: Money
    public let paymentState: PaymentState
    public let openAmount: Money
    public let resourceVersion: String

    public init(
        settlementEventID: String,
        reversesEventID: String,
        invoiceID: String,
        amount: Money,
        paymentState: PaymentState,
        openAmount: Money,
        resourceVersion: String
    ) {
        self.settlementEventID = settlementEventID
        self.reversesEventID = reversesEventID
        self.invoiceID = invoiceID
        self.amount = amount
        self.paymentState = paymentState
        self.openAmount = openAmount
        self.resourceVersion = resourceVersion
    }
}

public struct SplitAllocationLineDTO: Sendable, Equatable, Encodable {
    public let invoiceID: String
    public let amount: Money
    public let expectedResourceVersion: String
    public let allowOverpayment: Bool
    public init(invoiceID: String, amount: Money, expectedResourceVersion: String, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.amount = amount; self.expectedResourceVersion = expectedResourceVersion; self.allowOverpayment = allowOverpayment
    }
}

public struct SplitAllocationRequestDTO: Sendable, Equatable, Encodable {
    public let bankTransactionID: String
    public let expectedBankTransactionResourceVersion: String
    public let lines: [SplitAllocationLineDTO]
    public let note: String?

    public init(
        bankTransactionID: String,
        expectedBankTransactionResourceVersion: String,
        lines: [SplitAllocationLineDTO],
        note: String? = nil
    ) {
        self.bankTransactionID = bankTransactionID
        self.expectedBankTransactionResourceVersion = expectedBankTransactionResourceVersion
        self.lines = lines
        self.note = note
    }
}

public struct SplitAllocationLineResultDTO: Sendable, Equatable, Codable {
    public let settlementEventID: String
    public let invoiceID: String
    public let amount: Money
    public let paymentState: PaymentState
    public let openAmount: Money
    public let excessAmount: Money?
    public let resourceVersion: String

    public init(
        settlementEventID: String,
        invoiceID: String,
        amount: Money,
        paymentState: PaymentState,
        openAmount: Money,
        excessAmount: Money? = nil,
        resourceVersion: String
    ) {
        self.settlementEventID = settlementEventID
        self.invoiceID = invoiceID
        self.amount = amount
        self.paymentState = paymentState
        self.openAmount = openAmount
        self.excessAmount = excessAmount
        self.resourceVersion = resourceVersion
    }
}

public struct SplitAllocationResultDTO: Sendable, Equatable, Codable {
    public let bankTransactionID: String
    public let allocatedTotal: Money
    public let availableAmount: Money
    public let bankTransactionResourceVersion: String
    public let lines: [SplitAllocationLineResultDTO]

    public init(
        bankTransactionID: String,
        allocatedTotal: Money,
        availableAmount: Money,
        bankTransactionResourceVersion: String,
        lines: [SplitAllocationLineResultDTO]
    ) {
        self.bankTransactionID = bankTransactionID
        self.allocatedTotal = allocatedTotal
        self.availableAmount = availableAmount
        self.bankTransactionResourceVersion = bankTransactionResourceVersion
        self.lines = lines
    }
}

public struct ClassifyBankTransactionRequestDTO: Sendable, Equatable, Encodable {
    public let reason: String
    public let note: String?
    public let expectedResourceVersion: String
    public init(reason: String, note: String? = nil, expectedResourceVersion: String) {
        self.reason = reason
        self.note = note
        self.expectedResourceVersion = expectedResourceVersion
    }
}

public struct ClassifyBankTransactionResultDTO: Sendable, Equatable, Codable {
    public let bankTransactionID: String
    public let classification: String
    public let classificationNote: String?
    public let availableAmount: Money
    public let resourceVersion: String

    public init(
        bankTransactionID: String,
        classification: String,
        classificationNote: String? = nil,
        availableAmount: Money,
        resourceVersion: String
    ) {
        self.bankTransactionID = bankTransactionID
        self.classification = classification
        self.classificationNote = classificationNote
        self.availableAmount = availableAmount
        self.resourceVersion = resourceVersion
    }
}

public struct CombineAllocationSourceDTO: Sendable, Equatable, Encodable {
    public let bankTransactionID: String
    public let amount: Money
    public let expectedResourceVersion: String

    public init(bankTransactionID: String, amount: Money, expectedResourceVersion: String) {
        self.bankTransactionID = bankTransactionID
        self.amount = amount
        self.expectedResourceVersion = expectedResourceVersion
    }
}

public struct CombineAllocationRequestDTO: Sendable, Equatable, Encodable {
    public let invoiceID: String
    public let expectedInvoiceResourceVersion: String
    public let sources: [CombineAllocationSourceDTO]
    public let note: String?
    public let allowOverpayment: Bool
    public init(invoiceID: String, expectedInvoiceResourceVersion: String, sources: [CombineAllocationSourceDTO], note: String? = nil, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.expectedInvoiceResourceVersion = expectedInvoiceResourceVersion
        self.sources = sources; self.note = note; self.allowOverpayment = allowOverpayment
    }
}

public struct CombineAllocationSourceResultDTO: Sendable, Equatable, Codable {
    public let settlementEventID: String
    public let bankTransactionID: String
    public let amount: Money
    public let availableAmount: Money
    public let resourceVersion: String

    public init(
        settlementEventID: String,
        bankTransactionID: String,
        amount: Money,
        availableAmount: Money,
        resourceVersion: String
    ) {
        self.settlementEventID = settlementEventID
        self.bankTransactionID = bankTransactionID
        self.amount = amount
        self.availableAmount = availableAmount
        self.resourceVersion = resourceVersion
    }
}

public struct CombineAllocationResultDTO: Sendable, Equatable, Codable {
    public let invoiceID: String
    public let allocatedTotal: Money
    public let openAmount: Money
    public let excessAmount: Money?
    public let paymentState: PaymentState
    public let resourceVersion: String
    public let sources: [CombineAllocationSourceResultDTO]

    public init(
        invoiceID: String,
        allocatedTotal: Money,
        openAmount: Money,
        excessAmount: Money? = nil,
        paymentState: PaymentState,
        resourceVersion: String,
        sources: [CombineAllocationSourceResultDTO]
    ) {
        self.invoiceID = invoiceID
        self.allocatedTotal = allocatedTotal
        self.openAmount = openAmount
        self.excessAmount = excessAmount
        self.paymentState = paymentState
        self.resourceVersion = resourceVersion
        self.sources = sources
    }
}

// MARK: - Dashboard / Overview

/// Authoritative Overview payload from `GET /v1/dashboard`.
/// Approach: server endpoint is the source of truth for Overview cards;
/// cached invoice-derived totals may be shown offline as secondary only.
public struct DashboardOverviewDTO: Sendable, Equatable, Codable {
    public let asOf: String
    public let currency: String
    public let dueSoonDays: Int
    public let receivablesTotal: Money
    public let receivablesOverdueTotal: Money
    public let payablesTotal: Money
    public let payablesDueSoonTotal: Money
    public let reconciliationPendingCount: Int64
    public let unmatchedBankTransactionTotal: Money
    public let ksefSync: SyncFreshnessDTO
    public let bankImport: SyncFreshnessDTO
    public let certificateAlerts: [CertificateAlertDTO]

    public init(
        asOf: String,
        currency: String,
        dueSoonDays: Int,
        receivablesTotal: Money,
        receivablesOverdueTotal: Money,
        payablesTotal: Money,
        payablesDueSoonTotal: Money,
        reconciliationPendingCount: Int64,
        unmatchedBankTransactionTotal: Money,
        ksefSync: SyncFreshnessDTO,
        bankImport: SyncFreshnessDTO,
        certificateAlerts: [CertificateAlertDTO]
    ) {
        self.asOf = asOf
        self.currency = currency
        self.dueSoonDays = dueSoonDays
        self.receivablesTotal = receivablesTotal
        self.receivablesOverdueTotal = receivablesOverdueTotal
        self.payablesTotal = payablesTotal
        self.payablesDueSoonTotal = payablesDueSoonTotal
        self.reconciliationPendingCount = reconciliationPendingCount
        self.unmatchedBankTransactionTotal = unmatchedBankTransactionTotal
        self.ksefSync = ksefSync
        self.bankImport = bankImport
        self.certificateAlerts = certificateAlerts
    }
}

// MARK: - Aging report

/// Aging payload from `GET /v1/reports/aging`. Bucket amounts are decimal strings.
public struct AgingReportDTO: Sendable, Equatable, Codable {
    public let asOf: String
    public let currency: String
    public let receivables: AgingSideDTO
    public let payables: AgingSideDTO

    public init(
        asOf: String,
        currency: String,
        receivables: AgingSideDTO,
        payables: AgingSideDTO
    ) {
        self.asOf = asOf
        self.currency = currency
        self.receivables = receivables
        self.payables = payables
    }

    /// VoiceOver / accessibility summary of both sides.
    public var accessibilitySummary: String {
        String(
            localized: "Receivables \(receivables.total) \(currency). \(receivables.bucketSummary). Payables \(payables.total) \(currency). \(payables.bucketSummary)."
        )
    }
}

public struct AgingSideDTO: Sendable, Equatable, Codable {
    public let buckets: [AgingBucketDTO]
    public let total: String
    public let currency: String

    public init(buckets: [AgingBucketDTO], total: String, currency: String) {
        self.buckets = buckets
        self.total = total
        self.currency = currency
    }

    public var bucketSummary: String {
        buckets
            .map { "\($0.displayLabel) \($0.amount)" }
            .joined(separator: "; ")
    }
}

public struct AgingBucketDTO: Sendable, Equatable, Codable, Identifiable {
    public var id: String { key }
    public let key: String
    /// Exact decimal string (never a float).
    public let amount: String

    public init(key: String, amount: String) {
        self.key = key
        self.amount = amount
    }

    public var displayLabel: String {
        switch key {
        case "not_due": String(localized: "Not due")
        case "1_30": String(localized: "1–30 days")
        case "31_60": String(localized: "31–60 days")
        case "61_90": String(localized: "61–90 days")
        case "over_90": String(localized: "Over 90 days")
        default: key
        }
    }
}

// MARK: - Cash-flow report

/// Cash-flow payload from `GET /v1/reports/cash-flow`. Bucket amounts are decimal strings.
public struct CashFlowReportDTO: Sendable, Equatable, Codable {
    public let asOf: String
    public let currency: String
    public let receivables: CashFlowSideDTO
    public let payables: CashFlowSideDTO

    public init(
        asOf: String,
        currency: String,
        receivables: CashFlowSideDTO,
        payables: CashFlowSideDTO
    ) {
        self.asOf = asOf
        self.currency = currency
        self.receivables = receivables
        self.payables = payables
    }

    /// VoiceOver / accessibility summary of both sides.
    public var accessibilitySummary: String {
        String(
            localized: "Upcoming receivables \(receivables.total) \(currency). \(receivables.bucketSummary). Upcoming payables \(payables.total) \(currency). \(payables.bucketSummary)."
        )
    }
}

public struct CashFlowSideDTO: Sendable, Equatable, Codable {
    public let buckets: [CashFlowBucketDTO]
    public let total: String
    public let currency: String

    public init(buckets: [CashFlowBucketDTO], total: String, currency: String) {
        self.buckets = buckets
        self.total = total
        self.currency = currency
    }

    public var bucketSummary: String {
        buckets
            .map { "\($0.displayLabel) \($0.amount)" }
            .joined(separator: "; ")
    }
}

public struct CashFlowBucketDTO: Sendable, Equatable, Codable, Identifiable {
    public var id: String { key }
    public let key: String
    /// Exact decimal string (never a float).
    public let amount: String

    public init(key: String, amount: String) {
        self.key = key
        self.amount = amount
    }

    public var displayLabel: String {
        switch key {
        case "1_7": String(localized: "Next 7 days")
        case "8_14": String(localized: "8–14 days")
        case "15_30": String(localized: "15–30 days")
        case "31_90": String(localized: "31–90 days")
        default: key
        }
    }
}

// MARK: - Organization members

/// Capability gate for member role changes: `organization.manage` (admin+).
public enum OrganizationCapability {
    public static let manage = "organization.manage"
}

public struct OrganizationMemberListDTO: Sendable, Equatable, Codable {
    public let members: [OrganizationMemberDTO]

    public init(members: [OrganizationMemberDTO]) {
        self.members = members
    }
}

public struct OrganizationMemberDTO: Sendable, Equatable, Codable, Identifiable {
    public var id: String { userID }
    public let userID: String
    public let email: String?
    public let displayName: String
    public let role: String
    public let createdAt: String

    public init(
        userID: String,
        email: String? = nil,
        displayName: String,
        role: String,
        createdAt: String
    ) {
        self.userID = userID
        self.email = email
        self.displayName = displayName
        self.role = role
        self.createdAt = createdAt
    }
}

public struct OrganizationMemberRoleUpdateDTO: Sendable, Equatable, Codable {
    public let role: String

    public init(role: String) {
        self.role = role
    }
}

public struct CertificateAlertDTO: Sendable, Equatable, Codable, Identifiable {
    public var id: String { credentialID }
    public let credentialID: String
    public let subject: String
    public let certificateFingerprint: String
    public let validUntil: String
    public let daysRemaining: Int64
    public let severity: String

    public init(
        credentialID: String,
        subject: String,
        certificateFingerprint: String,
        validUntil: String,
        daysRemaining: Int64,
        severity: String
    ) {
        self.credentialID = credentialID
        self.subject = subject
        self.certificateFingerprint = certificateFingerprint
        self.validUntil = validUntil
        self.daysRemaining = daysRemaining
        self.severity = severity
    }
}

public enum KsefConnectionCapability {
    public static let read = "ksef_connection.read"
}

public struct KsefConnectionListDTO: Sendable, Equatable, Codable {
    public let connections: [KsefConnectionDTO]

    public init(connections: [KsefConnectionDTO]) {
        self.connections = connections
    }
}

public struct KsefConnectionDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let organizationID: String
    public let certificateSerial: String
    public let certificateFingerprint: String
    public let subject: String
    public let validFrom: String
    public let validUntil: String
    public let providerKind: String
    public let providerKeyReference: String
    public let status: String
    public let createdAt: String
    public let rotatedAt: String?
    public let revokedAt: String?

    public init(
        id: String,
        organizationID: String,
        certificateSerial: String,
        certificateFingerprint: String,
        subject: String,
        validFrom: String,
        validUntil: String,
        providerKind: String,
        providerKeyReference: String,
        status: String,
        createdAt: String,
        rotatedAt: String? = nil,
        revokedAt: String? = nil
    ) {
        self.id = id
        self.organizationID = organizationID
        self.certificateSerial = certificateSerial
        self.certificateFingerprint = certificateFingerprint
        self.subject = subject
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.providerKind = providerKind
        self.providerKeyReference = providerKeyReference
        self.status = status
        self.createdAt = createdAt
        self.rotatedAt = rotatedAt
        self.revokedAt = revokedAt
    }
}

public struct SyncFreshnessDTO: Sendable, Equatable, Codable {
    /// `known` when `lastSuccessAt` is set; `unknown` is an explicit placeholder
    /// (KSeF sync not live yet), never a silent zero.
    public let status: String
    public let lastSuccessAt: String?

    /// Only the explicit `known` wire value may be presented as healthy.
    /// Future extension values fail safe while their raw value remains
    /// available in `status` for diagnostics and compatibility handling.
    public var isKnown: Bool { status == "known" }
    public var isUnknown: Bool { !isKnown }

    public init(status: String, lastSuccessAt: String? = nil) {
        self.status = status
        self.lastSuccessAt = lastSuccessAt
    }
}

// MARK: - Sync runs (Operations)

/// Capability gate for enqueueing KSeF sync: `organization.manage` (admin+).
public enum SyncCapability {
    public static let manage = "organization.manage"
}

public struct SyncRunPageDTO: Sendable, Equatable, Codable {
    public let runs: [SyncRunDTO]
    public let nextCursor: String?

    public init(runs: [SyncRunDTO], nextCursor: String?) {
        self.runs = runs
        self.nextCursor = nextCursor
    }
}

public struct SyncRunDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let organizationID: String
    public let jobID: String?
    public let status: String
    public let startedAt: String
    public let finishedAt: String?
    public let hwmAfter: String?
    public let errorQuarantineCount: Int
    public let skipReason: String?
    public let detail: JSONValue?

    public init(
        id: String,
        organizationID: String,
        jobID: String? = nil,
        status: String,
        startedAt: String,
        finishedAt: String? = nil,
        hwmAfter: String? = nil,
        errorQuarantineCount: Int,
        skipReason: String? = nil,
        detail: JSONValue? = nil
    ) {
        self.id = id
        self.organizationID = organizationID
        self.jobID = jobID
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.hwmAfter = hwmAfter
        self.errorQuarantineCount = errorQuarantineCount
        self.skipReason = skipReason
        self.detail = detail
    }
}

// MARK: - Dead-letter jobs (Operations)

/// Capability gate for list + requeue: `jobs.dead_letters` (accountant+).
public enum JobCapability {
    public static let deadLetters = "jobs.dead_letters"
}

public struct DeadLetterJobPageDTO: Sendable, Equatable, Codable {
    public let jobs: [DeadLetterJobDTO]
    public let nextCursor: String?

    public init(jobs: [DeadLetterJobDTO], nextCursor: String?) {
        self.jobs = jobs
        self.nextCursor = nextCursor
    }
}

public struct DeadLetterJobDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let kind: String
    public let payload: JSONValue?
    public let attempt: Int
    public let lastError: String?
    public let createdAt: String
    public let updatedAt: String

    public init(
        id: String,
        kind: String,
        payload: JSONValue? = nil,
        attempt: Int,
        lastError: String? = nil,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.kind = kind
        self.payload = payload
        self.attempt = attempt
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct RequeuedJobDTO: Sendable, Equatable, Codable {
    public let id: String
    public let kind: String
    public let payload: JSONValue?
    public let attempt: Int
    public let state: String
    public let createdAt: String
    public let updatedAt: String

    public init(
        id: String,
        kind: String,
        payload: JSONValue? = nil,
        attempt: Int,
        state: String,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.kind = kind
        self.payload = payload
        self.attempt = attempt
        self.state = state
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Audit events (Operations)

/// Capability gate for audit list: `audit.read` (reviewer+).
public enum AuditCapability {
    public static let read = "audit.read"
}

public enum InvoiceCapability {
    public static let exportRaw = "invoice.export_raw"
}

public struct AuditEventPageDTO: Sendable, Equatable, Codable {
    public let events: [AuditEventDTO]
    public let nextCursor: String?

    public init(events: [AuditEventDTO], nextCursor: String?) {
        self.events = events
        self.nextCursor = nextCursor
    }
}

/// Opaque-safe audit row — IDs and action only; never amounts or names.
public struct AuditEventDTO: Sendable, Equatable, Codable, Identifiable {
    public var id: String { sequence }
    public let sequence: String
    public let occurredAt: String
    public let actorUserID: String?
    public let action: String
    public let resourceType: String
    public let resourceID: String
    public let detail: JSONValue?

    public init(
        sequence: String,
        occurredAt: String,
        actorUserID: String? = nil,
        action: String,
        resourceType: String,
        resourceID: String,
        detail: JSONValue? = nil
    ) {
        self.sequence = sequence
        self.occurredAt = occurredAt
        self.actorUserID = actorUserID
        self.action = action
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.detail = detail
    }
}

// MARK: - Notifications (opaque push)

public struct NotificationEventDTO: Sendable, Equatable, Codable {
    public let id: String
    public let category: String
    public let routeToken: String
    public let createdAt: String
    public let detail: JSONValue?

    public init(
        id: String,
        category: String,
        routeToken: String,
        createdAt: String,
        detail: JSONValue? = nil
    ) {
        self.id = id
        self.category = category
        self.routeToken = routeToken
        self.createdAt = createdAt
        self.detail = detail
    }
}

// MARK: - Privacy export / deletion (§30 / backend §21.2)

public struct OrganizationExportRequestDTO: Sendable, Equatable, Codable {
    public var format: String
    public var includeRaw: Bool

    public init(format: String = "json", includeRaw: Bool = false) {
        self.format = format
        self.includeRaw = includeRaw
    }
}

public struct OrganizationExportDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let organizationID: String
    public let requestedByUserID: String
    public let jobID: String?
    public let status: String
    public let format: String
    public let includeRaw: Bool
    public let invoiceCount: Int
    public let settlementCount: Int
    public let createdAt: String
    public let finishedAt: String?
    public let expiresAt: String?
    public let errorSafe: String?
    public let byteLength: Int?
    public let contentType: String?
    public let sha256: String?
    public let downloadPath: String?

    public init(
        id: String,
        organizationID: String,
        requestedByUserID: String,
        jobID: String? = nil,
        status: String,
        format: String,
        includeRaw: Bool,
        invoiceCount: Int,
        settlementCount: Int,
        createdAt: String,
        finishedAt: String? = nil,
        expiresAt: String? = nil,
        errorSafe: String? = nil,
        byteLength: Int? = nil,
        contentType: String? = nil,
        sha256: String? = nil,
        downloadPath: String? = nil
    ) {
        self.id = id
        self.organizationID = organizationID
        self.requestedByUserID = requestedByUserID
        self.jobID = jobID
        self.status = status
        self.format = format
        self.includeRaw = includeRaw
        self.invoiceCount = invoiceCount
        self.settlementCount = settlementCount
        self.createdAt = createdAt
        self.finishedAt = finishedAt
        self.expiresAt = expiresAt
        self.errorSafe = errorSafe
        self.byteLength = byteLength
        self.contentType = contentType
        self.sha256 = sha256
        self.downloadPath = downloadPath
    }
}

public struct DeletionRequestCreateDTO: Sendable, Equatable, Codable {
    public var acknowledgeLegalHold: Bool

    public init(acknowledgeLegalHold: Bool = true) {
        self.acknowledgeLegalHold = acknowledgeLegalHold
    }
}

public struct DeletionRequestDTO: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let status: String
    public let legalHoldNote: String
    public let operatorProcess: String
    public let sessionsCleared: Int
    public let createdAt: String

    public init(
        id: String,
        status: String,
        legalHoldNote: String,
        operatorProcess: String,
        sessionsCleared: Int,
        createdAt: String
    ) {
        self.id = id
        self.status = status
        self.legalHoldNote = legalHoldNote
        self.operatorProcess = operatorProcess
        self.sessionsCleared = sessionsCleared
        self.createdAt = createdAt
    }
}

// MARK: - Object-store reconcile (ops report-only)

/// Report-only object-store ↔ `raw_documents` inventory (`POST /v1/ops/object-store/reconcile`).
///
/// Never deletes store objects. Capability: `organization.manage`.
public struct ObjectStoreReconcileReportDTO: Sendable, Equatable, Codable {
    public let orphans: Int
    public let missing: Int
    public let storeObjects: Int
    public let referencedObjects: Int

    public init(orphans: Int, missing: Int, storeObjects: Int, referencedObjects: Int) {
        self.orphans = orphans
        self.missing = missing
        self.storeObjects = storeObjects
        self.referencedObjects = referencedObjects
    }
}
