import Foundation
import KSeFDomain

/// Where an intelligent result was produced. Part of mandatory provenance.
public enum ExecutionLocation: String, Sendable, Codable {
    case deterministic
    case onDevice
    case network
}

/// Mandatory provenance attached to every intelligent result.
public struct IntelligenceProvenance: Sendable, Codable, Equatable {
    public let providerID: String
    public let modelID: String?
    public let modelVersion: String?
    public let promptVersion: String?
    public let execution: ExecutionLocation
    public let generatedAt: Date

    public init(
        providerID: String,
        modelID: String? = nil,
        modelVersion: String? = nil,
        promptVersion: String? = nil,
        execution: ExecutionLocation,
        generatedAt: Date
    ) {
        self.providerID = providerID
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.promptVersion = promptVersion
        self.execution = execution
        self.generatedAt = generatedAt
    }
}

public struct SearchContext: Sendable {
    public let organizationCurrency: CurrencyCode
    public let today: String

    public init(organizationCurrency: CurrencyCode = .pln, today: String) {
        self.organizationCurrency = organizationCurrency
        self.today = today
    }
}

public struct InterpretedSearch: Sendable, Equatable {
    public let filter: InvoiceFilter
    public let provenance: IntelligenceProvenance

    public init(filter: InvoiceFilter, provenance: IntelligenceProvenance) {
        self.filter = filter
        self.provenance = provenance
    }
}

/// Natural-language text to a typed, bounded invoice filter.
public protocol SearchInterpreting: Sendable {
    func interpret(_ text: String, context: SearchContext) async throws -> InterpretedSearch
}

/// One deterministic evidence item sent by the backend. A closed set: renderers
/// may rephrase these but can never add reasons.
public struct DeterministicEvidence: Sendable, Equatable, Codable {
    public let items: [String]
    public init(items: [String]) { self.items = items }
}

public struct GeneratedExplanation: Sendable, Equatable {
    public let text: String
    public let provenance: IntelligenceProvenance

    public init(text: String, provenance: IntelligenceProvenance) {
        self.text = text
        self.provenance = provenance
    }
}

/// Deterministic evidence to readable text.
public protocol ExplanationRendering: Sendable {
    func render(_ evidence: DeterministicEvidence) async throws -> GeneratedExplanation
}

/// Bounded fields a summarizer may see. Never raw XML.
public struct InvoiceSummaryInput: Sendable, Equatable {
    public let invoiceNumber: String
    public let counterpartyName: String
    public let counterpartyNIP: String?
    public let issueDate: String
    public let dueDate: String?
    public let grossAmount: Money
    public let openAmount: Money
    public let paymentState: PaymentState
    public let direction: InvoiceDirection
    public let ksefNumber: String?

    public init(
        invoiceNumber: String,
        counterpartyName: String,
        counterpartyNIP: String? = nil,
        issueDate: String,
        dueDate: String? = nil,
        grossAmount: Money,
        openAmount: Money,
        paymentState: PaymentState,
        direction: InvoiceDirection,
        ksefNumber: String? = nil
    ) {
        self.invoiceNumber = invoiceNumber
        self.counterpartyName = counterpartyName
        self.counterpartyNIP = counterpartyNIP
        self.issueDate = issueDate
        self.dueDate = dueDate
        self.grossAmount = grossAmount
        self.openAmount = openAmount
        self.paymentState = paymentState
        self.direction = direction
        self.ksefNumber = ksefNumber
    }

    public init(summary: InvoiceSummary) {
        self.init(
            invoiceNumber: summary.invoiceNumber,
            counterpartyName: summary.counterpartyName,
            counterpartyNIP: summary.counterpartyNIP,
            issueDate: summary.issueDate,
            dueDate: summary.dueDate,
            grossAmount: summary.grossAmount,
            openAmount: summary.openAmount,
            paymentState: summary.paymentState,
            direction: summary.direction,
            ksefNumber: summary.ksefNumber
        )
    }
}

public struct GeneratedSummary: Sendable, Equatable {
    public let text: String
    public let provenance: IntelligenceProvenance

    public init(text: String, provenance: IntelligenceProvenance) {
        self.text = text
        self.provenance = provenance
    }
}

/// Invoice / correction-chain prose from bounded structured fields only.
public protocol DocumentSummarizing: Sendable {
    func summarize(_ document: InvoiceSummaryInput) async throws -> GeneratedSummary
}

public enum IntelligenceError: Error, Equatable {
    case providerUnavailable
    case invalidModelOutput(reason: String)
    case ungroundedOutput(reason: String)
    case modelManifestInvalid(reason: String)
    case modelHashMismatch
    case modelArtifactMissing
}

// MARK: - Embedding / reranking (advisory only — never settlements)

/// Fixed-length embedding. Values are advisory similarity features only.
public struct EmbeddingVector: Sendable, Equatable {
    public let values: [Float]
    public let provenance: IntelligenceProvenance

    public init(values: [Float], provenance: IntelligenceProvenance) {
        self.values = values
        self.provenance = provenance
    }
}

public protocol SemanticEmbedding: Sendable {
    func embed(_ text: String) async throws -> EmbeddingVector
}

