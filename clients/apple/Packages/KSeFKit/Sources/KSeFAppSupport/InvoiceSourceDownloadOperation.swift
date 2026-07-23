import Foundation

/// Runs one raw-invoice download behind an organization lifecycle fence.
///
/// The caller owns the current-organization predicate. It is checked after
/// every suspension and before persistence, so an organization switch,
/// sign-out, or remote secure wipe cannot leave raw XML behind.
enum InvoiceSourceDownloadOperation {
    @MainActor
    static func run(
        authorize: () async throws -> Void,
        download: () async throws -> (Data, String?),
        isCurrent: () -> Bool,
        persist: (Data, String?) throws -> URL,
        secureWipe: () async -> Void
    ) async throws -> URL {
        let (data, filename) = try await OrganizationScopedOperation.runRead(
            authorize: authorize,
            perform: download,
            isCurrent: isCurrent,
            secureWipe: secureWipe
        )
        return try persist(data, filename)
    }
}
