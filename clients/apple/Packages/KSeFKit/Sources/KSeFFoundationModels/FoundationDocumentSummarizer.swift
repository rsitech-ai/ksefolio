import Foundation
import KSeFDomain
import KSeFIntelligence

#if canImport(FoundationModels)
import FoundationModels
#endif

public protocol GuidedSummarySession: Sendable {
    func generateText(for document: InvoiceSummaryInput) async throws -> String
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
public struct LiveGuidedSummarySession: GuidedSummarySession {
    public init() {}

    public func generateText(for document: InvoiceSummaryInput) async throws -> String {
        let model = SystemLanguageModel(useCase: .general)
        guard case .available = model.availability else {
            throw IntelligenceError.providerUnavailable
        }
        let languageCode = Locale.current.language.languageCode?.identifier ?? "en"
        let session = LanguageModelSession(
            model: model,
            instructions: Instructions(PromptVersions.summaryInstructions)
        )
        let prompt = Prompt(
            """
            userLanguageCode: \(languageCode)
            invoiceNumber: \(document.invoiceNumber)
            counterpartyName: \(document.counterpartyName)
            counterpartyNIP: \(document.counterpartyNIP ?? "")
            issueDate: \(document.issueDate)
            dueDate: \(document.dueDate ?? "")
            grossAmount: \(document.grossAmount.rawAmount) \(document.grossAmount.currency.rawValue)
            openAmount: \(document.openAmount.rawAmount) \(document.openAmount.currency.rawValue)
            paymentState: \(document.paymentState.rawValue)
            direction: \(document.direction.rawValue)
            ksefNumber: \(document.ksefNumber ?? "")
            """
        )
        let response = try await session.respond(
            to: prompt,
            generating: GuidedInvoiceSummary.self,
            options: GenerationOptions(temperature: 0.1, maximumResponseTokens: 220)
        )
        return response.content.text
    }
}
#endif

public struct FoundationDocumentSummarizer: DocumentSummarizing {
    public static let providerID = "foundation.summary.v1"

    private let session: any GuidedSummarySession

    public init(session: any GuidedSummarySession) {
        self.session = session
    }

    public init() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.session = LiveGuidedSummarySession()
            return
        }
        #endif
        self.session = UnavailableGuidedSummarySession()
    }

    public func summarize(_ document: InvoiceSummaryInput) async throws -> GeneratedSummary {
        guard FoundationModelsAvailability.isCompileTimeAvailable else {
            throw IntelligenceError.providerUnavailable
        }
        let text = try await session.generateText(for: document)
        try SummaryGrounding.validate(text: text, against: document)
        return GeneratedSummary(
            text: text,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                modelID: "SystemLanguageModel.general",
                promptVersion: PromptVersions.summary,
                execution: .onDevice,
                generatedAt: Date()
            )
        )
    }
}

struct UnavailableGuidedSummarySession: GuidedSummarySession {
    func generateText(for document: InvoiceSummaryInput) async throws -> String {
        throw IntelligenceError.providerUnavailable
    }
}
