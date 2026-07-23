import Testing

@testable import KSeFAppSupport

@Suite
struct FinancialActionReservationStateTests {
    @Test
    func reservesBeforeSuspensionAndRejectsDuplicateActions() {
        var state = FinancialActionReservationState<String>()

        let reservation = state.reserve("invoice-1")
        let duplicateReservation = state.reserve("invoice-1")

        #expect(reservation != nil)
        #expect(duplicateReservation == nil)
        #expect(state.activeIDs == ["invoice-1"])
    }

    @Test
    func queuedAndLocallyReservedActionsRemainIndependent() {
        var state = FinancialActionReservationState<String>()
        state.replaceQueued(with: ["queued"])
        let reservation = state.reserve("authorizing")

        #expect(reservation != nil)

        state.replaceQueued(with: ["new-queued"])
        #expect(state.activeIDs == ["authorizing", "new-queued"])

        if let reservation {
            state.release(reservation)
        }
        let queuedReservation = state.reserve("new-queued")

        #expect(state.activeIDs == ["new-queued"])
        #expect(queuedReservation == nil)
    }

    @Test
    func resetClearsQueuedAndReservedActions() {
        var state = FinancialActionReservationState<String>()
        state.replaceQueued(with: ["queued"])
        let authorizingReservation = state.reserve("authorizing")

        #expect(authorizingReservation != nil)

        state.reset()
        let wasEmptyAfterReset = state.activeIDs.isEmpty
        let newReservation = state.reserve("queued")

        #expect(wasEmptyAfterReset)
        #expect(newReservation != nil)
    }

    @Test
    func staleReleaseDoesNotRemoveANewerReservationForTheSameID() {
        var state = FinancialActionReservationState<String>()
        let staleReservation = state.reserve("shared")
        state.reset()
        let currentReservation = state.reserve("shared")

        if let staleReservation {
            state.release(staleReservation)
        }

        #expect(currentReservation != nil)
        #expect(state.activeIDs == ["shared"])
    }
}
