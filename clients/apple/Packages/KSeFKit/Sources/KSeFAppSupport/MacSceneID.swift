import Foundation

/// macOS `WindowGroup` identifiers (design §8.1).
///
/// All windows share one `AppEnvironment` instance so LocalStore-backed
/// record versions and pending mutation sets stay consistent (§8.9).
public enum MacSceneID: String, Sendable {
    case main = "main"
    case invoiceDetail = "invoice-detail"
    case reconciliationDetail = "reconciliation-detail"
}
