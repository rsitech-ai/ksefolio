import AuthenticationServices
import Foundation
import KSeFAppSupport
import ObjectiveC

#if canImport(UIKit)
import UIKit
#endif

/// App-owned `ASWebAuthenticationSession` adapter (design §17).
struct ASWebAuthPresenter: WebAuthPresenting {
    func present(url: URL, callbackURLScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                guard let context = PresentationContext.current() else {
                    continuation.resume(
                        throwing: OIDCFlowError.presentationUnavailable
                    )
                    return
                }
                let session = ASWebAuthenticationSession(
                    url: url,
                    callbackURLScheme: callbackURLScheme
                ) { callbackURL, error in
                    if let error {
                        let ns = error as NSError
                        if ns.domain == ASWebAuthenticationSessionErrorDomain,
                           ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
                        {
                            continuation.resume(throwing: OIDCFlowError.cancelled)
                        } else {
                            continuation.resume(throwing: error)
                        }
                        return
                    }
                    guard let callbackURL else {
                        continuation.resume(throwing: OIDCFlowError.missingAuthorizationCode)
                        return
                    }
                    continuation.resume(returning: callbackURL)
                }
                session.presentationContextProvider = context
                session.prefersEphemeralWebBrowserSession = true
                // Keep context alive until the callback fires.
                objc_setAssociatedObject(
                    session,
                    &ASWebAuthPresenterKeys.context,
                    context,
                    .OBJC_ASSOCIATION_RETAIN_NONATOMIC
                )
                if !session.start() {
                    continuation.resume(throwing: OIDCFlowError.cancelled)
                }
            }
        }
    }
}

private enum ASWebAuthPresenterKeys {
    // Associated-object key storage; mutated only as an address token.
    nonisolated(unsafe) static var context: UInt8 = 0
}

@MainActor
private final class PresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: ASPresentationAnchor

    private init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
        super.init()
    }

    static func current() -> PresentationContext? {
        #if os(macOS)
        return PresentationContext(anchor: ASPresentationAnchor())
        #else
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        else {
            return nil
        }
        let anchor = scene.windows.first(where: \.isKeyWindow)
            ?? scene.windows.first
            ?? ASPresentationAnchor(windowScene: scene)
        return PresentationContext(anchor: anchor)
        #endif
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor
    }
}
