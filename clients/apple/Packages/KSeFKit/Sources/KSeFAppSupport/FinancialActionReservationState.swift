import Foundation

struct FinancialActionReservationState<ID: Hashable & Sendable>: Sendable {
    struct Reservation: Equatable, Sendable {
        fileprivate let id: ID
        fileprivate let token: UUID
    }

    private var reservationTokens: [ID: UUID] = [:]
    private var queuedIDs: Set<ID> = []

    var activeIDs: Set<ID> {
        Set(reservationTokens.keys).union(queuedIDs)
    }

    mutating func reserve(_ id: ID) -> Reservation? {
        guard !activeIDs.contains(id) else {
            return nil
        }

        let token = UUID()
        reservationTokens[id] = token
        return Reservation(id: id, token: token)
    }

    mutating func release(_ reservation: Reservation) {
        guard reservationTokens[reservation.id] == reservation.token else {
            return
        }
        reservationTokens.removeValue(forKey: reservation.id)
    }

    mutating func replaceQueued(with ids: Set<ID>) {
        queuedIDs = ids
    }

    mutating func reset() {
        reservationTokens.removeAll()
        queuedIDs.removeAll()
    }
}
