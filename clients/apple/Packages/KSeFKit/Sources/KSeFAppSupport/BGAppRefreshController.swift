import Foundation
import KSeFSync

#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
#endif

/// iOS `BGAppRefreshTask` registration + scheduling (design §20).
///
/// ponytail: simulators / unsigned community builds often lack a working
/// BGTaskScheduler entitlement — registration fails and we no-op. Foreground
/// `.task { synchronize }` and macOS lifecycle hooks still cover sync.
@MainActor
public final class BGAppRefreshController {
    public static let shared = BGAppRefreshController()

    public weak var environment: AppEnvironment?

    private var didRegister = false

    /// Call once at launch (before the system asks for a handler).
    public func start() {
        #if canImport(BackgroundTasks) && os(iOS)
        guard !didRegister else { return }
        didRegister = true
        let identifier = BackgroundRefreshIdentifier.appRefresh
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await self?.handle(refreshTask)
            }
        }
        // ponytail: false here is expected without BG entitlements / on some sims.
        if !registered {
            return
        }
        schedule()
        #endif
    }

    /// Ask the OS for an opportunistic pass. Timing is not guaranteed.
    public func schedule() {
        #if canImport(BackgroundTasks) && os(iOS)
        let request = BGAppRefreshTaskRequest(
            identifier: BackgroundRefreshIdentifier.appRefresh
        )
        // Earliest begin is a soft hint only — never treated as a deadline.
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // ponytail: submit fails without entitlement / when budget exhausted.
            _ = error
        }
        #endif
    }

    #if canImport(BackgroundTasks) && os(iOS)
    private func handle(_ task: BGAppRefreshTask) async {
        let coordinator = BackgroundRefreshCoordinator { @MainActor [weak self] in
            await self?.environment?.synchronize()
        }
        task.expirationHandler = {
            Task { await coordinator.expire() }
        }
        // Re-arm before work so the next opportunity is requested even if we expire.
        schedule()
        let outcome = await coordinator.perform()
        task.setTaskCompleted(success: outcome == .completed)
    }
    #endif
}
