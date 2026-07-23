import Foundation

#if canImport(UIKit)
import UIKit
import UserNotifications
#endif

/// Registers for remote notifications and forwards the APNs device token.
///
/// Simulator / unsigned builds often have no token — that path is a no-op
/// (`ponytail:` ceiling: real devices with a push entitlement get a token).
@MainActor
public final class PushRegistrationController: NSObject {
    public static let shared = PushRegistrationController()

    /// Set by the app after `AppEnvironment` exists.
    public weak var environment: AppEnvironment?

    /// Last device token hex; re-flushed after enroll when the session appears.
    private(set) var lastTokenHex: String?

    /// Request permission and (on success) register for a remote token.
    public func start() {
        #if os(iOS)
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
        ) { granted, _ in
            guard granted else { return }
            Task { @MainActor in
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        #else
        // ponytail: macOS push needs a different entitlement path; skip until needed.
        #endif
    }

    /// Re-send a cached token after enroll / session restore.
    public func flushPendingToken() async {
        guard let lastTokenHex else { return }
        await environment?.updatePushToken(lastTokenHex)
    }

    public func applicationDidRegister(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        lastTokenHex = hex
        Task { await environment?.updatePushToken(hex) }
    }

    public func applicationDidFailToRegister(error: Error) {
        // ponytail: unsigned / simulator — no APNs token available; foreground still works.
        _ = error
    }

    public func clearLocalToken() {
        lastTokenHex = nil
    }
}

#if os(iOS)
extension PushRegistrationController: UNUserNotificationCenterDelegate {
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Parse on the UNKit callback thread; AppCommand is Sendable.
        let command = NotificationRouter.command(
            fromUserInfo: response.notification.request.content.userInfo
        )
        completionHandler()
        guard let command else { return }
        Task { @MainActor in
            environment?.enqueue(command)
            if case .openNotification(let eventID) = command {
                await environment?.openNotificationEvent(id: eventID)
            }
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

/// UIKit app delegate bridge for APNs token callbacks.
public final class PushAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            PushRegistrationController.shared.applicationDidRegister(deviceToken: deviceToken)
        }
    }

    public func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            PushRegistrationController.shared.applicationDidFailToRegister(error: error)
        }
    }
}
#endif
