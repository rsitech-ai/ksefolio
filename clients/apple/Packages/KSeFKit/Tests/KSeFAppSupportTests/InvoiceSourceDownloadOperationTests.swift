import Foundation
import KSeFAPI
import KSeFDomain
import Testing

@testable import KSeFAppSupport

private actor SuspendedInvoiceSourceStep<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    private(set) var callCount = 0

    func call() async -> Value {
        callCount += 1
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilCalled() async {
        while callCount == 0 {
            await Task.yield()
        }
    }

    func resume(returning value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@MainActor
private final class InvoiceSourceLifecycleState {
    var generation: UInt64 = 0

    func invalidate() {
        generation &+= 1
    }
}

@Suite(.serialized)
struct InvoiceSourceDownloadOperationTests {
    @MainActor
    @Test func organizationSwitchDuringAuthenticationPreventsDownloadAndPersistence() async throws {
        let authorization = SuspendedInvoiceSourceStep<Void>()
        let lifecycle = InvoiceSourceLifecycleState()
        let generation = lifecycle.generation
        var downloadCalls = 0
        var persistCalls = 0

        let task = Task {
            try await InvoiceSourceDownloadOperation.run(
                authorize: { await authorization.call() },
                download: {
                    downloadCalls += 1
                    return (Data("private".utf8), "invoice.xml")
                },
                isCurrent: { lifecycle.generation == generation },
                persist: { _, _ in
                    persistCalls += 1
                    return URL(fileURLWithPath: "/unused")
                },
                secureWipe: {
                    Issue.record("Secure wipe should not run for an organization switch")
                }
            )
        }

        await authorization.waitUntilCalled()
        lifecycle.invalidate()
        await authorization.resume(returning: ())

        do {
            _ = try await task.value
            Issue.record("Expected the organization switch to cancel the download")
        } catch is CancellationError {
            // Expected: the captured organization lifecycle is no longer current.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(downloadCalls == 0)
        #expect(persistCalls == 0)
    }

    @MainActor
    @Test func secureWipeDuringDownloadPreventsRawFileResurrection() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let download = SuspendedInvoiceSourceStep<(Data, String?)>()
        let lifecycle = InvoiceSourceLifecycleState()
        let generation = lifecycle.generation
        let organizationID = OrganizationID(rawValue: "org-a")
        let invoiceID = InvoiceID(rawValue: "invoice-a")

        let task = Task {
            try await InvoiceSourceDownloadOperation.run(
                authorize: {},
                download: { await download.call() },
                isCurrent: { lifecycle.generation == generation },
                persist: { data, filename in
                    try InvoiceSourceFileStore.store(
                        organizationID: organizationID,
                        invoiceID: invoiceID,
                        data: data,
                        suggestedName: filename,
                        rootDirectory: root
                    )
                },
                secureWipe: {
                    Issue.record("Secure wipe is driven externally in this race fixture")
                }
            )
        }

        await download.waitUntilCalled()
        lifecycle.invalidate()
        try InvoiceSourceFileStore.removeAll(rootDirectory: root)
        await download.resume(returning: (Data("private".utf8), "invoice.xml"))

        do {
            _ = try await task.value
            Issue.record("Expected secure wipe to cancel the download")
        } catch is CancellationError {
            // Expected: the wipe invalidated the captured lifecycle.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @MainActor
    @Test func revocationFromDownloadWipesExistingRawFilesAndReturnsBoundedError() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let lifecycle = InvoiceSourceLifecycleState()
        let generation = lifecycle.generation
        let organizationID = OrganizationID(rawValue: "org-a")
        let invoiceID = InvoiceID(rawValue: "invoice-a")
        let existingURL = try InvoiceSourceFileStore.store(
            organizationID: organizationID,
            invoiceID: invoiceID,
            data: Data("existing-private-data".utf8),
            suggestedName: "existing.xml",
            rootDirectory: root
        )
        var persistCalls = 0
        var wipeCalls = 0

        do {
            _ = try await InvoiceSourceDownloadOperation.run(
                authorize: {},
                download: {
                    throw APIError.problem(ProblemDetails(
                        type: "about:blank",
                        title: "Session revoked",
                        status: 401,
                        code: "deviceRevoked",
                        detail: "internal server detail"
                    ))
                },
                isCurrent: { lifecycle.generation == generation },
                persist: { _, _ in
                    persistCalls += 1
                    return URL(fileURLWithPath: "/unused")
                },
                secureWipe: {
                    wipeCalls += 1
                    lifecycle.invalidate()
                    try? InvoiceSourceFileStore.removeAll(rootDirectory: root)
                }
            )
            Issue.record("Expected a bounded session-revoked error")
        } catch SessionError.sessionRevoked {
            // Expected: raw API problem details are not propagated to the UI.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(wipeCalls == 1)
        #expect(lifecycle.generation != generation)
        #expect(persistCalls == 0)
        #expect(!FileManager.default.fileExists(atPath: existingURL.path))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("InvoiceSourceDownloadOperationTests-\(UUID().uuidString)")
    }
}
