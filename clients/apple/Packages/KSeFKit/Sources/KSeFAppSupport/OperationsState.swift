import KSeFAPI

/// Organization-scoped state rendered by Operations.
///
/// Keeping the reset policies on one value prevents a capability-specific
/// refresh from accidentally clearing an unrelated Operations section.
struct OperationsState: Equatable {
    var syncRuns: [SyncRunDTO] = []
    var syncRunsErrorMessage: String?
    var isEnqueueingSync = false
    var deadLetterJobs: [DeadLetterJobDTO] = []
    var deadLettersErrorMessage: String?
    var requeueingJobIDs: Set<String> = []
    var auditEvents: [AuditEventDTO] = []
    var auditErrorMessage: String?

    mutating func clearDeadLetterAccess() {
        deadLetterJobs = []
        deadLettersErrorMessage = nil
        requeueingJobIDs = []
    }

    mutating func clearForOrganizationChange() {
        self = OperationsState()
    }
}
