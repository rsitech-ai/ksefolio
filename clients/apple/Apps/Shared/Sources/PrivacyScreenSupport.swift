import SwiftUI
import KSeFDomain

/// App-switcher / inactive-scene obscuring when privacy mode is enabled (design §29.4).
struct PrivacySwitcherObscureModifier: ViewModifier {
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.overlay {
            #if os(iOS)
            if privacyMode, scenePhase != .active {
                Rectangle()
                    .fill(.ultraThickMaterial)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            #endif
        }
    }
}

extension View {
    /// Obscure sensitive UI in the iOS app switcher when privacy mode is on.
    func ksefPrivacySwitcherObscure() -> some View {
        modifier(PrivacySwitcherObscureModifier())
    }
}
