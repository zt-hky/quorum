import AuthenticationServices
import UIKit

/// The sign-in page of a service over the app. The answer comes back to a listener on this iPhone, so the app closes the page itself.
@MainActor
final class NotionSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// `closed` is called when the user closes the page.
    func show(_ url: URL, closed: @escaping @MainActor () -> Void) {
        // No address comes back to this scheme: the session asks for one.
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme("quorum")) { [weak self] _, _ in
            Task { @MainActor in if self?.session != nil { closed() } }
        }
        session.presentationContextProvider = self
        // Who is signed in to Notion in Safari need not type it again.
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        if !session.start() { closed() }
    }

    func close() {
        let open = session
        session = nil
        open?.cancel()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Who left the app meanwhile has no window in front.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.lazy.compactMap(\.keyWindow).first ?? scenes.first.map(ASPresentationAnchor.init(windowScene:)) ?? ASPresentationAnchor()
    }
}
