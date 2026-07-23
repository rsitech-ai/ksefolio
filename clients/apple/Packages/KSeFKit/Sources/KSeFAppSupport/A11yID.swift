/// Stable accessibility identifiers for critical flows (UI tests + VoiceOver automation).
///
/// Values are the contract; keep them stable once UI tests or scripts depend on them.
public enum A11yID {
    public static let enrollServerURL = "enrollment.serverURL"
    public static let enrollToken = "enrollment.token"
    public static let enrollSubmit = "enrollment.submit"
    public static let enrollOIDC = "enrollment.oidc"
    public static let enrollOIDCIssuer = "enrollment.oidc.issuer"
    public static let enrollOIDCError = "enrollment.oidc.error"
    public static let enrollOIDCRetry = "enrollment.oidc.retry"

    public static let overviewRefresh = "overview.refresh"
    public static let overviewSwitchOrganization = "overview.switchOrganization"

    public static let invoicesSynchronize = "invoices.synchronize"
    public static let invoicesSearch = "invoices.search"
    public static let invoicesClearFilters = "invoices.clearFilters"

    /// Invoice detail primary actions (not a full-detail VoiceOver pass).
    public static let invoiceDetailDownloadSource = "invoiceDetail.downloadSource"
    public static let invoiceDetailReverseSettlement = "invoiceDetail.reverseSettlement"
    public static let invoiceDetailGenerateSummary = "invoiceDetail.generateSummary"
    public static let invoiceDetailSaveLocalNote = "invoiceDetail.saveLocalNote"
    public static let invoiceDetailRecordManualSettlement = "invoiceDetail.recordManualSettlement"

    public static let reviewRefresh = "review.refresh"
    public static let reviewConfirm = "review.confirm"
    public static let reviewReject = "review.reject"
    public static let reviewFxMismatch = "review.fxMismatch"
    public static let reviewAnomalyBadge = "review.anomalyBadge"

    public static let bankRefresh = "bank.refresh"
    public static let bankClassify = "bank.classify"
    public static let bankClassifySubmit = "bank.classify.submit"

    /// Banking import primary actions (not a full Banking VoiceOver pass).
    public static let bankImportChooseFile = "bank.import.chooseFile"
    public static let bankImportReverse = "bank.import.reverse"

    public static let operationsRefresh = "operations.refresh"
    public static let operationsTriggerSync = "operations.triggerSync"
    public static let operationsDegradedSync = "operations.degradedSync"
    public static let operationsRequeue = "operations.requeue"

    public static let reportsRefresh = "reports.refresh"
    public static let reportsSummary = "reports.summary"
    public static let reportsCashFlowSummary = "reports.cashFlowSummary"

    public static let settingsPrivacyMode = "settings.privacyMode"
    public static let settingsRequireLocalAuth = "settings.requireLocalAuth"
    public static let settingsAnomalyIndicators = "settings.anomalyIndicators"
    public static let settingsExport = "settings.export"
    public static let settingsDeletion = "settings.deletion"

    /// Organization Members primary actions (not a full Members VoiceOver pass).
    public static let membersRefresh = "members.refresh"
    public static let membersRow = "members.row"
    public static let membersRolePicker = "members.rolePicker"

    public static let tabOverview = "tab.overview"
    public static let tabInvoices = "tab.invoices"
    public static let tabReview = "tab.review"
    public static let tabMore = "tab.more"

    /// Critical IDs that must stay non-empty and unique (package-level guard).
    public static let criticalIDs: [String] = [
        enrollServerURL,
        enrollToken,
        enrollSubmit,
        overviewRefresh,
        overviewSwitchOrganization,
        invoicesSynchronize,
        invoicesSearch,
        invoiceDetailDownloadSource,
        invoiceDetailReverseSettlement,
        invoiceDetailGenerateSummary,
        invoiceDetailSaveLocalNote,
        invoiceDetailRecordManualSettlement,
        reviewRefresh,
        reviewConfirm,
        reviewReject,
        bankRefresh,
        bankClassify,
        bankClassifySubmit,
        bankImportChooseFile,
        bankImportReverse,
        operationsRefresh,
        operationsTriggerSync,
        reportsRefresh,
        reportsSummary,
        reportsCashFlowSummary,
        settingsPrivacyMode,
        settingsRequireLocalAuth,
        settingsAnomalyIndicators,
        settingsExport,
        settingsDeletion,
        membersRefresh,
        membersRow,
        membersRolePicker,
        tabOverview,
        tabInvoices,
        tabReview,
        tabMore,
    ]
}
