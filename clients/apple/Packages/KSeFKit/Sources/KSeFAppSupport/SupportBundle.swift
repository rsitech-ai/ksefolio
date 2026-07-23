import CryptoKit
import Foundation

/// Opt-in diagnostic snapshot (Apple design §29.5).
/// Built from an allowlist only — never accepts free-form logs.
public struct SupportBundle: Sendable, Equatable {
    public var appVersion: String
    public var osVersion: String
    public var deviceCapabilityClass: String
    public var errorCodes: [String]
    public var syncCursor: SyncCursorMetadata
    public var schemaVersion: String
    public var models: [ModelDiagnostics]

    public init(
        appVersion: String,
        osVersion: String,
        deviceCapabilityClass: String,
        errorCodes: [String],
        syncCursor: SyncCursorMetadata,
        schemaVersion: String,
        models: [ModelDiagnostics]
    ) {
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceCapabilityClass = deviceCapabilityClass
        self.errorCodes = errorCodes
        self.syncCursor = syncCursor
        self.schemaVersion = schemaVersion
        self.models = models
    }

    /// Reviewable plain text for share/export. Fail-closed if redaction canaries fire.
    public func reviewText() throws -> String {
        var lines: [String] = [
            "KSeFolio support bundle",
            "appVersion: \(appVersion)",
            "osVersion: \(osVersion)",
            "deviceCapabilityClass: \(deviceCapabilityClass)",
            "schemaVersion: \(schemaVersion)",
            "syncCursor.present: \(syncCursor.present)",
            "syncCursor.length: \(syncCursor.length)",
            "syncCursor.sha256Prefix: \(syncCursor.sha256Prefix)",
        ]
        if errorCodes.isEmpty {
            lines.append("errorCodes: (none)")
        } else {
            lines.append("errorCodes:")
            for code in errorCodes {
                lines.append("  - \(code)")
            }
        }
        if models.isEmpty {
            lines.append("models: (none)")
        } else {
            lines.append("models:")
            for model in models {
                lines.append("  - id=\(model.modelID) sha256Prefix=\(model.sha256Prefix)")
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        try SupportBundleRedaction.validate(text)
        return text
    }
}

public struct SyncCursorMetadata: Sendable, Equatable {
    public var present: Bool
    public var length: Int
    /// First 12 hex chars of SHA-256(cursor UTF-8). Empty when absent.
    public var sha256Prefix: String

    public init(present: Bool, length: Int, sha256Prefix: String) {
        self.present = present
        self.length = length
        self.sha256Prefix = sha256Prefix
    }

    public static func from(cursor: String?) -> SyncCursorMetadata {
        guard let cursor, !cursor.isEmpty else {
            return SyncCursorMetadata(present: false, length: 0, sha256Prefix: "")
        }
        return SyncCursorMetadata(
            present: true,
            length: cursor.utf8.count,
            sha256Prefix: SupportBundleRedaction.sha256Prefix(of: cursor, hexChars: 12)
        )
    }
}

public struct ModelDiagnostics: Sendable, Equatable {
    public var modelID: String
    public var sha256Prefix: String

    public init(modelID: String, sha256Prefix: String) {
        self.modelID = modelID
        self.sha256Prefix = sha256Prefix
    }

    public init(modelID: String, sha256: String) {
        self.modelID = modelID
        self.sha256Prefix = String(sha256.prefix(12))
    }
}

/// Inputs for the allowlisted builder. Callers must not pass tokens/XML/NIP/IBAN/amounts/prompts;
/// the builder still sanitizes and the export gate re-checks canaries.
public struct SupportBundleInput: Sendable, Equatable {
    public var appVersion: String
    public var osVersion: String
    public var deviceCapabilityClass: String
    public var errorCodes: [String]
    public var syncCursor: String?
    public var schemaVersion: String
    public var models: [ModelDiagnostics]

    public init(
        appVersion: String,
        osVersion: String,
        deviceCapabilityClass: String,
        errorCodes: [String] = [],
        syncCursor: String? = nil,
        schemaVersion: String,
        models: [ModelDiagnostics] = []
    ) {
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceCapabilityClass = deviceCapabilityClass
        self.errorCodes = errorCodes
        self.syncCursor = syncCursor
        self.schemaVersion = schemaVersion
        self.models = models
    }
}

public enum SupportBundleBuilder {
    /// Local encrypted schema identifier shipped with the client.
    public static let localSchemaVersion = "v4_per_org_sync_cursors"

    public static func build(_ input: SupportBundleInput) throws -> SupportBundle {
        let bundle = SupportBundle(
            appVersion: sanitizeToken(input.appVersion),
            osVersion: sanitizeToken(input.osVersion),
            deviceCapabilityClass: sanitizeToken(input.deviceCapabilityClass),
            errorCodes: input.errorCodes.map(sanitizeErrorCode),
            syncCursor: .from(cursor: input.syncCursor),
            schemaVersion: sanitizeToken(input.schemaVersion),
            models: input.models.map {
                ModelDiagnostics(
                    modelID: sanitizeToken($0.modelID),
                    sha256Prefix: sanitizeHexPrefix($0.sha256Prefix)
                )
            }
        )
        _ = try bundle.reviewText()
        return bundle
    }

    /// Injects known-sensitive strings into builder inputs. Sanitization must strip them
    /// so unit tests fail if redaction / allowlisting regresses.
    public static func fixtureWithSensitiveInputs() -> SupportBundleInput {
        SupportBundleInput(
            appVersion: "1.0.0",
            osVersion: "iOS 26.0",
            deviceCapabilityClass: "phone",
            errorCodes: [
                "SYNC_RETRY_SCHEDULED",
                "Bearer refresh-token",
                "PL61109010140000071219812874",
                "FV/2026",
                "nip=5261040828",
                "amount=PLN 12.00",
                "user prompt: pay invoice",
                "bank title: przelew",
            ],
            syncCursor: "opaque-<Fa>DaneFaSensitive</Fa>-FV/2026-refresh-token",
            schemaVersion: localSchemaVersion,
            models: [
                ModelDiagnostics(modelID: "stub-embedding-v0", sha256: "aabbccddeeff00112233445566778899"),
            ]
        )
    }

    private static func sanitizeToken(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "unknown" }
        if trimmed.contains("<") || trimmed.contains(">") || trimmed.contains("\n") {
            return "redacted"
        }
        do {
            try SupportBundleRedaction.validate(trimmed)
            return trimmed
        } catch {
            return "redacted"
        }
    }

    private static func sanitizeErrorCode(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return "INVALID_ERROR_CODE"
        }
        do {
            try SupportBundleRedaction.validate(trimmed)
            return trimmed
        } catch {
            return "INVALID_ERROR_CODE"
        }
    }

