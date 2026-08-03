import SwiftUI
import WebKit

/// A session that owns one long-lived `WKWebView` and will hand it over for
/// hosting.
///
/// The whole contract is this one method, which all three sessions already had
/// under this exact name — it is one of the nineteen members they share. See
/// `FRAGMENTATION.md`.
@MainActor
protocol WebViewHosting: AnyObject {
    func obtainWebViewForRepresentable() -> WKWebView
}

/// Hosts a session's single long-lived `WKWebView`. Every tab presents the same
/// underlying web view, so this container re-attaches it when the hosting tab
/// becomes the selection. `isActive` gates the re-parenting: during a tab
/// switch SwiftUI updates the outgoing representable too, and without the
/// gate it could steal the web view back into a container that is about to
/// leave the hierarchy.
///
/// **This is `PersistentNetflixWebView`, generalised.** The Netflix and Chzzk
/// versions were byte-identical apart from their doc comments, and Netflix's
/// was the original — so its body is what survived here rather than anything
/// averaged between them. `PersistentYouTubeWebView` is still its own type
/// because that surface is being worked on concurrently; adopting this is a
/// one-line change whenever that settles.
struct PersistentWebView: UIViewRepresentable {
    let session: any WebViewHosting
    let isActive: Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        attachWebViewIfNeeded(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        attachWebViewIfNeeded(to: container)
    }

    private func attachWebViewIfNeeded(to container: UIView) {
        guard isActive else { return }
        let webView = session.obtainWebViewForRepresentable()
        guard webView.superview !== container else { return }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}

extension NetflixWebSession: WebViewHosting {}
extension ChzzkWebSession: WebViewHosting {}
