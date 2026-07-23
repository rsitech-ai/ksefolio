import Foundation
import OpenAPIURLSession
import Testing

import KSeFOpenAPIGenerated

/// Compile-linked spike only: generated Types/Client build in `swift test`.
/// Hand-written `KSeFAPI` remains the shipping client.
struct GeneratedTypeSmokeTests {
    @Test func moneyDecodesFromJSON() throws {
        let data = Data(#"{"amount":"1230.00","currency":"PLN"}"#.utf8)
        let money = try JSONDecoder().decode(Components.Schemas.Money.self, from: data)
        #expect(money.amount == "1230.00")
        #expect(money.currency == "PLN")
    }

    @Test func moneyInstantiates() {
        let money = Components.Schemas.Money(amount: "0.01", currency: "EUR")
        #expect(money.amount == "0.01")
        #expect(money.currency == "EUR")
    }

    @Test func generatedClientInstantiatesWithURLSessionTransport() throws {
        let client = Client(
            serverURL: URL(string: "http://127.0.0.1:18080")!,
            transport: URLSessionTransport()
        )
        // Touch the value so the linker keeps Client + transport wiring.
        _ = String(describing: client)
    }
}
