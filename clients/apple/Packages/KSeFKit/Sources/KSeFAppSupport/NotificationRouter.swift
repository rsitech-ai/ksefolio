import Foundation

/// Parses opaque APNs / local notification payloads into app commands.
/// Never trusts financial fields in the payload — only `eventID` / category.
public enum NotificationRouter: Sendable {
    /// Keys accepted from APNs `userInfo` (camelCase as sent by the server).
    public enum PayloadKey {
        public static let eventID = "eventID"
        public static let category = "category"
        public static let routeToken = "routeToken"
    }

    /// Map a push `userInfo` dictionary to a command. Returns nil when the
    /// payload lacks an opaque event ID or contains only unknown keys.
    public static func command(fromUserInfo userInfo: [AnyHashable: Any]) -> AppCommand? {
        // Reject payloads that smuggle financial content — clients must fetch detail.
        let forbidden = ["invoiceNumber", "counterparty", "amount", "nip", "iban"]
        for key in forbidden {
            if userInfo[key] != nil || userInfo[AnyHashable(key)] != nil {
                return nil
            }
        }

        let eventID = stringValue(userInfo[PayloadKey.eventID])
            ?? stringValue(userInfo["event_id"])
        guard let eventID, !eventID.isEmpty else { return nil }

        // Category is a routing hint only; the shell still fetches authorized detail.
        _ = stringValue(userInfo[PayloadKey.category])
        _ = stringValue(userInfo[PayloadKey.routeToken])
        return .openNotification(eventID: eventID)
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let s as String: s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }
}
