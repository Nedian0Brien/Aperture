import SwiftUI
import WebKit

/// Hosts the app's single long-lived `WKWebView`. Every tab presents the same
/// underlying web view, so this container re-attaches it when the hosting tab
/// becomes the selection. `isActive` gates the re-parenting: during a tab
/// switch SwiftUI updates the outgoing representable too, and without the
/// gate it could steal the web view back into a container that is about to
/// leave the hierarchy.
struct PersistentNetflixWebView: UIViewRepresentable {
    let session: NetflixWebSession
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
