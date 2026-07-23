import Foundation
import Observation
import Security
import UniformTypeIdentifiers
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif
import KSeFAPI
import KSeFCoreML
import KSeFDomain
import KSeFFoundationModels
import KSeFIntelligence
import KSeFOpenAPIMappers
import KSeFPersistence
import KSeFSync

/// Typed destinations intents and deep links enqueue. Shells observe
/// `pendingCommand` and navigate — never mutate view globals from intents.
public enum AppCommand: Equatable, Sendable {
    case openOverview
    case openInvoice(InvoiceID)
    case openReconciliationInbox
    case openReconciliationSuggestion(SuggestionID)
    case openBankTransactions
    case openBankTransaction(BankTransactionID)
    case openSyncHealth
    case openNotification(eventID: String)
    case findInvoices(InvoiceFilter)
    case showOverdueSummary
    case refreshOrganization
    /// Focus the invoice list search field (macOS ⌘K / design §8.8).
    case focusInvoiceSearch
}

/// Composition root for the apps: one instance is created at launch and
/// injected through the SwiftUI environment. Owns the session, the encrypted
/// cache, and the sync engine; publishes only what the shells render.
@MainActor
@Observable
public final class AppEnvironment {
    public enum State: Equatable {
        case unenrolled
        case syncing
        case ready
        case failed(message: String)
    }

    public static let defaultServerURLString = "http://127.0.0.1:8080"

    public private(set) var state: State = .unenrolled
    public private(set) var invoices: [InvoiceSummary] = []
    public private(set) var suggestions: [ReconciliationSuggestion] = []
    /// Invoice IDs seen in document relations (from opened detail). Local list
    /// filter only — not a durable server projection.
    public private(set) var knownDocumentRelationInvoiceIDs: Set<InvoiceID> = []
    /// Memberships from the latest bootstrap. Used by the org picker and App Intents.
    public private(set) var organizations: [OrganizationDTO] = []
    /// Active organization. Persisted (non-sensitive) via UserDefaults; Keychain unchanged.
    public private(set) var selectedOrganizationID: OrganizationID?
    /// In-flight review mutations. Pending rows stay pending until the server
    /// returns; never shown as confirmed/rejected from local intent alone.
    /// Suggestions reserved by a local action or represented by a durable
    /// queued mutation. The union closes the pre-enqueue LocalAuth race.
    public var submittingSuggestionIDs: Set<SuggestionID> {
        reservedSuggestionIDs.union(queuedSuggestionIDs)
    }
    public private(set) var reviewErrorMessage: String?
    /// Durable offline mutation count (queued/submitting/failed/conflict).
    public private(set) var pendingMutationCount: Int = 0
    /// Conflicted mutation ids awaiting user review (no last-write-wins).
    public private(set) var conflictedMutationIDs: Set<UUID> = []
    public private(set) var lastBankImport: BankImportDTO?
    public private(set) var bankImportErrorMessage: String?
    public private(set) var isReversingBankImport = false
    /// Bank transactions from API and/or local change-feed cache.
    public private(set) var bankTransactions: [BankTransactionSummary] = []
    public private(set) var bankTransactionsErrorMessage: String?
    public private(set) var isLoadingBankTransactions = false
    /// In-flight manual settlements keyed by invoice id (pending until server accepts).
    public var submittingManualSettlementInvoiceIDs: Set<InvoiceID> {
        manualSettlementActions.activeIDs
    }
    public private(set) var manualSettlementErrorMessage: String?
    /// In-flight split allocations keyed by bank transaction id.
    public var submittingSplitAllocationBankIDs: Set<BankTransactionID> {
        splitAllocationActions.activeIDs
    }
    public private(set) var splitAllocationErrorMessage: String?
    public var submittingCombineAllocationInvoiceIDs: Set<InvoiceID> {
        combineAllocationActions.activeIDs
    }
    public private(set) var combineAllocationErrorMessage: String?
    public var submittingClassifyBankIDs: Set<BankTransactionID> {
        classifyBankActions.activeIDs
    }
    public private(set) var classifyBankErrorMessage: String?
    public private(set) var submittingSettlementReversalIDs: Set<String> = []
    public private(set) var settlementReversalErrorMessage: String?
    public private(set) var lastCursor: String?
    /// Last sync failure message; cleared on the next successful synchronize.
    public private(set) var lastSyncError: String?
    /// Live SSE transport health. `.degradedPolling` means cursor poll fallback.
    public private(set) var liveSyncTransportState: LiveSyncTransportState = .idle
    /// True when SSE is down and durable change-cursor polling is active.
    public var isLiveSyncDegraded: Bool {
        liveSyncTransportState == .degradedPolling
    }
    /// Role capabilities from bootstrap. UI gates actions from this list only.
    public private(set) var capabilities: [String] = []
    /// Latest organization client policy (bootstrap + Settings refresh).
    public private(set) var clientPolicy: ClientPolicyDTO?
    private var operationsState = OperationsState()
    /// Dead-lettered jobs for Operations (`jobs.dead_letters`).
    public var deadLetterJobs: [DeadLetterJobDTO] { operationsState.deadLetterJobs }
    public var deadLettersErrorMessage: String? { operationsState.deadLettersErrorMessage }
    public var requeueingJobIDs: Set<String> { operationsState.requeueingJobIDs }
    /// Recent KSeF sync runs for Operations.
    public var syncRuns: [SyncRunDTO] { operationsState.syncRuns }
    public var syncRunsErrorMessage: String? { operationsState.syncRunsErrorMessage }
    public var isEnqueueingSync: Bool { operationsState.isEnqueueingSync }
    /// Audit events for Operations (`audit.read`).
    public var auditEvents: [AuditEventDTO] { operationsState.auditEvents }
    public var auditErrorMessage: String? { operationsState.auditErrorMessage }
    /// Authoritative Overview from `GET /v1/dashboard` (not a local recompute).
    public private(set) var dashboard: DashboardOverviewDTO?
    public private(set) var dashboardErrorMessage: String?
    /// Latest command from App Intents / deep links. Cleared after the shell handles it.
    public private(set) var pendingCommand: AppCommand?
    /// When true, invoice list should present the searchable field (⌘K).
    public private(set) var shouldPresentInvoiceSearch = false
    /// Active list filter applied by search or FindInvoices. Shared shells may bind this.
    public var activeInvoiceFilter: InvoiceFilter = InvoiceFilter()
    /// Spotlight indexing policy. Default disabled — opt-in only.
    public var spotlightPolicy: SpotlightIndexingPolicy = .disabled
    /// Organization AI policy from the last bootstrap. Defaults to on-device only.
    public private(set) var organizationAIPolicy: OrganizationAIPolicy = .onDeviceOnly
    /// User intelligence preferences. PCC stays off by default.
    public var intelligenceUserSettings: IntelligenceUserSettings = .default
    /// Transient notice when local auth is skipped (e.g. simulator) or last denial.
    public private(set) var localAuthNotice: String?

    @ObservationIgnored private let secureStore: any SecureStore
    @ObservationIgnored private var stack: Stack?
    @ObservationIgnored private var liveSync: SSEWakeCoordinator?
    @ObservationIgnored private var liveSyncStateTask: Task<Void, Never>?
    @ObservationIgnored private let intelligence: IntelligenceCoordinator
    @ObservationIgnored private let spotlightIndexer = SpotlightIndexer()
    @ObservationIgnored private let widgetSnapshotStore: WidgetSnapshotStore
    /// Device-owner gate for high-risk local actions (§29.3). Not server auth.
    @ObservationIgnored private let localAuth: LocalAuthGate
    private var reservedSuggestionIDs: Set<SuggestionID> = []
    private var queuedSuggestionIDs: Set<SuggestionID> = []
    private var manualSettlementActions =
        FinancialActionReservationState<InvoiceID>()
    private var splitAllocationActions =
        FinancialActionReservationState<BankTransactionID>()
    private var combineAllocationActions =
        FinancialActionReservationState<InvoiceID>()
    private var classifyBankActions =
        FinancialActionReservationState<BankTransactionID>()
    private var organizationGeneration: UInt64 = 0

    private static let passphraseAccount = "sqlcipher-passphrase"
    private static let serverURLDefaultsKey = "KSeFolioServerBaseURL"
    /// Non-sensitive preference only — not a credential.
    private static let selectedOrganizationDefaultsKey = "KSeFolioSelectedOrganizationID"
    public static var simulatorLocalAuthNotice: String {
        String(localized: "Simulator: Face ID / Touch ID skipped — not available here.")
    }

    private struct Stack {
        let session: SessionController
        let client: KSeFAPIClient
        let generatedOrganizationProvider: OpenAPIMutableOrganizationProvider
        let dashboardAPI: any DashboardAPI
        let invoiceDetailAPI: any InvoiceDetailAPI
        let bankTransactionAPI: any BankTransactionAPI
        let store: LocalStore
        let engine: ClientSyncEngine
        let mutations: MutationQueue
    }

    public init(
        secureStore: any SecureStore = KeychainStore(),
        widgetSnapshotStore: WidgetSnapshotStore? = nil,
        intelligence: IntelligenceCoordinator? = nil,
        localAuth: LocalAuthGate = LocalAuthGate()
    ) {
        self.secureStore = secureStore
        self.localAuth = localAuth
        // Fall back to a throwaway temp file if Application Support is unavailable
        // (rare; tests inject an explicit store).
        self.widgetSnapshotStore =
            widgetSnapshotStore
            ?? (try? WidgetSnapshotStore.default())
            ?? WidgetSnapshotStore(
                fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("widget-snapshot.json")
            )
        self.intelligence = intelligence ?? IntelligenceCoordinator(
            foundationSearch: FoundationSearchInterpreter(),
            foundationSummary: FoundationDocumentSummarizer(),
            foundationModelsAvailable: { FoundationModelsAvailability.isRuntimeAvailable() },
            coreMLReranker: try? CoreMLCandidateReranker.bundledVerified(),
            coreMLAvailable: { CoreMLAvailability.isRuntimeAvailable() }
        )
        restoreExistingSession()
    }

    /// Biometric/passcode gate before high-risk mutations. Unlocks local material only.
    private func authorizeLocally(for action: SensitiveLocalAction) async throws {
        let required = LocalAuthPreference.isRequired(
            orgRequires: clientPolicy?.requireLocalAuthForSensitiveActions
        )
        switch await localAuth.authorize(action, required: required) {
        case .success, .notRequired:
            return
        case .skippedSimulator:
            localAuthNotice = Self.simulatorLocalAuthNotice
            return
        case .cancelled:
            throw LocalAuthError.cancelled
        case .failed(let message):
            throw LocalAuthError.failed(message)
        }
    }

    // MARK: - Command layer

