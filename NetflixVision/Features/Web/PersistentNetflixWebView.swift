import SwiftUI
import WebKit

struct PersistentNetflixWebView: UIViewRepresentable {
    let session: NetflixWebSession

    func makeUIView(context: Context) -> WKWebView {
        session.obtainWebViewForRepresentable()
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
