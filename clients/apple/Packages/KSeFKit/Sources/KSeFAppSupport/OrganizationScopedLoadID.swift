import KSeFDomain

/// Stable SwiftUI task identity for organization-owned content.
///
/// A task keyed by this value is cancelled and relaunched when either the
/// active organization or the requested resource changes.
public struct OrganizationScopedLoadID: Hashable, Sendable {
    public let organizationID: OrganizationID?
    public let resourceID: String

    public init(
        organizationID: OrganizationID?,
        resourceID: String
    ) {
        self.organizationID = organizationID
        self.resourceID = resourceID
    }
}

/// Tracks which organization-scoped SwiftUI load may still publish state.
public struct OrganizationScopedLoadState: Equatable, Sendable {
    private var activeID: OrganizationScopedLoadID?
    private var requestGeneration: UInt64 = 0

    public init() {}

    /// Starts a load and returns the only token allowed to publish its result.
    public mutating func start(
        _ id: OrganizationScopedLoadID
    ) -> OrganizationScopedLoadRequest {
        let scopeChanged = activeID != id
        requestGeneration &+= 1
        activeID = id
        return OrganizationScopedLoadRequest(
            id: id,
            generation: requestGeneration,
            scopeChanged: scopeChanged
        )
    }

    /// Returns true only for the most recently started request.
    public func accepts(_ request: OrganizationScopedLoadRequest) -> Bool {
        activeID == request.id && requestGeneration == request.generation
    }

    public func isActive(_ id: OrganizationScopedLoadID) -> Bool {
        activeID == id
    }

    /// Captures the current load generation for a child action.
    ///
    /// The returned token expires when a refresh starts or the view switches
    /// organization/resource scope, so late child completions cannot republish
    /// state owned by an earlier request.
    public func currentRequest(
        for id: OrganizationScopedLoadID
    ) -> OrganizationScopedLoadRequest? {
        guard activeID == id else { return nil }
        return OrganizationScopedLoadRequest(
            id: id,
            generation: requestGeneration,
            scopeChanged: false
        )
    }
}

public struct OrganizationScopedLoadRequest: Equatable, Sendable {
    fileprivate let id: OrganizationScopedLoadID
    fileprivate let generation: UInt64
    public let scopeChanged: Bool
}
