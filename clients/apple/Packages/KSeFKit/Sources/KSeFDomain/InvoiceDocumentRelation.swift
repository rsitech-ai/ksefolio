import Foundation

/// Typed peer link from invoice detail (`InvoiceDocumentRelation`).
/// Roles are server-computed relative to the detail invoice.
public struct InvoiceDocumentRelation: Sendable, Hashable, Codable, Identifiable {
    public var id: String { "\(invoiceID.rawValue):\(kind):\(role.rawValue)" }

    public let invoiceID: InvoiceID
    public let kind: String
    public let role: Role

    public enum Role: Sendable, Hashable, Codable {
        case correctionOf
        case correctedBy
        case advances
        case advancedBy
        case finalizes
        case finalizedBy
        case related
        case unknown(rawValue: String)

        public init(rawValue: String) {
            switch rawValue {
            case "correctionOf": self = .correctionOf
            case "correctedBy": self = .correctedBy
            case "advances": self = .advances
            case "advancedBy": self = .advancedBy
            case "finalizes": self = .finalizes
            case "finalizedBy": self = .finalizedBy
            case "related": self = .related
            default: self = .unknown(rawValue: rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .correctionOf: "correctionOf"
            case .correctedBy: "correctedBy"
            case .advances: "advances"
            case .advancedBy: "advancedBy"
            case .finalizes: "finalizes"
            case .finalizedBy: "finalizedBy"
            case .related: "related"
            case .unknown(let raw): raw
            }
        }

        public init(from decoder: Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public init(invoiceID: InvoiceID, kind: String, role: Role) {
        self.invoiceID = invoiceID
        self.kind = kind
        self.role = role
    }

    public var displayLabel: String {
        switch role {
        case .correctionOf: String(localized: "Correction of")
        case .correctedBy: String(localized: "Corrected by")
        case .advances: String(localized: "Advances")
        case .advancedBy: String(localized: "Advanced by")
        case .finalizes: String(localized: "Finalizes")
        case .finalizedBy: String(localized: "Finalized by")
        case .related: String(localized: "Related")
        case .unknown(let raw): raw
        }
    }
}
