import SwiftUI

extension View {
    /// Prefer Dynamic Type; cap only pathological sizes that break dense lists.
    func ksefDynamicTypeFriendly() -> some View {
        dynamicTypeSize(.xSmall ... .accessibility3)
    }

    /// Money / primary numeric labels: scale down before clipping at large Dynamic Type.
    func ksefMoneyLabel() -> some View {
        lineLimit(1)
            .minimumScaleFactor(0.7)
            .monospacedDigit()
    }
}
