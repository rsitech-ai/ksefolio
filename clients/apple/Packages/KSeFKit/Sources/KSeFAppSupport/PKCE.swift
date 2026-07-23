import CryptoKit
import Foundation

/// RFC 7636 PKCE verifier + S256 challenge.
public struct PKCEPair: Sendable, Equatable {
    public let verifier: String
    public let challenge: String
    public let method: String

    public static let methodS256 = "S256"

    /// Cryptographically random verifier (43–128 unreserved chars).
    public static func generate(byteCount: Int = 32) throws -> PKCEPair {
        var bytes = [UInt8](repeating: 0, count: max(32, min(96, byteCount)))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw PKCEError.entropyUnavailable(status)
        }
        let verifier = Self.base64URLEncode(Data(bytes))
        return try Self.from(verifier: verifier)
    }

    public static func from(verifier: String) throws -> PKCEPair {
        guard (43...128).contains(verifier.count) else {
            throw PKCEError.invalidVerifierLength
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard verifier.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw PKCEError.invalidVerifierCharacters
        }
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(digest))
        return PKCEPair(verifier: verifier, challenge: challenge, method: methodS256)
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum PKCEError: Error, Equatable {
    case entropyUnavailable(OSStatus)
    case invalidVerifierLength
    case invalidVerifierCharacters
}