    /// Enqueue a navigation/action command for the shell to consume.
    public func enqueue(_ command: AppCommand) {
        pendingCommand = command
        switch command {
        case .findInvoices(let filter):
            activeInvoiceFilter = filter
        case .showOverdueSummary:
            activeInvoiceFilter = InvoiceFilter(dueState: .overdue)
        case .focusInvoiceSearch:
            shouldPresentInvoiceSearch = true
        case .refreshOrganization, .openOverview, .openInvoice,
             .openReconciliationInbox, .openReconciliationSuggestion,
             .openBankTransactions, .openBankTransaction,
             .openSyncHealth, .openNotification:
            break
        }
    }

    /// Invoice list calls this after presenting searchable for ⌘K.
    public func consumeInvoiceSearchPresentation() {
        shouldPresentInvoiceSearch = false
    }

    /// Re-write the widget snapshot (e.g. after privacy mode toggles).
    public func republishWidgetSnapshot() {
        publishWidgetSnapshot()
    }

    /// Handle an incoming `ksef://` URL via the typed command layer.
    /// Fail closed on unknown routes and org ids outside session memberships.
    /// Org id is never treated as authorization — only as a membership-checked switch.
    /// LocalAuth stays on mutation/export paths (`SensitiveLocalAction`); navigation only.
    public func handleDeepLink(_ url: URL) {
        guard let command = DeepLinkRouter.command(from: url) else { return }
        guard let orgID = DeepLinkRouter.organizationID(from: url),
              DeepLinkRouter.isMember(orgID, of: organizations.map(\.id))
        else { return }
        Task {
            await selectOrganization(orgID)
            enqueue(command)
            if case .openNotification(let eventID) = command {
                await openNotificationEvent(id: eventID)
            }
        }
    }

    /// Handle an opaque APNs / local notification payload.
    public func handleNotification(userInfo: [AnyHashable: Any]) {
        guard let command = NotificationRouter.command(fromUserInfo: userInfo) else { return }
        enqueue(command)
        if case .openNotification(let eventID) = command {
            Task { await openNotificationEvent(id: eventID) }
        }
    }

    /// Shells call this after routing so the next intent can land.
    public func acknowledgeCommand(_ command: AppCommand) {
        if pendingCommand == command {
            pendingCommand = nil
        }
    }

