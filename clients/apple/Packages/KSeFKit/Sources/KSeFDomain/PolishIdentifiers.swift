/// Deterministic validation for Polish financial identifiers.
/// These are the exact-match anchors that semantic search must never override.
public enum PolishIdentifiers {
    /// NIP: 10 digits with a weighted mod-11 checksum.
    public static func isValidNIP(_ input: String) -> Bool {
        let digits = input.filter(\.isNumber)
        guard digits.count == 10,
              digits.count == input.filter({ $0 != "-" && $0 != " " }).count
        else { return false }
        let values = digits.compactMap { $0.wholeNumberValue }
        let weights = [6, 5, 7, 2, 3, 4, 5, 6, 7]
        let sum = zip(weights, values).reduce(0) { $0 + $1.0 * $1.1 }
        let check = sum % 11
        return check != 10 && check == values[9]
    }

    /// IBAN mod-97 check (ISO 13616). Accepts spaces.
    public static func isValidIBAN(_ input: String) -> Bool {
        let iban = input.replacingOccurrences(of: " ", with: "").uppercased()
        guard iban.count >= 15, iban.count <= 34,
              iban.allSatisfy({ $0.isLetter || $0.isNumber })
        else { return false }
        let rearranged = iban.dropFirst(4) + iban.prefix(4)
        var remainder = 0
        for character in rearranged {
            guard let value = character.isNumber
                ? character.wholeNumberValue
                : character.isLetter ? Int(character.asciiValue! - 55) : nil
            else { return false }
            // Digits contribute one decimal digit, letters two (10...35).
            remainder = (remainder * (value > 9 ? 100 : 10) + value) % 97
        }
        return remainder == 1
    }

    /// KSeF reference number shape: `NIP-DATE-HEX12-HEX2`.
    /// ponytail: shape check only; the server owns authoritative validation.
    public static func looksLikeKSeFNumber(_ input: String) -> Bool {
        let parts = input.split(separator: "-")
        guard parts.count == 4 else { return false }
        let isHex: (Substring) -> Bool = {
            $0.allSatisfy { $0.isNumber || ("A"..."F").contains(String($0)) }
        }
        return parts[0].count == 10 && parts[0].allSatisfy(\.isNumber)
            && parts[1].count == 8 && parts[1].allSatisfy(\.isNumber)
            && parts[2].count == 12 && isHex(parts[2])
            && parts[3].count == 2 && isHex(parts[3])
    }
}
