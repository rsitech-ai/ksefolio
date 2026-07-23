import Foundation

import KSeFAPI

/// Runs an organization-scoped request behind the active lifecycle fence.
///
/// The current-organization predicate is checked after each suspension. A
/// revocation discovered by this request performs the same secure wipe as sync
/// and normalizes outward failure so server problem details never reach UI.
enum OrganizationScopedOperation {
    @MainActor
    static func runRead<Output>(
        authorize: () async throws -> Void = {},
        perform: () async throws -> Output,
        isCurrent: () -> Bool,
        secureWipe: () async -> Void
    ) async throws -> Output {
        do {
            try await authorize()
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }

            let output = try await perform()
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            return output
        } catch SessionError.sessionRevoked {
            await secureWipe()
            throw SessionError.sessionRevoked
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipe()
            throw SessionError.sessionRevoked
        } catch {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            throw error
        }
    }

    /// Runs a mutation without turning a committed server response into a
    /// client-visible failure. The caller may apply the returned value to local
    /// state only when `isCurrentOrganization` is true.
    @MainActor
    static func runMutation<Output>(
        authorize: () async throws -> Void = {},
        perform: () async throws -> Output,
        isCurrent: () -> Bool,
        secureWipe: () async -> Void
    ) async throws -> (output: Output, isCurrentOrganization: Bool) {
        do {
            try await authorize()
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }

            let output = try await perform()
            // The server has acknowledged the mutation. Do not convert that
            // committed result into a failure or invite a duplicate retry.
            return (output, isCurrent())
        } catch SessionError.sessionRevoked {
            await secureWipe()
            throw SessionError.sessionRevoked
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipe()
            throw SessionError.sessionRevoked
        } catch {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            throw error
        }
    }
}

/// Verifies that local authentication did not outlive the organization that
/// authorized a queued financial action. Once an action is durably enqueued,
/// its queue and committed-response semantics take over.
enum OrganizationScopedQueueAuthorization {
    @MainActor
    static func run(
        authorize: () async throws -> Void,
        isCurrent: () -> Bool
    ) async throws {
        try await authorize()
        try Task.checkCancellation()
        guard isCurrent() else {
            throw CancellationError()
        }
    }
}

/// Account deletion has stricter completion semantics than org mutations:
/// once the server acknowledges it, local secrets and caches must be wiped
/// even if the initiating UI task was cancelled while the request was running.
enum AccountDeletionOperation {
    @MainActor
    static func run<Output>(
        authorize: () async throws -> Void,
        perform: () async throws -> Output,
        secureWipe: () async -> Void
    ) async throws -> Output {
        do {
            try await authorize()
            try Task.checkCancellation()
            let output = try await perform()
            await secureWipe()
            return output
        } catch SessionError.sessionRevoked {
            await secureWipe()
            throw SessionError.sessionRevoked
        } catch let APIError.problem(problem) where problem.requiresSecureWipe {
            await secureWipe()
            throw SessionError.sessionRevoked
        }
    }
}