    /// ISO calendar day used for overdue derivation and search context.
    public var todayISODate: String {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let y = calendar.component(.year, from: now)
        let m = calendar.component(.month, from: now)
        let d = calendar.component(.day, from: now)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Interpret natural language into a typed filter via the intelligence
    /// coordinator (Foundation Models when allowed, else deterministic).
    public func interpretSearch(_ text: String) async throws -> InterpretedSearch {
        try await intelligence.interpret(
            text,
            context: SearchContext(today: todayISODate),
            orgPolicy: organizationAIPolicy,
            userSettings: intelligenceUserSettings
        )
    }

    /// Optional invoice prose summary. Uses FM when eligible; otherwise the
    /// deterministic template. Never invents settlements.
    public func summarizeInvoice(_ summary: InvoiceSummary) async throws -> GeneratedSummary {
        try await intelligence.summarize(
            InvoiceSummaryInput(summary: summary),
            orgPolicy: organizationAIPolicy,
            userSettings: intelligenceUserSettings
        )
    }

    /// Whether the UI may offer Foundation Models–backed summary actions.
    public var foundationModelsSummaryAvailable: Bool {
        intelligence.foundationModelsEligible(
            orgPolicy: organizationAIPolicy,
            userSettings: intelligenceUserSettings
        )
    }

    /// Advisory review-queue reorder. Core ML when verified; else confidence sort.
    /// Never mutates settlements — display order only.
    public func rankReviewCandidates(
        _ suggestions: [ReconciliationSuggestion],
        queryText: String? = nil
    ) async throws -> [RankedCandidate] {
        let candidates = suggestions.map { ReviewCandidate($0) }
        return try await intelligence.rankCandidates(
            candidates,
            context: RankingContext(queryText: queryText),
            orgPolicy: organizationAIPolicy,
            userSettings: intelligenceUserSettings
        )
    }

    /// Whether recon UI may show advisory anomaly badges.
    public var anomalyIndicatorsAvailable: Bool {
        intelligence.anomalyIndicatorsEligible(
            orgPolicy: organizationAIPolicy,
            userSettings: intelligenceUserSettings
        )
    }

    /// Advisory anomaly indicators for one suggestion. Never mutates settlements
    /// or proposed amounts — badges only.
    public func anomalyAssessment(
        for suggestion: ReconciliationSuggestion
    ) async -> AnomalyAssessment {
        let bank = bankTransaction(id: suggestion.bankTransactionID)
        let invoice = invoice(id: suggestion.invoiceID)
        let amount = suggestion.proposedAmount ?? bank?.amount
        let counterpartyKey =
            invoice?.counterpartyNIP
            ?? invoice?.counterpartyName
            ?? bank?.counterpartyName
        let recentAmounts: [Money]
        if let key = counterpartyKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty
        {
            recentAmounts = invoices.compactMap { inv -> Money? in
                let match =
                    inv.counterpartyNIP == key
                    || inv.counterpartyName.caseInsensitiveCompare(key) == .orderedSame
                guard match, inv.id != suggestion.invoiceID else { return nil }
                return inv.grossAmount
            }
        } else {
            recentAmounts = []
        }
        let peerRemittances = bankTransactions.compactMap { tx -> String? in
            guard tx.id != suggestion.bankTransactionID else { return nil }
            return tx.remittance
        }
        let subject = AnomalySubject(
            suggestionID: suggestion.id,
            amount: amount,
            organizationCurrency: .pln,
            remittance: bank?.remittance,
            counterpartyKey: counterpartyKey,
            recentAmounts: recentAmounts,
            peerRemittances: peerRemittances
        )
        do {
            return try await intelligence.assessAnomalies(
                subject,
                orgPolicy: organizationAIPolicy,
                userSettings: intelligenceUserSettings
            )
        } catch {
            return .empty(
                suggestionID: suggestion.id,
                providerID: "anomaly-error-fallback"
            )
        }
    }

    /// Apply the active typed filter to the local cache.
    public func filteredInvoices(
        direction: InvoiceDirection? = nil
    ) -> [InvoiceSummary] {
        var base = invoices
        if let direction {
            base = base.filter { $0.direction == direction }
        }
        if activeInvoiceFilter.isEmpty { return base }
        return activeInvoiceFilter.applying(
            to: base,
            today: todayISODate,
            relatedInvoiceIDs: knownDocumentRelationInvoiceIDs
        )
    }

    /// Bounded find for App Intents / Shortcuts. No settlement side effects.
    public func findInvoices(
        matching filter: InvoiceFilter,
        limit: Int = 20
    ) -> [InvoiceSummary] {
        Array(filter.applying(to: invoices, today: todayISODate).prefix(limit))
    }

    public func invoice(id: InvoiceID) -> InvoiceSummary? {
        invoices.first { $0.id == id }
    }

    public func bankTransaction(id: BankTransactionID) -> BankTransactionSummary? {
        bankTransactions.first { $0.id == id }
    }

    /// Reloads invoice / bank projections from LocalStore (no network).
    /// Used by reconciliation detail when memory is cold but the cache is warm.
    public func reloadCachedFinancialProjections() async {
        guard let stack, let org = selectedOrganizationID else { return }
        let generation = organizationGeneration
        if let cached = try? await stack.store.invoices(organizationID: org) {
            guard isCurrentOrganization(org, generation: generation) else { return }
            invoices = cached
        }
        guard isCurrentOrganization(org, generation: generation) else { return }
        if let cached = try? await stack.store.bankTransactions(organizationID: org) {
            guard isCurrentOrganization(org, generation: generation) else { return }
            bankTransactions = cached
        }
    }

    /// On reconciliation detail cache miss: fetch bank + invoice by id
    /// (org-scoped via session `X-KSeF-Organization` header). Merges into
    /// in-memory projections for the comparison panels.
    /// ponytail: memory-only upsert; LocalStore catch-up stays on list/change-feed.
    public func ensureReconciliationSides(
        bankID: BankTransactionID,
        invoiceID: InvoiceID
    ) async {
        guard let stack else { return }
        do {
            try await ensureOrganization(using: stack)
        } catch {
            return
        }
        guard let organizationID = selectedOrganizationID else { return }
        let generation = organizationGeneration

        if bankTransaction(id: bankID) == nil {
            do {
                let fetched = try await OrganizationScopedOperation.runRead(
                    perform: {
                        try await stack.bankTransactionAPI.bankTransaction(id: bankID)
                    },
                    isCurrent: { [self] in
                        isCurrentOrganization(organizationID, generation: generation)
                    },
                    secureWipe: { [self] in
                        await secureWipeAndReset()
                    }
                )
                upsertBankTransaction(fetched)
            } catch SessionError.sessionRevoked {
                if self.stack != nil {
                    await secureWipeAndReset()
                }
                return
            } catch SessionError.notEnrolled {
                reset()
                return
            } catch let error where ContentUserMessage.isCancellation(error) {
                return
            } catch {
                // Leave panel on "Not in local cache".
            }
        }

        guard isCurrentOrganization(organizationID, generation: generation) else {
            return
        }
        if invoice(id: invoiceID) == nil {
            do {
                let detail = try await OrganizationScopedOperation.runRead(
                    perform: {
                        try await stack.invoiceDetailAPI.invoice(id: invoiceID)
                    },
                    isCurrent: { [self] in
                        isCurrentOrganization(organizationID, generation: generation)
                    },
                    secureWipe: { [self] in
                        await secureWipeAndReset()
                    }
                )
                upsertInvoiceSummary(detail.summary)
            } catch SessionError.sessionRevoked {
                if self.stack != nil {
                    await secureWipeAndReset()
                }
            } catch SessionError.notEnrolled {
                reset()
            } catch let error where ContentUserMessage.isCancellation(error) {
                return
            } catch {
                // Leave panel on "Not in local cache".
            }
        }
    }

    private func upsertBankTransaction(_ fetched: BankTransactionSummary) {
        if let idx = bankTransactions.firstIndex(where: { $0.id == fetched.id }) {
            bankTransactions[idx] = fetched
        } else {
            bankTransactions.append(fetched)
        }
    }

    private func upsertInvoiceSummary(_ fetched: InvoiceSummary) {
        if let idx = invoices.firstIndex(where: { $0.id == fetched.id }) {
            invoices[idx] = fetched
        } else {
            invoices.append(fetched)
        }
    }

    /// Local overdue rollup for ShowOverdueSummary (advisory display only).
    public func overdueSummary() -> (count: Int, openTotal: Money?) {
        let overdue = InvoiceFilter(dueState: .overdue)
            .applying(to: invoices, today: todayISODate)
        let count = overdue.count
        guard let first = overdue.first,
              var total = Money(rawAmount: "0", currency: first.openAmount.currency)
        else { return (count, nil) }
        for invoice in overdue {
            guard let next = total.adding(invoice.openAmount) else {
                // Mixed currency — report count only.
                return (count, nil)
            }
            total = next
        }
        return (count, total)
    }

    /// Rebuild Spotlight according to `spotlightPolicy` (no-op when disabled).
    public func rebuildSpotlightIndex() async {
        await spotlightIndexer.rebuild(from: invoices, policy: spotlightPolicy)
    }

    // MARK: - Actions

    /// First sign-in with a one-time `ksefen_…` token. Throws so the
    /// enrollment screen can display the failure; state stays `.unenrolled`
    /// until the exchange succeeds.
    public func enroll(token: String, serverURL: URL) async throws {
        let stack = try makeStack(baseURL: serverURL)
        try await stack.session.enroll(
            enrollmentToken: token.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: Self.platform
        )
        UserDefaults.standard.set(
            serverURL.absoluteString, forKey: Self.serverURLDefaultsKey
        )
        self.stack = stack
        state = .ready
        await PushRegistrationController.shared.flushPendingToken()
        await synchronize()
    }

    /// Production sign-in via backend OIDC Authorization Code + PKCE.
    public func signInWithOIDC(
        serverURL: URL,
        configuration: OIDCConfiguration? = nil,
        presenter: any WebAuthPresenting
    ) async throws {
        let config = configuration ?? OIDCConfiguration.fromEnvironment(serverBaseURL: serverURL)
        guard config.isEnabled else { throw OIDCFlowError.notConfigured }
        let stack = try makeStack(baseURL: serverURL)
        try await stack.session.signInWithOIDC(
            configuration: config,
            platform: Self.platform,
            presenter: presenter
        )
        UserDefaults.standard.set(
            serverURL.absoluteString, forKey: Self.serverURLDefaultsKey
        )
        self.stack = stack
        state = .ready
        await PushRegistrationController.shared.flushPendingToken()
        await synchronize()
    }

    /// One catch-up pass: pull the change feed to the high-water mark, drain
    /// the offline mutation queue, prune by retention, then re-read caches.
    public func synchronize() async {
        guard let stack else { return }
        let generation = organizationGeneration
        var requestedOrganizationID: OrganizationID?
        state = .syncing
        do {
            try await ensureOrganization(using: stack)
            guard generation == organizationGeneration else { return }
            guard let selectedOrganizationID else { return }
            requestedOrganizationID = selectedOrganizationID
            ensureLiveSync(using: stack)
            let outcome = try await OrganizationScopedOperation.runRead(
                perform: {
                    try await stack.engine.synchronize(
                        organizationID: selectedOrganizationID
                    )
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        selectedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            lastCursor = outcome.cursor
            lastSyncError = nil
            let drain = try await stack.mutations.drain(organizationID: selectedOrganizationID)
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            if drain.conflicts > 0 {
                reviewErrorMessage = String(localized:
                    "A queued action conflicted with the server. Refresh and review again.")
            }
            let retentionDays = clientPolicy?.cacheRetentionDays ?? 90
            _ = try await stack.store.pruneExpiredCache(
                organizationID: selectedOrganizationID,
                retentionDays: retentionDays
            )
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            let cachedInvoices = try await stack.store.invoices(
                organizationID: selectedOrganizationID
            )
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            let cachedSuggestions = try await stack.store.suggestions(
                organizationID: selectedOrganizationID
            )
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            invoices = cachedInvoices
            suggestions = cachedSuggestions
            await refreshDashboard(using: stack)
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            await rebuildSpotlightIndex()
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            publishWidgetSnapshot()
            state = .ready
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where SynchronizationUserMessage.isCancellation(error) {
            return
        } catch {
            if let requestedOrganizationID {
                guard isCurrentOrganization(
                    requestedOrganizationID,
                    generation: generation
                ) else { return }
            } else {
                guard self.stack != nil,
                      organizationGeneration == generation
                else { return }
            }
            let message = SynchronizationUserMessage.classify(error).localizedString
            lastSyncError = message
            state = .failed(message: message)
        }
    }

    /// True when bootstrap granted `capability` for the active organization.
    public func hasCapability(_ capability: String) -> Bool {
        capabilities.contains(capability)
    }

    public func listKsefConnections() async throws -> [KsefConnectionDTO] {
        guard let stack, let organizationID = selectedOrganizationID else {
            throw SessionError.notEnrolled
        }
        let generation = organizationGeneration
        return try await OrganizationScopedOperation.runRead(
            perform: {
                try await stack.client.listKsefConnections().connections
            },
            isCurrent: { [self] in
                isCurrentOrganization(organizationID, generation: generation)
            },
            secureWipe: { [self] in
                await secureWipeAndReset()
            }
        )
    }

    public var canManageDeadLetters: Bool {
        hasCapability(JobCapability.deadLetters)
    }

    public var canEnqueueSync: Bool {
        hasCapability(SyncCapability.manage)
    }

    public var canReadAudit: Bool {
        hasCapability(AuditCapability.read)
    }

    public var canCreateSettlement: Bool {
        hasCapability(Capability.settlementCreate.rawValue)
    }

    public var canReverseSettlement: Bool {
        hasCapability(Capability.settlementReverse.rawValue)
    }

    public var canExportRawInvoice: Bool {
        hasCapability(InvoiceCapability.exportRaw)
    }

    public var canManageClientPolicy: Bool {
        hasCapability(ClientPolicyCapability.manage)
    }

    /// Org policy forces LocalAuthentication; user Settings cannot opt out.
    public var forcesLocalAuthForSensitiveActions: Bool {
        clientPolicy?.requireLocalAuthForSensitiveActions == true
    }

    public var canManageOrganization: Bool {
        hasCapability(OrganizationCapability.manage)
    }

    public var canReadDashboard: Bool {
        hasCapability("dashboard.read")
    }

    /// Allowlisted support-bundle inputs from the current session (no tokens/XML/NIP).
    public func makeSupportBundleInput() -> SupportBundleInput {
        let version =
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        let appVersion = build.map { "\(version) (\($0))" } ?? version
        #if os(iOS)
        let osVersion = "iOS \(UIDevice.current.systemVersion)"
        let capabilityClass = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        #elseif os(macOS)
        let osVersion = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        let capabilityClass = "desktop"
        #else
        let osVersion = "unknown"
        let capabilityClass = "unknown"
        #endif
        var errorCodes: [String] = []
        if lastSyncError != nil { errorCodes.append("syncFailed") }
        if case .failed = state { errorCodes.append("sessionFailed") }
        if case .unenrolled = state { errorCodes.append("notEnrolled") }
        var models: [ModelDiagnostics] = []
        if let entry = try? ModelManifest.loadBundled() {
            models.append(ModelDiagnostics(modelID: entry.modelID, sha256: entry.sha256))
        }
        return SupportBundleInput(
            appVersion: appVersion,
            osVersion: osVersion,
            deviceCapabilityClass: capabilityClass,
            errorCodes: errorCodes,
            syncCursor: lastCursor,
            schemaVersion: SupportBundleBuilder.localSchemaVersion,
            models: models
        )
    }

    public func refreshClientPolicy() async throws -> ClientPolicyDTO {
        guard let stack, let organizationID = selectedOrganizationID else {
            throw SessionError.notEnrolled
        }
        let generation = organizationGeneration
        let policy = try await OrganizationScopedOperation.runRead(
            perform: {
                try await stack.client.clientPolicy()
            },
            isCurrent: { [self] in
                isCurrentOrganization(organizationID, generation: generation)
            },
            secureWipe: { [self] in
                await secureWipeAndReset()
            }
        )
        apply(policy: policy)
        return policy
    }

    public func updateClientPolicy(_ update: ClientPolicyUpdateDTO) async throws -> ClientPolicyDTO {
        guard canManageClientPolicy else {
            throw APIError.problem(
                ProblemDetails(
                    type: "about:blank",
                    title: "Not Authorized",
                    status: 403,
                    code: "notAuthorized",
                    detail: "Capability client_policy.manage required"
                )
            )
        }
        guard let stack, let organizationID = selectedOrganizationID else {
            throw SessionError.notEnrolled
        }
        let generation = organizationGeneration
        let result = try await OrganizationScopedOperation.runMutation(
            authorize: { [self] in
                try await authorizeLocally(for: .clientPolicySave)
            },
            perform: {
                try await stack.client.updateClientPolicy(update)
            },
            isCurrent: { [self] in
                isCurrentOrganization(organizationID, generation: generation)
            },
            secureWipe: { [self] in
                await secureWipeAndReset()
            }
        )
        if result.isCurrentOrganization {
            apply(policy: result.output)
        }
        return result.output
    }

    private func apply(policy: ClientPolicyDTO) {
        clientPolicy = policy
        organizationAIPolicy = OrganizationAIPolicy.fromWire(policy.aiPolicy)
    }

    /// Refresh recent KSeF sync runs for the active organization.
    public func refreshSyncRuns() async {
        guard let stack, let organizationID = selectedOrganizationID else { return }
        let generation = organizationGeneration
        operationsState.syncRunsErrorMessage = nil
        do {
            let page = try await stack.client.listSyncRuns(limit: 20)
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            operationsState.syncRuns = page.runs
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where OperationsUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.syncRunsErrorMessage =
                    OperationsUserMessage.classify(error).localizedString
            }
        }
    }

    public func enqueueSync() async {
        guard let stack, let organizationID = selectedOrganizationID,
              canEnqueueSync, !operationsState.isEnqueueingSync
        else { return }
        let generation = organizationGeneration
        operationsState.isEnqueueingSync = true
        defer {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.isEnqueueingSync = false
            }
        }
        operationsState.syncRunsErrorMessage = nil
        do {
            let run = try await stack.client.enqueueSyncRun()
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            operationsState.syncRuns.removeAll { $0.id == run.id }
            operationsState.syncRuns.insert(run, at: 0)
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where OperationsUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.syncRunsErrorMessage =
                    OperationsUserMessage.classify(error).localizedString
            }
        }
    }

    public func refreshDeadLetters() async {
        guard let stack, let organizationID = selectedOrganizationID else { return }
        guard canManageDeadLetters else {
            operationsState.clearDeadLetterAccess()
            return
        }
        let generation = organizationGeneration
        operationsState.deadLettersErrorMessage = nil
        do {
            let page = try await stack.client.listDeadLetters(limit: 50)
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            operationsState.deadLetterJobs = page.jobs
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where OperationsUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.deadLettersErrorMessage =
                    OperationsUserMessage.classify(error).localizedString
            }
        }
    }