    private static func sanitizeHexPrefix(_ value: String) -> String {
        let hex = value.lowercased().filter(\.isHexDigit)
        return String(hex.prefix(12))
    }
}

public enum SupportBundleRedaction {
    public enum Violation: Error, Equatable, Sendable {
        case sensitivePattern(String)
    }

    /// Known canaries that must never appear in a support bundle.
    public static let forbiddenSubstrings: [String] = [
        "refresh-token",
        "access-token",
        "Bearer ",
        "Authorization:",
        "PL611090",
        "61109010140000071219812874",
        "FV/2026",
        "<Fa>",
        "<Faktura",
        "DaneFaSensitive",
        "5261040828",
        "nip=",
        "IBAN",
        "PLN 1",
        "amount=",
        "user prompt:",
        "bank title",
    ]

    public static func validate(_ text: String) throws {
        let lowered = text.lowercased()
        for needle in forbiddenSubstrings {
            if lowered.contains(needle.lowercased()) {
                throw Violation.sensitivePattern(needle)
            }
        }
        if text.range(of: #"\bPL\d{2}\d{8,}"#, options: .regularExpression) != nil {
            throw Violation.sensitivePattern("IBAN-like")
        }
        if text.range(of: #"(?i)bearer\s+[A-Za-z0-9._\-]+"#, options: .regularExpression) != nil {
            throw Violation.sensitivePattern("Bearer token")
        }
    }

    public static func sha256Prefix(of value: String, hexChars: Int) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(hexChars))
    }
}
