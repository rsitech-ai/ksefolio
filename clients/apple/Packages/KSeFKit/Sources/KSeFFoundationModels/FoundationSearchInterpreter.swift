import Foundation
import KSeFDomain
import KSeFIntelligence

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Injectable session for tests — live FM uses `LiveGuidedSearchSession`.
public protocol GuidedSearchSession: Sendable {
    func generateDraft(
        from text: String,
        context: SearchContext
    ) async throws -> InvoiceFilterDraft
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
public struct LiveGuidedSearchSession: GuidedSearchSession {
    public init() {}

    public func generateDraft(
        from text: String,
        context: SearchContext
    ) async throws -> InvoiceFilterDraft {
        // On-device only — never PrivateCloudComputeLanguageModel.
        let model = SystemLanguageModel(useCase: .general)
        guard case .available = model.availability else {
            throw IntelligenceError.providerUnavailable
        }
        let session = LanguageModelSession(
            model: model,
            instructions: Instructions(PromptVersions.searchInstructions)
        )
        let prompt = Prompt(
            """
            Today is \(context.today). Default currency \(context.organizationCurrency.rawValue).
            User request: \(text)
            """
        )
        let response = try await session.respond(
            to: prompt,
            generating: GuidedInvoiceFilter.self,
            options: GenerationOptions(temperature: 0.1, maximumResponseTokens: 400)
        )
        return response.content.draft()
    }
}
#endif

/// Foundation Models search → validated `InvoiceFilter`. Failures throw
/// `IntelligenceError` so the coordinator can fall back to deterministic.
public struct FoundationSearchInterpreter: SearchInterpreting {
    public static let providerID = "foundation.search.v1"

    private let session: any GuidedSearchSession

    public init(session: any GuidedSearchSession) {
        self.session = session
    }

    public init() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.session = LiveGuidedSearchSession()
            return
        }
        #endif
        self.session = UnavailableGuidedSearchSession()
    }

    public func interpret(
        _ text: String,
        context: SearchContext
    ) async throws -> InterpretedSearch {
        guard FoundationModelsAvailability.isCompileTimeAvailable else {
            throw IntelligenceError.providerUnavailable
        }
        let draft = try await session.generateDraft(from: text, context: context)
        let filter = try InvoiceFilterValidator.validated(draft)
        return InterpretedSearch(
            filter: filter,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                modelID: "SystemLanguageModel.general",
                promptVersion: PromptVersions.search,
                execution: .onDevice,
                generatedAt: Date()
            )
        )
    }
}

struct UnavailableGuidedSearchSession: GuidedSearchSession {
    func generateDraft(
        from text: String,
        context: SearchContext
    ) async throws -> InvoiceFilterDraft {
        throw IntelligenceError.providerUnavailable
    }
}
