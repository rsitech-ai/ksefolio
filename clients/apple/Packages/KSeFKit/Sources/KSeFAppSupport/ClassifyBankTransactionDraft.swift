import Foundation

/// Validated draft for `POST /v1/bank-transactions/{id}/classify` (design §8.6).
public struct ClassifyBankTransactionDraft: Sendable, Equatable {
    public enum Reason: String, Sendable, CaseIterable, Identifiable {
        case duplicate, irrelevant, other
        public var id: String { rawValue }
        /// English source key resolved via app String Catalog (`Localizable.xcstrings`).
        public var label: String {
            switch self {
            case .duplicate: String(localized: "Duplicate")
            case .irrelevant: String(localized: "Irrelevant")
            case .other: String(localized: "Other")
            }
        }
    }
    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case noteRequiredForOther
        /// Closed catalog key; shown on classify validation banner.
        public var description: String {
            switch self {
            case .noteRequiredForOther:
                String(localized: "Add a note when reason is Other.")
            }
        }
    }
    public var reason: Reason
    public var note: String
    public init(reason: Reason = .duplicate, note: String = "") {
        self.reason = reason; self.note = note
    }
    public func validated() -> Result<(reason: String, note: String?), ValidationError> {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if reason == .other, trimmed.isEmpty { return .failure(.noteRequiredForOther) }
        return .success((reason.rawValue, trimmed.isEmpty ? nil : trimmed))
    }
}
