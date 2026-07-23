import Foundation
import Testing
import KSeFDomain

@Suite struct PrivacyMaskingTests {
    @Test func amountPassthroughWhenDisabled() {
        #expect(PrivacyMasking.amount("1 234,56 zł", enabled: false) == "1 234,56 zł")
        #expect(PrivacyMasking.amount("0.00", enabled: false) == "0.00")
    }

    @Test func amountMaskedWhenEnabled() {
        #expect(PrivacyMasking.amount("999.99", enabled: true) == PrivacyMasking.maskedAmountPlaceholder)
        #expect(PrivacyMasking.amount("", enabled: true) == PrivacyMasking.maskedAmountPlaceholder)
    }

    @Test func counterpartyPassthroughWhenDisabled() {
        #expect(PrivacyMasking.counterparty("Acme Sp. z o.o.", enabled: false) == "Acme Sp. z o.o.")
    }

    @Test func counterpartyMaskedWhenEnabled() {
        #expect(
            PrivacyMasking.counterparty("Acme Sp. z o.o.", enabled: true)
                == PrivacyMasking.maskedCounterpartyPlaceholder
        )
        #expect(PrivacyMasking.counterparty("", enabled: true) == PrivacyMasking.maskedCounterpartyPlaceholder)
    }

    @Test func remittancePassthroughWhenDisabled() {
        #expect(PrivacyMasking.remittance("FV/2026/0001 payment", enabled: false) == "FV/2026/0001 payment")
    }

    @Test func remittanceMaskedWhenEnabled() {
        #expect(
            PrivacyMasking.remittance("FV/2026/0001 payment", enabled: true)
                == PrivacyMasking.maskedRemittancePlaceholder
        )
        #expect(PrivacyMasking.remittance("", enabled: true) == PrivacyMasking.maskedRemittancePlaceholder)
    }

    @Test func preferenceKeyIsStable() {
        #expect(PrivacyModePreference.defaultsKey == "KSeFolioPrivacyModeEnabled")
    }
}
