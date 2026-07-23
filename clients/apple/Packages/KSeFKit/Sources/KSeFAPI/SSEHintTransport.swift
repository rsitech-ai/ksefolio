import Foundation
import KSeFSync

extension KSeFAPIClient: SSEHintTransport {
    /// SSE wake-up hints (`GET /v1/client/events`). Stream ends on disconnect.
    public func connect(
        lastEventID: String?
    ) async throws -> AsyncThrowingStream<SSEHint, Error> {
        let (bytes, http) = try await openEventByteStream(lastEventID: lastEventID)
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.invalidResponse
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.streamEventHints(bytes: bytes) { hint in
                        continuation.yield(hint)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Byte-stream SSE reader for `/v1/client/events`.
    private nonisolated static func streamEventHints(
        bytes: URLSession.AsyncBytes,
        yield: (SSEHint) -> Void
    ) async throws {
        var eventKind = "message"
        var eventID: String?
        var dataLines: [String] = []

        for try await line in bytes.lines {
            try Task.checkCancellation()
            if line.isEmpty {
                if !dataLines.isEmpty {
                    let data = dataLines.joined(separator: "\n")
                    let id = eventID ?? SSEHintParser.eventID(fromData: data) ?? UUID().uuidString
                    yield(SSEHint(eventID: id, kind: eventKind))
                }
                eventKind = "message"
                eventID = nil
                dataLines = []
                continue
            }
            if line.hasPrefix(":") { continue }
            if line.hasPrefix("event:") {
                eventKind = SSEHintParser.fieldValue(line, prefix: "event:")
            } else if line.hasPrefix("id:") {
                eventID = SSEHintParser.fieldValue(line, prefix: "id:")
            } else if line.hasPrefix("data:") {
                dataLines.append(SSEHintParser.fieldValue(line, prefix: "data:"))
            }
        }
    }
}

/// Minimal SSE field helpers (opaque hints only).
private enum SSEHintParser {
    static func fieldValue(_ line: String, prefix: String) -> String {
        let raw = line.dropFirst(prefix.count)
        return raw.first == " " ? String(raw.dropFirst()) : String(raw)
    }

    static func eventID(fromData data: String) -> String? {
        guard let payload = data.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { return nil }
        return json["eventID"] as? String ?? json["eventId"] as? String
    }
}