/// One review-queue candidate. Amounts are copied verbatim and must round-trip.
public struct ReviewCandidate: Sendable, Equatable, Identifiable {
    public let id: SuggestionID
    public let invoiceID: InvoiceID
    public let bankTransactionID: BankTransactionID
    public let confidence: Int
    public let proposedAmount: Money?
    public let counterpartyHint: String?
    public let remittanceHint: String?

    public init(
        id: SuggestionID,
        invoiceID: InvoiceID,
        bankTransactionID: BankTransactionID,
        confidence: Int,
        proposedAmount: Money? = nil,
        counterpartyHint: String? = nil,
        remittanceHint: String? = nil
    ) {
        self.id = id
        self.invoiceID = invoiceID
        self.bankTransactionID = bankTransactionID
        self.confidence = confidence
        self.proposedAmount = proposedAmount
        self.counterpartyHint = counterpartyHint
        self.remittanceHint = remittanceHint
    }

    public init(_ suggestion: ReconciliationSuggestion, counterpartyHint: String? = nil) {
        self.init(
            id: suggestion.id,
            invoiceID: suggestion.invoiceID,
            bankTransactionID: suggestion.bankTransactionID,
            confidence: suggestion.confidence,
            proposedAmount: suggestion.proposedAmount,
            counterpartyHint: counterpartyHint,
            remittanceHint: nil
        )
    }
}

public struct RankingContext: Sendable {
    public let queryText: String?

    public init(queryText: String? = nil) {
        self.queryText = queryText
    }
}

public struct RankedCandidate: Sendable, Equatable, Identifiable {
    public var id: SuggestionID { candidate.id }
    public let candidate: ReviewCandidate
    public let score: Float
    public let provenance: IntelligenceProvenance

    public init(
        candidate: ReviewCandidate,
        score: Float,
        provenance: IntelligenceProvenance
    ) {
        self.candidate = candidate
        self.score = score
        self.provenance = provenance
    }
}

/// Reorders candidates for review UX. Must preserve the candidate set and
/// every `proposedAmount` — never creates, drops, or mutates settlement fields.
public protocol CandidateReranking: Sendable {
    func rank(
        _ candidates: [ReviewCandidate],
        context: RankingContext
    ) async throws -> [RankedCandidate]
}

// MARK: - Anomaly indicators (advisory only — never settlements)

/// Closed set of advisory anomaly kinds. Never claim fraud or block confirm.
public enum AnomalyKind: String, Sendable, Codable, Equatable {
    case amountOutlier
    case unusualCurrency
    case duplicateRemittance
}

/// One non-blocking advisory badge. Cannot create candidates or change amounts.
public struct AnomalyIndicator: Sendable, Equatable, Identifiable, Codable {
    public var id: String { "\(kind.rawValue):\(message)" }
    public let kind: AnomalyKind
    /// Advisory weight in `0...1`. Display-only; never feeds settlement math.
    public let severity: Float
    public let message: String

    public init(kind: AnomalyKind, severity: Float, message: String) {
        self.kind = kind
        self.severity = min(max(severity, 0), 1)
        self.message = message
    }
}

/// Bounded local features for anomaly heuristics. Amounts are copied verbatim.
public struct AnomalySubject: Sendable, Equatable {
    public let suggestionID: SuggestionID
    public let amount: Money?
    public let organizationCurrency: CurrencyCode
    public let remittance: String?
    public let counterpartyKey: String?
    /// Same-currency historical amounts for this counterparty (local cache only).
    public let recentAmounts: [Money]
    /// Other remittance strings currently available locally (near-duplicate check).
    public let peerRemittances: [String]

    public init(
        suggestionID: SuggestionID,
        amount: Money?,
        organizationCurrency: CurrencyCode = .pln,
        remittance: String? = nil,
        counterpartyKey: String? = nil,
        recentAmounts: [Money] = [],
        peerRemittances: [String] = []
    ) {
        self.suggestionID = suggestionID
        self.amount = amount
        self.organizationCurrency = organizationCurrency
        self.remittance = remittance
        self.counterpartyKey = counterpartyKey
        self.recentAmounts = recentAmounts
        self.peerRemittances = peerRemittances
    }
}

/// Advisory-only result. Empty indicators when policy denies or nothing unusual.
public struct AnomalyAssessment: Sendable, Equatable {
    public let suggestionID: SuggestionID
    public let indicators: [AnomalyIndicator]
    /// Max indicator severity (0 when none). Advisory display score only.
    public let score: Float
    public let provenance: IntelligenceProvenance

    public init(
        suggestionID: SuggestionID,
        indicators: [AnomalyIndicator],
        provenance: IntelligenceProvenance
    ) {
        self.suggestionID = suggestionID
        self.indicators = indicators
        self.score = indicators.map(\.severity).max() ?? 0
        self.provenance = provenance
    }

    public static func empty(
        suggestionID: SuggestionID,
        providerID: String,
        generatedAt: Date = Date()
    ) -> AnomalyAssessment {
        AnomalyAssessment(
            suggestionID: suggestionID,
            indicators: [],
            provenance: IntelligenceProvenance(
                providerID: providerID,
                execution: .deterministic,
                generatedAt: generatedAt
            )
        )
    }
}

/// Attaches advisory anomaly indicators. Must not mutate candidates, amounts,
/// or settlement state — badges/warnings only.
public protocol AnomalyScoring: Sendable {
    func assess(_ subject: AnomalySubject) async throws -> AnomalyAssessment
}
