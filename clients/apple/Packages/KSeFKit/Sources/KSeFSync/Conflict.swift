import Foundation

/// Preserved local intent after a 409 version conflict.
///
/// Never resolved with last-write-wins — the user must review server state.
public struct ResourceConflict: Sendable, Equatable, Identifiable {
    public var id: UUID { mutationID }
    public let mutationID: UUID
    public let kind: PendingMutationKind
    public let expectedVersion: String?
    public let serverVersion: String?
    public let message: String

    public init(
        mutationID: UUID,
        kind: PendingMutationKind,
        expectedVersion: String? = nil,
        serverVersion: String? = nil,
        message: String = "Resource version conflict"
    ) {
        self.mutationID = mutationID
        self.kind = kind
        self.expectedVersion = expectedVersion
        self.serverVersion = serverVersion
        self.message = message
    }
}