    /// Refresh audit events when permitted; no-op without `audit.read`.
    public func refreshAuditEvents() async {
        guard let stack, let organizationID = selectedOrganizationID else { return }
        guard canReadAudit else {
            operationsState.auditEvents = []
            operationsState.auditErrorMessage = nil
            return
        }
        let generation = organizationGeneration
        operationsState.auditErrorMessage = nil
        do {
            let page = try await stack.client.listAuditEvents(limit: 50)
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            operationsState.auditEvents = page.events
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where OperationsUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.auditErrorMessage =
                    OperationsUserMessage.classify(error).localizedString
            }
        }
    }

    /// Update the current device session push token (APNs).
    public func updatePushToken(_ token: String) async {
        guard let stack else { return }
        do {
            // POST /v1/devices updates the authenticated session's push_token.
            _ = try await stack.client.registerDevice(
                DeviceRegistrationDTO(platform: Self.platform, pushToken: token)
            )
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch {
            // ponytail: push registration failures are non-fatal for foreground use.
        }
    }


    public func clearPushToken() async {
        guard let stack else { return }
        do {
            _ = try await stack.client.registerDevice(
                DeviceRegistrationDTO(platform: Self.platform, pushToken: "")
            )
        } catch {}
    }

    public func signOut() async {
        await clearPushToken()
        PushRegistrationController.shared.clearLocalToken()
        await secureWipeAndReset()
    }

    /// Enqueue organization privacy export (summaries + settlements; no raw XML by default).
    @discardableResult
    public func requestOrganizationExport(includeRaw: Bool = false) async throws -> OrganizationExportDTO {
        guard let stack else { throw SessionError.notEnrolled }
        guard let organizationID = selectedOrganizationID else {
            throw APIError.problem(ProblemDetails(
                type: "about:blank", title: "invalidRequest", status: 400,
                code: "invalidRequest", detail: "No organization selected"))
        }
        let generation = organizationGeneration
        if includeRaw, !canExportRawInvoice {
            throw APIError.problem(ProblemDetails(
                type: "about:blank", title: "notAuthorized", status: 403,
                code: "notAuthorized", detail: "Capability invoice.export_raw required"))
        }
        let result = try await OrganizationScopedOperation.runMutation(
            authorize: { [self] in
                try await authorizeLocally(for: .organizationExport)
            },
            perform: {
                try await stack.client.createOrganizationExport(
                    organizationID: organizationID.rawValue,
                    request: OrganizationExportRequestDTO(
                        format: "json",
                        includeRaw: includeRaw
                    )
                )
            },
            isCurrent: { [self] in
                isCurrentOrganization(organizationID, generation: generation)
            },
            secureWipe: { [self] in
                await secureWipeAndReset()
            }
        )
        return result.output
    }

    /// Record deletion request (legal hold), then wipe local session secrets.
    @discardableResult
    public func requestAccountDeletion() async throws -> DeletionRequestDTO {
        guard let stack else { throw SessionError.notEnrolled }
        let result = try await AccountDeletionOperation.run(
            authorize: { [self] in
                try await authorizeLocally(for: .deletionRequest)
            },
            perform: {
                try await stack.client.createDeletionRequest(
                    DeletionRequestCreateDTO(acknowledgeLegalHold: true)
                )
            },
            secureWipe: { [self] in
                PushRegistrationController.shared.clearLocalToken()
                await secureWipeAndReset()
            }
        )
        return result
    }

    @discardableResult
    public func downloadInvoiceSource(id: InvoiceID) async throws -> URL {
        guard let stack, let organizationID = selectedOrganizationID else {
            throw SessionError.notEnrolled
        }
        let generation = organizationGeneration
        guard canExportRawInvoice else {
            throw APIError.problem(ProblemDetails(
                type: "about:blank", title: "notAuthorized", status: 403,
                code: "notAuthorized", detail: "Capability invoice.export_raw required"))
        }
        return try await InvoiceSourceDownloadOperation.run(
            authorize: { [self] in
                try await authorizeLocally(for: .rawXMLDownload)
            },
            download: {
                try await stack.client.downloadInvoiceSource(id: id)
            },
            isCurrent: { [self] in
                isCurrentOrganization(organizationID, generation: generation)
            },
            persist: { data, filename in
                try InvoiceSourceFileStore.store(
                    organizationID: organizationID,
                    invoiceID: id,
                    data: data,
                    suggestedName: filename
                )
            },
            secureWipe: { [self] in
                await secureWipeAndReset()
            }
        )
    }

    /// Resolve an opaque notification event ID after a push/deep link.
    public func openNotificationEvent(id: String) async {
        guard let stack else { return }
        do {
            let event = try await stack.client.notificationEvent(id: id)
            switch event.category {
            case "reconciliation":
                enqueue(.openReconciliationInbox)
            case "import", "sync":
                enqueue(.openSyncHealth)
            default:
                enqueue(.openSyncHealth)
            }
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch {
            // Unknown / unauthorized event — stay put (never trust payload detail).
        }
    }

    /// Requeue a dead-lettered job. Hidden in UI when capability is missing.
    public func requeueDeadLetter(id: String) async {
        guard let stack, let organizationID = selectedOrganizationID,
              canManageDeadLetters,
              !operationsState.requeueingJobIDs.contains(id)
        else { return }
        let generation = organizationGeneration
        operationsState.requeueingJobIDs.insert(id)
        defer {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.requeueingJobIDs.remove(id)
            }
        }
        operationsState.deadLettersErrorMessage = nil
        do {
            _ = try await stack.client.requeueDeadLetterJob(id: id)
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            operationsState.deadLetterJobs.removeAll { $0.id == id }
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where OperationsUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(organizationID, generation: generation) {
                operationsState.deadLettersErrorMessage =
                    OperationsUserMessage.classify(error).localizedString
            }
        }
    }

    /// Switch the active organization. Clears in-memory lists, persists the
    /// preference, re-scopes API headers, and syncs that org's change feed
    /// from its own durable cursor.
    public func selectOrganization(_ id: OrganizationID) async {
        guard organizations.contains(where: { $0.id == id.rawValue }) else { return }
        guard selectedOrganizationID != id else { return }

        UserDefaults.standard.set(id.rawValue, forKey: Self.selectedOrganizationDefaultsKey)
        selectedOrganizationID = id
        clearInMemoryOrgScopedState()

        if let stack {
            await setOrganizationID(id.rawValue, using: stack)
            restartLiveSync(using: stack)
        }
        await synchronize()
    }

    /// Display label for the org picker (name + NIP when present).
    public func organizationDisplayName(_ organization: OrganizationDTO) -> String {
        if let nip = organization.nip, !nip.isEmpty {
            return "\(organization.name) · \(nip)"
        }
        return organization.name
    }

    public var selectedOrganization: OrganizationDTO? {
        guard let selectedOrganizationID else { return nil }
        return organizations.first { $0.id == selectedOrganizationID.rawValue }
    }

    /// Pull Overview projections from `GET /v1/dashboard`.
    public func refreshDashboard() async {
        guard let stack else { return }
        await refreshDashboard(using: stack)
        publishWidgetSnapshot()
    }

    /// Aging report for the Reports screen (`GET /v1/reports/aging`).
    public func loadAgingReport() async -> (report: AgingReportDTO?, errorMessage: String?) {
        guard let stack else { return (nil, String(localized: "Not enrolled")) }
        do {
            try await ensureOrganization(using: stack)
            guard let organizationID = selectedOrganizationID else {
                return (nil, String(localized: "No organization selected"))
            }
            let generation = organizationGeneration
            let report = try await OrganizationScopedOperation.runRead(
                perform: {
                    try await stack.client.agingReport()
                },
                isCurrent: { [self] in
                    isCurrentOrganization(organizationID, generation: generation)
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            return (report, nil)
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return (nil, String(localized: "Session revoked"))
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return (nil, String(localized: "Session revoked"))
        } catch SessionError.notEnrolled {
            reset()
            return (nil, String(localized: "Not enrolled"))
        } catch let error where ContentUserMessage.isCancellation(error) {
            return (nil, nil)
        } catch {
            return (nil, ContentUserMessage.classify(error).localizedString)
        }
    }

    /// Cash-flow report for the Reports screen (`GET /v1/reports/cash-flow`).
    public func loadCashFlowReport() async -> (report: CashFlowReportDTO?, errorMessage: String?) {
        guard let stack else { return (nil, String(localized: "Not enrolled")) }
        do {
            try await ensureOrganization(using: stack)
            guard let organizationID = selectedOrganizationID else {
                return (nil, String(localized: "No organization selected"))
            }
            let generation = organizationGeneration
            let report = try await OrganizationScopedOperation.runRead(
                perform: {
                    try await stack.client.cashFlowReport()
                },
                isCurrent: { [self] in
                    isCurrentOrganization(organizationID, generation: generation)
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            return (report, nil)
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return (nil, String(localized: "Session revoked"))
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return (nil, String(localized: "Session revoked"))
        } catch SessionError.notEnrolled {
            reset()
            return (nil, String(localized: "Not enrolled"))
        } catch let error where ContentUserMessage.isCancellation(error) {
            return (nil, nil)
        } catch {
            return (nil, ContentUserMessage.classify(error).localizedString)
        }
    }

    /// Members for the selected (or given) organization.
    public func loadOrganizationMembers(
        organizationID: String? = nil
    ) async -> (members: [OrganizationMemberDTO], errorMessage: String?) {
        guard let stack else { return ([], String(localized: "Not enrolled")) }
        let orgID = organizationID ?? selectedOrganizationID?.rawValue
        guard let orgID else { return ([], String(localized: "No organization selected")) }
        do {
            try await ensureOrganization(using: stack)
            let requestedOrganizationID = OrganizationID(rawValue: orgID)
            let generation = organizationGeneration
            let list = try await OrganizationScopedOperation.runRead(
                perform: {
                    try await stack.client.listOrganizationMembers(organizationID: orgID)
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        requestedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            return (list.members, nil)
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return ([], String(localized: "Session revoked"))
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return ([], String(localized: "Session revoked"))
        } catch SessionError.notEnrolled {
            reset()
            return ([], String(localized: "Not enrolled"))
        } catch let error where ContentUserMessage.isCancellation(error) {
            return ([], nil)
        } catch {
            return ([], ContentUserMessage.classify(error).localizedString)
        }
    }

    public func updateOrganizationMemberRole(
        organizationID: String? = nil,
        userID: String,
        role: String
    ) async -> (member: OrganizationMemberDTO?, errorMessage: String?) {
        guard canManageOrganization else {
            return (nil, String(localized: "Capability organization.manage required"))
        }
        guard let stack else { return (nil, String(localized: "Not enrolled")) }
        let orgID = organizationID ?? selectedOrganizationID?.rawValue
        guard let orgID else { return (nil, String(localized: "No organization selected")) }
        let requestedOrganizationID = OrganizationID(rawValue: orgID)
        let generation = organizationGeneration
        do {
            let result = try await OrganizationScopedOperation.runMutation(
                authorize: { [self] in
                    try await authorizeLocally(for: .organizationMemberRoleChange)
                },
                perform: {
                    try await stack.client.updateOrganizationMemberRole(
                        organizationID: orgID,
                        userID: userID,
                        role: role
                    )
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        requestedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            guard result.isCurrentOrganization else { return (nil, nil) }
            return (result.output, nil)
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return (nil, String(localized: "Session revoked"))
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return (nil, String(localized: "Session revoked"))
        } catch SessionError.notEnrolled {
            reset()
            return (nil, String(localized: "Not enrolled"))
        } catch let error where ContentUserMessage.isCancellation(error) {
            return (nil, nil)
        } catch {
            return (nil, ContentUserMessage.classify(error).localizedString)
        }
    }

    /// Fetch-on-open invoice detail. On network failure, falls back to the
    /// cached summary (no settlements) so offline browsing still works.
    /// - Returns: `(detail, usedOfflineFallback)`.
    public func loadInvoiceDetail(
        id: InvoiceID
    ) async -> (detail: InvoiceDetailDTO?, usedOfflineFallback: Bool, errorMessage: String?) {
        guard let stack else {
            return (nil, false, String(localized: "Not enrolled"))
        }
        do {
            try await ensureOrganization(using: stack)
            guard let organizationID = selectedOrganizationID else {
                return (nil, false, String(localized: "No organization selected"))
            }
            let generation = organizationGeneration
            let detail = try await OrganizationScopedOperation.runRead(
                perform: {
                    try await stack.invoiceDetailAPI.invoice(id: id)
                },
                isCurrent: { [self] in
                    isCurrentOrganization(organizationID, generation: generation)
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            rememberDocumentRelations(from: detail, detailID: id)
            return (detail, false, nil)
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return (nil, false, String(localized: "Session revoked"))
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return (nil, false, String(localized: "Session revoked"))
        } catch SessionError.notEnrolled {
            reset()
            return (nil, false, String(localized: "Not enrolled"))
        } catch let error where ContentUserMessage.isCancellation(error) {
            return (nil, false, nil)
        } catch {
            if let selectedOrganizationID,
               let cached = try? await stack.store.invoice(
                   id: id,
                   organizationID: selectedOrganizationID
               )
            {
                return (.summaryOnly(cached), true, nil)
            }
            if let listed = invoices.first(where: { $0.id == id }) {
                return (.summaryOnly(listed), true, nil)
            }
            return (
                nil,
                false,
                ContentUserMessage.classify(error).localizedString
            )
        }
    }

    /// Cached summary for a related-invoice link, if present locally.
    public func cachedInvoice(id: InvoiceID) -> InvoiceSummary? {
        invoices.first(where: { $0.id == id })
    }

    private func rememberDocumentRelations(from detail: InvoiceDetailDTO, detailID: InvoiceID) {
        let relations = detail.documentRelations
        guard !relations.isEmpty else { return }
        knownDocumentRelationInvoiceIDs.insert(detailID)
        for relation in relations {
            knownDocumentRelationInvoiceIDs.insert(relation.invoiceID)
        }
    }

    /// Pending reconciliation suggestions for an invoice (not confirmed yet).
    public func pendingSuggestions(for invoiceID: InvoiceID) -> [ReconciliationSuggestion] {
        suggestions.filter { $0.invoiceID == invoiceID }
    }

    private func refreshDashboard(using stack: Stack) async {
        dashboardErrorMessage = nil
        do {
            try await ensureOrganization(using: stack)
            dashboard = try await stack.dashboardAPI.dashboard()
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch {
            dashboardErrorMessage = DashboardUserMessage.classify(error).localizedString
        }
    }

    /// Pull pending suggestions from the API and replace the org-scoped cache.
    public enum ReconciliationRefreshOutcome: Equatable, Sendable {
        case loaded
        case failed
        case sessionUnavailable
        case discardedStaleScope
    }

    @discardableResult
    public func refreshReconciliationInbox() async -> ReconciliationRefreshOutcome {
        guard let stack else { return .sessionUnavailable }
        let generation = organizationGeneration
        reviewErrorMessage = nil
        do {
            try await ensureOrganization(using: stack)
            guard generation == organizationGeneration else {
                return .discardedStaleScope
            }
            guard let selectedOrganizationID else { return .sessionUnavailable }
            let page = try await stack.client.reconciliationInbox(limit: 100)
            guard isCurrentOrganization(selectedOrganizationID, generation: generation) else {
                return .discardedStaleScope
            }
            try await stack.store.replaceSuggestions(
                page.suggestions, organizationID: selectedOrganizationID
            )
            guard isCurrentOrganization(selectedOrganizationID, generation: generation) else {
                return .discardedStaleScope
            }
            suggestions = page.suggestions
            publishWidgetSnapshot()
            return .loaded
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
            return .sessionUnavailable
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return .sessionUnavailable
        } catch SessionError.notEnrolled {
            reset()
            return .sessionUnavailable
        } catch {
            if generation == organizationGeneration {
                reviewErrorMessage = ReconciliationUserMessage.classify(error).localizedString
            }
            return .failed
        }
    }

    /// Write minimized widget snapshot after dashboard / sync / review changes.
    private func publishWidgetSnapshot() {
        guard let selectedOrganizationID else { return }
        let overdue = overdueSummary().count
        let full: WidgetSnapshot
        if let dashboard {
            full = WidgetSnapshot(
                organizationID: selectedOrganizationID.rawValue,
                currencyCode: dashboard.currency,
                receivablesTotal: dashboard.receivablesTotal.rawAmount,
                payablesTotal: dashboard.payablesTotal.rawAmount,
                overdueCount: overdue,
                reviewQueueCount: Int(dashboard.reconciliationPendingCount),
                ksefSyncStatus: dashboard.ksefSync.status,
                ksefLastSuccessAt: dashboard.ksefSync.lastSuccessAt,
                bankImportStatus: dashboard.bankImport.status,
                bankImportLastSuccessAt: dashboard.bankImport.lastSuccessAt
            )
        } else {
            full = WidgetSnapshot(
                organizationID: selectedOrganizationID.rawValue,
                currencyCode: "PLN",
                receivablesTotal: nil,
                payablesTotal: nil,
                overdueCount: overdue,
                reviewQueueCount: suggestions.count,
                ksefSyncStatus: "unknown",
                ksefLastSuccessAt: nil,
                bankImportStatus: "unknown",
                bankImportLastSuccessAt: nil
            )
        }
        // Privacy mode (§29.4): persist redacted snapshot so widgets never show amounts.
        let snapshot = PrivacyModePreference.isEnabled ? full.redacted() : full
        try? widgetSnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Confirm a suggestion. Optimistic concurrency via expectedResourceVersion;
    /// the row stays pending until the server accepts.
    /// - Parameter amount: Optional partial confirm amount (≤ min(available, open)).
    public func confirmSuggestion(
        _ suggestion: ReconciliationSuggestion,
        amount: Money? = nil
    ) async {
        guard reserveSuggestion(suggestion.id) else { return }
        let generation = organizationGeneration
        defer { reservedSuggestionIDs.remove(suggestion.id) }
        do {
            try await authorizeLocally(for: .confirmSuggestion)
        } catch {
            if generation == organizationGeneration {
                reviewErrorMessage = ReconciliationUserMessage.classify(error).localizedString
            }
            return
        }
        guard generation == organizationGeneration else { return }
        await mutateSuggestion(suggestion, action: .confirm(amount: amount))
    }

    /// Reject a suggestion without mutating settlement truth on the server.
    public func rejectSuggestion(
        _ suggestion: ReconciliationSuggestion,
        reason: String? = nil
    ) async {
        guard reserveSuggestion(suggestion.id) else { return }
        let generation = organizationGeneration
        defer { reservedSuggestionIDs.remove(suggestion.id) }
        do {
            try await authorizeLocally(for: .rejectSuggestion)
        } catch {
            if generation == organizationGeneration {
                reviewErrorMessage = ReconciliationUserMessage.classify(error).localizedString
            }
            return
        }
        guard generation == organizationGeneration else { return }
        await mutateSuggestion(suggestion, action: .reject(reason: reason))
    }

    private func reserveSuggestion(_ id: SuggestionID) -> Bool {
        guard !submittingSuggestionIDs.contains(id) else { return false }
        reservedSuggestionIDs.insert(id)
        return true
    }

    /// Upload statement bytes to `POST /v1/bank-imports`.
    public func importBankStatement(
        data: Data,
        formatHint: String,
        organizationID requestedOrganizationID: OrganizationID,
        csvProfileJson: String? = nil
    ) async {
        guard let stack,
              selectedOrganizationID == requestedOrganizationID
        else { return }
        let generation = organizationGeneration
        bankImportErrorMessage = nil
        lastBankImport = nil
        do {
            let body = BankImportCreateDTO(
                formatHint: formatHint,
                contentBase64: data.base64EncodedString(),
                csvProfileJson: csvProfileJson
            )
            let result = try await OrganizationScopedOperation.runMutation(
                perform: {
                    try await stack.client.createBankImport(
                        body,
                        organizationID: requestedOrganizationID
                    )
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        requestedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            if result.isCurrentOrganization {
                lastBankImport = result.output
                // Change feed carries bankTransaction + suggestion upserts.
                await synchronize()
            }
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where FinancialActionUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(requestedOrganizationID, generation: generation) {
                bankImportErrorMessage =
                    FinancialActionUserMessage.classify(error).localizedString
            }
        }
    }

    /// Append-only reverse of the last successful import (`POST .../reverse`).
    public func reverseLastBankImport(reason: String? = nil) async {
        guard let stack, let selectedOrganizationID else { return }
        let generation = organizationGeneration
        guard let importID = lastBankImport?.id else {
            bankImportErrorMessage = String(localized: "No import to reverse.")
            return
        }
        guard !isReversingBankImport else {
            return
        }
        isReversingBankImport = true
        defer {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                isReversingBankImport = false
            }
        }
        bankImportErrorMessage = nil
        do {
            let result = try await OrganizationScopedOperation.runMutation(
                authorize: { [self] in
                    try await authorizeLocally(for: .reverseBankImport)
                },
                perform: {
                    try await stack.client.reverseBankImport(
                        id: importID,
                        reason: reason,
                        organizationID: selectedOrganizationID
                    )
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        selectedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            if result.isCurrentOrganization {
                lastBankImport = result.output
                await synchronize()
            }
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error as APIError where error.isVersionConflict {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                bankImportErrorMessage = String(localized: "Import cannot be reversed (conflict).")
            }
        } catch let error where FinancialActionUserMessage.isCancellation(error) {
            return
        } catch {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                bankImportErrorMessage =
                    FinancialActionUserMessage.classify(error).localizedString
            }
        }
    }


    /// Load bank transactions from the API; on failure keep/show local cache.
    public func refreshBankTransactions() async {
        guard let stack, let selectedOrganizationID else { return }
        let generation = organizationGeneration
        isLoadingBankTransactions = true
        bankTransactionsErrorMessage = nil
        defer {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                isLoadingBankTransactions = false
            }
        }
        do {
            let transactions = try await OrganizationScopedOperation.runRead(
                perform: {
                    let page = try await stack.client.listBankTransactions(limit: 200)
                    let cached = try await stack.store.bankTransactions(
                        organizationID: selectedOrganizationID
                    )
                    if page.transactions.isEmpty, !cached.isEmpty {
                        return cached
                    }
                    return page.transactions
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        selectedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            bankTransactions = transactions
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch let error where FinancialActionUserMessage.isCancellation(error) {
            return
        } catch {
            guard isCurrentOrganization(
                selectedOrganizationID,
                generation: generation
            ) else { return }
            bankTransactionsErrorMessage =
                FinancialActionUserMessage.classify(error).localizedString
            if let cached = try? await stack.store.bankTransactions(
                   organizationID: selectedOrganizationID
               ),
               !cached.isEmpty
            {
                guard isCurrentOrganization(
                    selectedOrganizationID,
                    generation: generation
                ) else { return }
                bankTransactions = cached
            }
        }
    }

    public func createManualSettlement(
        invoiceID: InvoiceID,
        draft: ManualSettlementDraft,
        currency: CurrencyCode,
        expectedResourceVersion: String,
        allowOverpayment: Bool = false
    ) async -> Bool {
        guard let stack else { return false }
        guard let selectedOrganizationID else { return false }
        let generation = organizationGeneration
        guard canCreateSettlement else {
            manualSettlementErrorMessage = String(localized: "Missing settlement.create capability.")
            return false
        }

        let amount: Money
        switch draft.validatedMoney(currency: currency) {
        case .failure(let error):
            manualSettlementErrorMessage = error.description
            return false
        case .success(let validatedAmount):
            amount = validatedAmount
        }

        guard let reservation = manualSettlementActions.reserve(invoiceID) else {
            return false
        }
        defer { manualSettlementActions.release(reservation) }
        manualSettlementErrorMessage = nil

        do {
            try await OrganizationScopedQueueAuthorization.run(
                authorize: { [self] in
                    try await authorizeLocally(for: .manualSettlement)
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        selectedOrganizationID,
                        generation: generation
                    )
                }
            )

            let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let receipt = try await stack.mutations.enqueue(
                .manualSettlement(
                    ManualSettlementMutationPayload(
                        invoiceID: invoiceID.rawValue,
                        amount: amount.rawAmount,
                        currency: currency.rawValue,
                        method: draft.method.rawValue,
                        note: note.isEmpty ? nil : note,
                        expectedResourceVersion: expectedResourceVersion,
                        allowOverpayment: allowOverpayment
                    )
                ),
                organizationID: selectedOrganizationID
            )
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
            let drain = try await stack.mutations.drain(
                organizationID: selectedOrganizationID
            )
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
            if try await stack.mutations.state(receipt.id) == nil {
                if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                    await synchronize()
                }
                return true
            }
            if try await stack.mutations.state(receipt.id) == .conflict {
                if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                    manualSettlementErrorMessage = String(localized:
                        "This invoice changed on the server. Refresh and try again.")
                }
                return false
            }
            if drain.remaining > 0,
               isCurrentOrganization(selectedOrganizationID, generation: generation)
            {
                manualSettlementErrorMessage = String(localized:
                    "Queued offline — will submit when connected. Not server-confirmed.")
            }
            return false
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return false
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return false
        } catch SessionError.notEnrolled {
            reset()
            return false
        } catch let error where FinancialActionUserMessage.isCancellation(error) {
            return false
        } catch {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                manualSettlementErrorMessage =
                    FinancialActionUserMessage.classify(error).localizedString
            }
            return false
        }
    }

    /// Queue a one-to-many bank→invoice allocation (design §8.6). LocalAuth + MutationQueue.
    public func createSplitAllocation(
        bankTransaction: BankTransactionSummary,
        draft: SplitAllocationDraft,
        allowOverpayment: Bool = false
    ) async -> Bool {
        guard let stack else { return false }
        guard let selectedOrganizationID else { return false }
        let generation = organizationGeneration
        guard canCreateSettlement else {
            splitAllocationErrorMessage = String(localized: "Missing settlement.create capability.")
            return false
        }
        var openByInvoice: [InvoiceID: (open: Money, version: String)] = [:]
        for inv in invoices where inv.openAmount.currency == bankTransaction.availableAmount.currency {
            openByInvoice[inv.id] = (inv.openAmount, inv.resourceVersion)
        }
        switch draft.validated(
            available: bankTransaction.availableAmount,
            openByInvoice: openByInvoice,
            allowOverpayment: allowOverpayment
        ) {
        case .failure(let error):
            splitAllocationErrorMessage = error.description
            return false
        case .success(let lines):
            guard let reservation = splitAllocationActions.reserve(bankTransaction.id) else {
                return false
            }
            defer { splitAllocationActions.release(reservation) }
            splitAllocationErrorMessage = nil
            do {
                try await OrganizationScopedQueueAuthorization.run(
                    authorize: { [self] in
                        try await authorizeLocally(for: .splitAllocation)
                    },
                    isCurrent: { [self] in
                        isCurrentOrganization(
                            selectedOrganizationID,
                            generation: generation
                        )
                    }
                )

                let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
                let receipt = try await stack.mutations.enqueue(
                    .splitAllocation(
                        SplitAllocationMutationPayload(
                            bankTransactionID: bankTransaction.id.rawValue,
                            currency: bankTransaction.availableAmount.currency.rawValue,
                            expectedBankTransactionResourceVersion: bankTransaction.resourceVersion,
                            lines: lines.map {
                                SplitAllocationLinePayload(
                                    invoiceID: $0.invoiceID.rawValue,
                                    amount: $0.amount.rawAmount,
                                    expectedResourceVersion: $0.expectedResourceVersion,
                                    allowOverpayment: $0.allowOverpayment
                                )
                            },
                            note: note.isEmpty ? nil : note
                        )
                    ),
                    organizationID: selectedOrganizationID
                )
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                let drain = try await stack.mutations.drain(
                    organizationID: selectedOrganizationID
                )
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                if try await stack.mutations.state(receipt.id) == nil {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        await synchronize()
                        await refreshBankTransactions()
                    }
                    return true
                }
                if try await stack.mutations.state(receipt.id) == .conflict {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        splitAllocationErrorMessage = String(localized:
                            "This bank transaction or an invoice changed on the server. Refresh and try again.")
                    }
                    return false
                }
                if drain.remaining > 0,
                   isCurrentOrganization(selectedOrganizationID, generation: generation)
                {
                    splitAllocationErrorMessage = String(localized:
                        "Queued offline — will submit when connected. Not server-confirmed.")
                }
                return false
            } catch SessionError.sessionRevoked {
                if self.stack != nil {
                    await secureWipeAndReset()
                }
                return false
            } catch let APIError.problem(problem) where problem.requiresSecureWipe {
                await secureWipeAndReset()
                return false
            } catch SessionError.notEnrolled {
                reset()
                return false
            } catch let error where FinancialActionUserMessage.isCancellation(error) {
                return false
            } catch {
                if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                    splitAllocationErrorMessage =
                        FinancialActionUserMessage.classify(error).localizedString
                }
                return false
            }
        }
    }


    /// Queue a many-to-one bank→invoice allocation (design §18.2). LocalAuth + MutationQueue.
    public func createCombineAllocation(
        invoiceID: InvoiceID,
        openAmount: Money,
        expectedResourceVersion: String,
        draft: CombineAllocationDraft,
        allowOverpayment: Bool = false
    ) async -> Bool {
        guard let stack else { return false }
        guard let selectedOrganizationID else { return false }
        let generation = organizationGeneration
        guard canCreateSettlement else {
            combineAllocationErrorMessage = String(localized: "Missing settlement.create capability.")
            return false
        }
        let banks = Dictionary(uniqueKeysWithValues: bankTransactions.map { ($0.id, $0) })
        switch draft.validated(
            open: openAmount,
            expectedInvoiceResourceVersion: expectedResourceVersion,
            banksByID: banks,
            allowOverpayment: allowOverpayment
        ) {
        case .failure(let error):
            combineAllocationErrorMessage = error.description
            return false
        case .success(let validated):
            guard let reservation = combineAllocationActions.reserve(invoiceID) else {
                return false
            }
            defer { combineAllocationActions.release(reservation) }
            combineAllocationErrorMessage = nil
            do {
                try await OrganizationScopedQueueAuthorization.run(
                    authorize: { [self] in
                        try await authorizeLocally(for: .combineAllocation)
                    },
                    isCurrent: { [self] in
                        isCurrentOrganization(
                            selectedOrganizationID,
                            generation: generation
                        )
                    }
                )

                let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
                let receipt = try await stack.mutations.enqueue(
                    .combineAllocation(
                        CombineAllocationMutationPayload(
                            invoiceID: invoiceID.rawValue,
                            currency: openAmount.currency.rawValue,
                            expectedInvoiceResourceVersion: expectedResourceVersion,
                            sources: validated.sources.map {
                                CombineAllocationSourcePayload(
                                    bankTransactionID: $0.bankTransactionID.rawValue,
                                    amount: $0.amount.rawAmount,
                                    expectedResourceVersion: $0.expectedResourceVersion
                                )
                            },
                            note: note.isEmpty ? nil : note,
                            allowOverpayment: allowOverpayment
                        )
                    ),
                    organizationID: selectedOrganizationID
                )
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                let drain = try await stack.mutations.drain(
                    organizationID: selectedOrganizationID
                )
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                if try await stack.mutations.state(receipt.id) == nil {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        await synchronize()
                        await refreshBankTransactions()
                    }
                    return true
                }
                if try await stack.mutations.state(receipt.id) == .conflict {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        combineAllocationErrorMessage = String(localized:
                            "This invoice or a bank transaction changed. Refresh and try again.")
                    }
                    return false
                }
                if drain.remaining > 0,
                   isCurrentOrganization(selectedOrganizationID, generation: generation)
                {
                    combineAllocationErrorMessage = String(localized:
                        "Queued offline — will submit when connected. Not server-confirmed.")
                }
                return false
            } catch SessionError.sessionRevoked {
                if self.stack != nil {
                    await secureWipeAndReset()
                }
                return false
            } catch let APIError.problem(problem) where problem.requiresSecureWipe {
                await secureWipeAndReset()
                return false
            } catch SessionError.notEnrolled {
                reset()
                return false
            } catch let error where FinancialActionUserMessage.isCancellation(error) {
                return false
            } catch {
                if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                    combineAllocationErrorMessage =
                        FinancialActionUserMessage.classify(error).localizedString
                }
                return false
            }
        }
    }

    /// Queue a bank-transaction classify (design §8.6). No settlement; LocalAuth + MutationQueue.
    public func classifyBankTransaction(
        bankTransaction: BankTransactionSummary,
        draft: ClassifyBankTransactionDraft
    ) async -> Bool {
        guard let stack else { return false }
        guard let selectedOrganizationID else { return false }
        let generation = organizationGeneration
        guard canCreateSettlement else {
            classifyBankErrorMessage = String(localized: "Missing settlement.create capability.")
            return false
        }
        guard bankTransaction.availableAmount.decimalValue > 0,
              bankTransaction.classification == nil
        else {
            classifyBankErrorMessage = String(localized: "Transaction is not in the unmatched pool.")
            return false
        }
        switch draft.validated() {
        case .failure(let error):
            classifyBankErrorMessage = error.description
            return false
        case .success(let wire):
            guard let reservation = classifyBankActions.reserve(bankTransaction.id) else {
                return false
            }
            defer { classifyBankActions.release(reservation) }
            classifyBankErrorMessage = nil
            do {
                try await OrganizationScopedQueueAuthorization.run(
                    authorize: { [self] in
                        try await authorizeLocally(for: .classifyBankTransaction)
                    },
                    isCurrent: { [self] in
                        isCurrentOrganization(
                            selectedOrganizationID,
                            generation: generation
                        )
                    }
                )

                let receipt = try await stack.mutations.enqueue(
                    .classifyBankTransaction(
                        ClassifyBankTransactionMutationPayload(
                            bankTransactionID: bankTransaction.id.rawValue,
                            reason: wire.reason,
                            note: wire.note,
                            expectedResourceVersion: bankTransaction.resourceVersion
                        )
                    ),
                    organizationID: selectedOrganizationID
                )
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                let drain = try await stack.mutations.drain(organizationID: selectedOrganizationID)
                await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
                if try await stack.mutations.state(receipt.id) == nil {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        await synchronize()
                        await refreshBankTransactions()
                        await refreshReconciliationInbox()
                    }
                    return true
                }
                if try await stack.mutations.state(receipt.id) == .conflict {
                    if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                        classifyBankErrorMessage = String(localized:
                            "This bank transaction changed. Refresh and try again.")
                        await refreshBankTransactions()
                    }
                    return false
                }
                if drain.remaining > 0,
                   isCurrentOrganization(selectedOrganizationID, generation: generation)
                {
                    classifyBankErrorMessage = String(localized:
                        "Queued offline — will submit when connected. Not server-confirmed.")
                }
                return false
            } catch SessionError.sessionRevoked {
                if self.stack != nil {
                    await secureWipeAndReset()
                }
                return false
            } catch let APIError.problem(problem) where problem.requiresSecureWipe {
                await secureWipeAndReset()
                return false
            } catch SessionError.notEnrolled {
                reset()
                return false
            } catch let error where FinancialActionUserMessage.isCancellation(error) {
                return false
            } catch {
                if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                    classifyBankErrorMessage =
                        FinancialActionUserMessage.classify(error).localizedString
                }
                return false
            }
        }
    }

    /// Queue a local note draft (design §19.4). Never settlement truth.
    public func enqueueLocalNote(
        invoiceID: InvoiceID,
        body: String,
        idempotencyKey: UUID = UUID()
    ) async -> LocalNoteSaveOutcome {
        guard let stack, let selectedOrganizationID else { return .unavailable }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed }
        do {
            let receipt = try await stack.mutations.enqueue(
                .localNote(
                    LocalNoteMutationPayload(invoiceID: invoiceID.rawValue, body: trimmed)
                ),
                organizationID: selectedOrganizationID,
                idempotencyKey: idempotencyKey
            )
            _ = try await stack.mutations.drain(organizationID: selectedOrganizationID)
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
            guard try await stack.mutations.state(receipt.id) == nil else {
                return .failed
            }
            return .savedLocally
        } catch {
            return .failed
        }
    }

    public func reverseSettlement(
        settlementEventID: String,
        reason: String,
        expectedResourceVersion: String
    ) async -> Bool {
        guard let stack, let selectedOrganizationID else { return false }
        let generation = organizationGeneration
        guard canReverseSettlement else {
            settlementReversalErrorMessage = String(localized: "Missing settlement.reverse capability.")
            return false
        }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            settlementReversalErrorMessage = String(localized: "Reason is required.")
            return false
        }
        guard submittingSettlementReversalIDs.insert(settlementEventID).inserted else {
            return false
        }
        defer { submittingSettlementReversalIDs.remove(settlementEventID) }
        settlementReversalErrorMessage = nil
        do {
            let result = try await OrganizationScopedOperation.runMutation(
                authorize: { [self] in
                    try await authorizeLocally(for: .reverseSettlement)
                },
                perform: {
                    try await stack.client.reverseSettlement(
                        id: settlementEventID,
                        reason: trimmed,
                        expectedResourceVersion: expectedResourceVersion,
                        organizationID: selectedOrganizationID
                    )
                },
                isCurrent: { [self] in
                    isCurrentOrganization(
                        selectedOrganizationID,
                        generation: generation
                    )
                },
                secureWipe: { [self] in
                    await secureWipeAndReset()
                }
            )
            if result.isCurrentOrganization {
                await synchronize()
            }
            return true
        } catch let error as APIError where error.isVersionConflict {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                settlementReversalErrorMessage = String(localized:
                    "This invoice changed on the server. Refresh and try again.")
            }
            return false
        } catch SessionError.sessionRevoked {
            if self.stack != nil {
                await secureWipeAndReset()
            }
            return false
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
            return false
        } catch SessionError.notEnrolled {
            reset()
            return false
        } catch let error where FinancialActionUserMessage.isCancellation(error) {
            return false
        } catch {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                settlementReversalErrorMessage =
                    FinancialActionUserMessage.classify(error).localizedString
            }
            return false
        }
    }

    /// Guess a formatHint from a file name / UTI. Unknown → "camt.053".
    public nonisolated static func formatHint(forFileName name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(".csv") { return "csv" }
        if lower.hasSuffix(".sta") || lower.hasSuffix(".mt940") || lower.hasSuffix(".swi") {
            return "mt940"
        }
        if lower.hasSuffix(".xml") { return "camt.053" }
        return "camt.053"
    }

    public nonisolated static let bankImportContentTypes: [UTType] = [
        .xml, .commaSeparatedText, .plainText, .data,
    ]

    // MARK: - Review mutation

    private enum ReviewAction {
        case confirm(amount: Money?)
        case reject(reason: String?)
    }

    private func mutateSuggestion(
        _ suggestion: ReconciliationSuggestion,
        action: ReviewAction
    ) async {
        guard let stack else { return }
        guard let selectedOrganizationID else { return }
        let generation = organizationGeneration
        reviewErrorMessage = nil

        do {
            let command: MutationCommand
            switch action {
            case .confirm(let amount):
                command = .confirmSuggestion(
                    SuggestionMutationPayload(
                        suggestionID: suggestion.id.rawValue,
                        invoiceID: suggestion.invoiceID.rawValue,
                        expectedResourceVersion: suggestion.resourceVersion,
                        amount: amount?.rawAmount,
                        currency: amount?.currency.rawValue
                    )
                )
            case .reject(let reason):
                command = .rejectSuggestion(
                    SuggestionMutationPayload(
                        suggestionID: suggestion.id.rawValue,
                        invoiceID: suggestion.invoiceID.rawValue,
                        expectedResourceVersion: suggestion.resourceVersion,
                        reason: reason
                    )
                )
            }
            let receipt = try await stack.mutations.enqueue(
                command, organizationID: selectedOrganizationID
            )
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)
            let drain = try await stack.mutations.drain(
                organizationID: selectedOrganizationID
            )
            await refreshMutationUI(using: stack, organizationID: selectedOrganizationID)

            let mutationState = try await stack.mutations.state(receipt.id)
            if mutationState == nil {
                // Server ack — drop local cache row; never mark confirmed from enqueue alone.
                try await stack.store.removeSuggestion(
                    id: suggestion.id,
                    organizationID: selectedOrganizationID
                )
                guard isCurrentOrganization(selectedOrganizationID, generation: generation) else {
                    return
                }
                suggestions.removeAll { $0.id == suggestion.id }
                await synchronize()
                return
            }
            guard isCurrentOrganization(selectedOrganizationID, generation: generation) else {
                return
            }
            if mutationState == .conflict {
                let refreshOutcome = await refreshReconciliationInbox()
                if refreshOutcome == .loaded,
                   isCurrentOrganization(selectedOrganizationID, generation: generation)
                {
                    reviewErrorMessage = ReconciliationUserMessage.conflict.localizedString
                }
                return
            }
            if mutationState == .failed {
                let code = try await stack.mutations.all(organizationID: selectedOrganizationID)
                    .first { $0.id == receipt.id }?
                    .lastErrorCode
                if reviewErrorMessage == nil,
                   isCurrentOrganization(selectedOrganizationID, generation: generation)
                {
                    reviewErrorMessage = ReconciliationUserMessage
                        .classify(errorCode: code)
                        .localizedString
                }
                return
            }
            if drain.remaining > 0, reviewErrorMessage == nil {
                reviewErrorMessage = String(localized:
                    "Queued offline — will submit when connected. Not server-confirmed.")
            }
        } catch SessionError.sessionRevoked {
            await secureWipeAndReset()
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipeAndReset()
        } catch SessionError.notEnrolled {
            reset()
        } catch {
            if isCurrentOrganization(selectedOrganizationID, generation: generation) {
                reviewErrorMessage = ReconciliationUserMessage.classify(error).localizedString
            }
        }
    }

    private func refreshMutationUI(
        using stack: Stack,
        organizationID: OrganizationID
    ) async {
        guard selectedOrganizationID == organizationID else { return }
        let generation = organizationGeneration
        do {
            let rows = try await stack.mutations.all(organizationID: organizationID)
            guard isCurrentOrganization(organizationID, generation: generation) else { return }
            pendingMutationCount = rows.filter {
                [.queued, .submitting, .failed, .conflict].contains($0.status)
            }.count
            conflictedMutationIDs = Set(
                rows.filter { $0.status == .conflict }.map(\.id)
            )
            var submitting = Set<SuggestionID>()
            var manual = Set<InvoiceID>()
            var splitBanks = Set<BankTransactionID>()
            var combineInvoices = Set<InvoiceID>()
            var classifyBanks = Set<BankTransactionID>()
            for row in rows where row.status == .queued || row.status == .submitting
                || row.status == .failed
            {
                switch row.kind {
                case .confirmSuggestion, .rejectSuggestion:
                    if let payload = try? JSONDecoder().decode(
                        SuggestionMutationPayload.self, from: row.payload
                    ) {
                        submitting.insert(SuggestionID(rawValue: payload.suggestionID))
                    }
                case .manualSettlement:
                    if let payload = try? JSONDecoder().decode(
                        ManualSettlementMutationPayload.self, from: row.payload
                    ) {
                        manual.insert(InvoiceID(rawValue: payload.invoiceID))
                    }
                case .splitAllocation:
                    if let payload = try? JSONDecoder().decode(
                        SplitAllocationMutationPayload.self, from: row.payload
                    ) {
                        splitBanks.insert(BankTransactionID(rawValue: payload.bankTransactionID))
                    }
                case .combineAllocation:
                    if let payload = try? JSONDecoder().decode(
                        CombineAllocationMutationPayload.self, from: row.payload
                    ) {
                        combineInvoices.insert(InvoiceID(rawValue: payload.invoiceID))
                    }
                case .classifyBankTransaction:
                    if let payload = try? JSONDecoder().decode(
                        ClassifyBankTransactionMutationPayload.self, from: row.payload
                    ) {
                        classifyBanks.insert(BankTransactionID(rawValue: payload.bankTransactionID))
                    }
                case .localNote:
                    break
                }
            }
            queuedSuggestionIDs = submitting
            manualSettlementActions.replaceQueued(with: manual)
            splitAllocationActions.replaceQueued(with: splitBanks)
            combineAllocationActions.replaceQueued(with: combineInvoices)
            classifyBankActions.replaceQueued(with: classifyBanks)
        } catch {
            // ponytail: UI badge refresh failure is non-fatal; next sync retries.
        }
    }

    private func isCurrentOrganization(
        _ organizationID: OrganizationID,
        generation: UInt64
    ) -> Bool {
        stack != nil
            && selectedOrganizationID == organizationID
            && organizationGeneration == generation
    }

    // MARK: - Stack assembly

    private func ensureOrganization(using stack: Stack) async throws {
        // Skip bootstrap only when memberships and capabilities are already warm
        // for the selected org. Org switch clears capabilities to force refresh.
        if let selectedOrganizationID, !organizations.isEmpty, !capabilities.isEmpty {
            await setOrganizationID(selectedOrganizationID.rawValue, using: stack)
            return
        }

        // Prefer the persisted selection before bootstrap so changeCursor /
        // invoice page are already scoped to the active org.
        if let preferred = UserDefaults.standard.string(forKey: Self.selectedOrganizationDefaultsKey),
           !preferred.isEmpty
        {
            await setOrganizationID(preferred, using: stack)
        }

        let bootstrap = try await stack.client.bootstrap()
        organizations = bootstrap.organizations
        capabilities = bootstrap.capabilities
        apply(policy: bootstrap.policy)
        guard !organizations.isEmpty else {
            state = .failed(message: String(localized: "No organization membership"))
            selectedOrganizationID = nil
            return
        }

        let preferredRaw = UserDefaults.standard.string(forKey: Self.selectedOrganizationDefaultsKey)
        let chosen: OrganizationDTO
        if let preferredRaw,
           let match = organizations.first(where: { $0.id == preferredRaw })
        {
            chosen = match
        } else {
            chosen = organizations[0]
        }

        let id = OrganizationID(rawValue: chosen.id)
        selectedOrganizationID = id
        UserDefaults.standard.set(chosen.id, forKey: Self.selectedOrganizationDefaultsKey)
        await setOrganizationID(chosen.id, using: stack)
    }

    private func setOrganizationID(_ id: String?, using stack: Stack) async {
        await stack.client.setOrganizationID(id)
        await stack.generatedOrganizationProvider.setOrganizationID(id)
    }

    private func clearInMemoryOrgScopedState(invalidateGeneration: Bool = true) {
        if invalidateGeneration {
            organizationGeneration &+= 1
        }
        invoices = []
        suggestions = []
        reservedSuggestionIDs = []
        queuedSuggestionIDs = []
        reviewErrorMessage = nil
        localAuthNotice = nil
        pendingMutationCount = 0
        conflictedMutationIDs = []
        lastBankImport = nil
        bankImportErrorMessage = nil
        isReversingBankImport = false
        bankTransactions = []
        bankTransactionsErrorMessage = nil
        isLoadingBankTransactions = false
        manualSettlementActions.reset()
        manualSettlementErrorMessage = nil
        splitAllocationActions.reset()
        splitAllocationErrorMessage = nil
        combineAllocationActions.reset()
        combineAllocationErrorMessage = nil
        classifyBankActions.reset()
        classifyBankErrorMessage = nil
        submittingSettlementReversalIDs = []
        settlementReversalErrorMessage = nil
        lastCursor = nil
        lastSyncError = nil
        capabilities = []
        clientPolicy = nil
        operationsState.clearForOrganizationChange()
        dashboard = nil
        dashboardErrorMessage = nil
        activeInvoiceFilter = InvoiceFilter()
        knownDocumentRelationInvoiceIDs = []
        try? widgetSnapshotStore.clear()
    }

    private func restoreExistingSession() {
        guard
            let urlString = UserDefaults.standard.string(forKey: Self.serverURLDefaultsKey),
            let baseURL = URL(string: urlString),
            // `try?` flattens the inner optional: non-nil means a refresh
            // token is actually stored.
            (try? secureStore.load(account: SessionController.refreshTokenAccount)) != nil
        else {
            state = .unenrolled
            return
        }
        do {
            stack = try makeStack(baseURL: baseURL)
            if let preferred = UserDefaults.standard.string(forKey: Self.selectedOrganizationDefaultsKey),
               !preferred.isEmpty
            {
                selectedOrganizationID = OrganizationID(rawValue: preferred)
            }
            state = .ready
        } catch {
            state = .failed(
                message: EnrollmentUserMessage.classify(error).localizedString
            )
        }
    }

    /// Design §17/§29: destroy encrypted DB, Keychain secrets, and widget snapshot.
    private func secureWipeAndReset() async {
        // Invalidate every suspended organization-scoped operation before the
        // first actor hop. Otherwise a raw download could recreate files after
        // this wipe has removed them.
        organizationGeneration &+= 1
        stopLiveSync()
        if let stack {
            try? await stack.session.signOut() // actor hop; signOut itself is sync
            try? stack.store.destroyEncryptedStore()
        }
        try? InvoiceSourceFileStore.removeAll()
        try? secureStore.delete(account: Self.passphraseAccount)
        try? secureStore.delete(account: SessionController.refreshTokenAccount)
        try? widgetSnapshotStore.clear()
        UserDefaults.standard.removeObject(forKey: Self.selectedOrganizationDefaultsKey)
        stack = nil
        selectedOrganizationID = nil
        organizations = []
        capabilities = []
        clientPolicy = nil
        clearInMemoryOrgScopedState(invalidateGeneration: false)
        pendingCommand = nil
        state = .unenrolled
    }

    private func reset() {
        stopLiveSync()
        stack = nil
        selectedOrganizationID = nil
        organizations = []
        capabilities = []
        clientPolicy = nil
        clearInMemoryOrgScopedState()
        pendingCommand = nil
        state = .unenrolled
    }

    /// Start SSE wake + cursor-poll fallback once per session stack.
    private func ensureLiveSync(using stack: Stack) {
        guard liveSync == nil else { return }
        attachLiveSync(using: stack)
    }

    private func restartLiveSync(using stack: Stack) {
        stopLiveSync()
        attachLiveSync(using: stack)
    }

    private func attachLiveSync(using stack: Stack) {
        let coordinator = SSEWakeCoordinator(transport: stack.client) { [weak self] in
            guard let self else { return }
            await self.synchronize()
        }
        liveSync = coordinator
        liveSyncStateTask = Task { [weak self] in
            for await transportState in await coordinator.transportStates {
                guard let self else { return }
                self.liveSyncTransportState = transportState
            }
        }
        Task { await coordinator.start() }
    }

    private func stopLiveSync() {
        liveSyncStateTask?.cancel()
        liveSyncStateTask = nil
        let coordinator = liveSync
        liveSync = nil
        liveSyncTransportState = .idle
        if let coordinator {
            Task { await coordinator.stop() }
        }
    }

    private func makeStack(baseURL: URL) throws -> Stack {
        let session = SessionController(baseURL: baseURL, store: secureStore)
        let client = KSeFAPIClient(
            configuration: APIClientConfiguration(baseURL: baseURL, tokenProvider: session)
        )
        let generatedOrganizationProvider = OpenAPIMutableOrganizationProvider()
        let generatedClient = OpenAPILiveClientFactory.makeClient(
            serverURL: baseURL,
            tokenProvider: session,
            organizationProvider: generatedOrganizationProvider
        )
        let dashboardAPI = GeneratedDashboardAPI(client: generatedClient)
        let invoiceDetailAPI = GeneratedInvoiceDetailAPI(client: generatedClient)
        let bankTransactionAPI = GeneratedBankTransactionAPI(client: generatedClient)
        // ponytail: the encrypted cache opens synchronously on the main actor
        // at launch; move to a startup task if file I/O ever shows up in hangs.
        let database = try EncryptedDatabase(
            url: try Self.databaseURL(),
            passphrase: try databasePassphrase()
        )
        let store = LocalStore(database: database)
        let engine = ClientSyncEngine(feed: client, store: store)
        let mutations = MutationQueue(
            store: store,
            submitter: APIMutationSubmitter(client: client)
        )
        return Stack(
            session: session,
            client: client,
            generatedOrganizationProvider: generatedOrganizationProvider,
            dashboardAPI: dashboardAPI,
            invoiceDetailAPI: invoiceDetailAPI,
            bankTransactionAPI: bankTransactionAPI,
            store: store,
            engine: engine,
            mutations: mutations
        )
    }

    /// Loads the SQLCipher passphrase, generating 32 random bytes on first run.
    private func databasePassphrase() throws -> Data {
        if let existing = try secureStore.load(account: Self.passphraseAccount) {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw SecureStoreError(status: status)
        }
        let passphrase = Data(bytes)
        try secureStore.save(passphrase, account: Self.passphraseAccount)
        return passphrase
    }

    private static func databaseURL() throws -> URL {
        let directory = try FileManager.default
            .url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            .appendingPathComponent("KSeFolio", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        return directory.appendingPathComponent("cache.db")
    }

    private static var platform: String {
        #if os(macOS)
        "macos"
        #else
        "ios"
        #endif
    }
}
