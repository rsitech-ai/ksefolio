import Foundation
import Testing

@testable import KSeFAppSupport

@Suite struct PKCETests {
    @Test func s256ChallengeMatchesRFC7636AppendixB() throws {
        let pair = try PKCEPair.from(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pair.method == "S256")
        #expect(pair.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(!pair.challenge.contains("="))
    }

    @Test func generatedVerifierIsURLSafeAndLongEnough() throws {
        let pair = try PKCEPair.generate()
        #expect(pair.verifier.count >= 43)
        #expect(pair.method == PKCEPair.methodS256)
        let roundTrip = try PKCEPair.from(verifier: pair.verifier)
        #expect(roundTrip.challenge == pair.challenge)
    }

    @Test func rejectsShortVerifier() {
        #expect(throws: PKCEError.invalidVerifierLength) {
            try PKCEPair.from(verifier: "too-short")
        }
    }
}

@Suite struct OIDCConfigurationTests {
    @Test func authorizeURLIncludesPKCEAndState() throws {
        let config = OIDCConfiguration(
            serverBaseURL: URL(string: "http://127.0.0.1:8080")!,
            redirectURI: URL(string: "ksef://auth/callback")!,
            isEnabled: true
        )
        let pkce = try PKCEPair.from(verifier: String(repeating: "a", count: 43))
        let url = try config.authorizeURL(
            pkce: pkce,
            state: "state-1",
            nonce: "nonce-1",
            platform: "macos"
        )
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let map = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
        #expect(map["code_challenge"] == pkce.challenge)
        #expect(map["code_challenge_method"] == "S256")
        #expect(map["state"] == "state-1")
        #expect(map["nonce"] == "nonce-1")
        #expect(map["platform"] == "macos")
        #expect(map["redirect_uri"] == "ksef://auth/callback")
    }
}
