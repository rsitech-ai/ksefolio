import Foundation
import Network
import KSeFSync

/// macOS refresh hooks: become-active + network restoration (design §20).
///
/// Not a background daemon — only runs while the process is alive. Optional
/// launch-at-login is out of scope for V1.
@MainActor
public final class MacRefreshCoordinator {
    public static let shared = MacRefreshCoordinator()

    public weak var environment: AppEnvironment?

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "dev.ksefolio.community.path")
    private var lastPathSatisfied = true
    private var started = false
    private var refreshTask: Task<Void, Never>?

    /// Start path monitoring. Idempotent.
    public func start() {
        #if os(macOS)
        guard !started else { return }
        started = true
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.handlePathUpdate(path)
            }
        }
        pathMonitor.start(queue: pathQueue)
        #endif
    }

    public func stop() {
        #if os(macOS)
        pathMonitor.cancel()
        started = false
        #endif
    }

    /// Call when the main scene becomes active (wake / foreground).
    public func applicationBecameActive() {
        #if os(macOS)
        requestRefresh()
        #endif
    }

    private func handlePathUpdate(_ path: NWPath) {
        let satisfied = path.status == .satisfied
        defer { lastPathSatisfied = satisfied }
        // Only refresh on restoration (false → true), not every path tweak.
        if satisfied && !lastPathSatisfied {
            requestRefresh()
        }
    }

    private func requestRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            // Debounce brief flapping.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            let coordinator = BackgroundRefreshCoordinator { @MainActor [weak self] in
                await self?.environment?.synchronize()
            }
            _ = await coordinator.perform()
        }
    }
}
