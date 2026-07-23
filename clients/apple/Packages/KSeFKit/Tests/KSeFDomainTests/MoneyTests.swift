import Foundation
import Testing

@testable import KSeFDomain

@Suite struct MoneyTests {
    @Test func preservesExactServerString() throws {
        let money = try #require(Money(rawAmount: "1234.560", currency: .pln))
        #expect(money.rawAmount == "1234.560")
        #expect(money.decimalValue == Decimal(string: "1234.56"))
    }

    @Test(arguments: ["", "1,5", "1.2.3", "abc", "1e5", ".5", "5.", "--1", "1 000"])
    func rejectsMalformedAmounts(_ raw: String) {
        #expect(Money(rawAmount: raw, currency: .pln) == nil)
    }

    @Test func addsExactly() throws {
        let a = try #require(Money(rawAmount: "0.10", currency: .pln))
        let b = try #require(Money(rawAmount: "0.20", currency: .pln))
        let sum = try #require(a.adding(b))
        #expect(sum.decimalValue == Decimal(string: "0.3"))
    }

    @Test func refusesCrossCurrencyArithmetic() throws {
        let pln = try #require(Money(rawAmount: "1.00", currency: .pln))
        let eur = try #require(Money(rawAmount: "1.00", currency: .eur))
        #expect(pln.adding(eur) == nil)
    }

    @Test func decodesFromContractShape() throws {
        let json = Data(#"{"amount":"-42.07","currency":"EUR"}"#.utf8)
        let money = try JSONDecoder().decode(Money.self, from: json)
        #expect(money.isNegative)
        #expect(money.currency == .eur)
    }

    @Test func failsDecodingInvalidAmount() {
        let json = Data(#"{"amount":"4.2e1","currency":"EUR"}"#.utf8)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Money.self, from: json)
        }
    }
}

@Suite struct StateDecodingTests {
    @Test func unknownPaymentStateIsPreserved() throws {
        let state = try JSONDecoder().decode(
            PaymentState.self, from: Data(#""futureState""#.utf8)
        )
        #expect(state == .unknown(rawValue: "futureState"))
        let reencoded = try JSONEncoder().encode(state)
        #expect(String(decoding: reencoded, as: UTF8.self) == #""futureState""#)
    }
}

@Suite struct PolishIdentifierTests {
    // 5260250274 is a well-known public NIP with a valid checksum.
    @Test func validNIP() {
        #expect(PolishIdentifiers.isValidNIP("5260250274"))
        #expect(PolishIdentifiers.isValidNIP("526-025-02-74"))
    }

    @Test(arguments: ["5260250275", "123", "526025027a", "12345678901"])
    func invalidNIP(_ nip: String) {
        #expect(!PolishIdentifiers.isValidNIP(nip))
    }

    @Test func validIBAN() {
        // Standard ISO 13616 test value and a synthetic Polish account.
        #expect(PolishIdentifiers.isValidIBAN("GB82 WEST 1234 5698 7654 32"))
        #expect(PolishIdentifiers.isValidIBAN("PL61109010140000071219812874"))
    }

    @Test func invalidIBAN() {
        #expect(!PolishIdentifiers.isValidIBAN("PL61109010140000071219812875"))
        #expect(!PolishIdentifiers.isValidIBAN("XX00"))
    }

    @Test func ksefNumberShape() {
        #expect(PolishIdentifiers.looksLikeKSeFNumber("5260250274-20260615-0123456789AB-CD"))
        #expect(!PolishIdentifiers.looksLikeKSeFNumber("FV/2026/001"))
        #expect(!PolishIdentifiers.looksLikeKSeFNumber("5260250274-2026-0123456789AB-CD"))
    }
}
