import SwiftUI
import WebKit

/// Hosts the YouTube session's single long-lived `WKWebView`.
///
/// The same shape as `PersistentNetflixWebView` and for the same reason: one
/// web view owns the session, and every surface that shows it re-parents the
/// same instance rather than building its own.
///
/// **It is never removed from the hierarchy while a feed read is in flight.**
/// YouTube mounts nothing into a hidden document — measured, a grid holding
/// three tiles against a full `ytInitialData` — so a web view detached to save
/// memory would take the catalogue with it. It sits behind the native UI
/// instead, which keeps the document visible.
struct PersistentYouTubeWebView: UIViewRepresentable {
    /// Which of the session's two pages this is showing.
    ///
    /// The split is what lets a viewing survive being browsed away from: the
    /// grid reads the browsing page while the picture keeps playing in the
    /// other one. See `YouTubeWebSession`.
    enum Pane {
        case browse
        case playback
    }

    let session: YouTubeWebSession
    let isActive: Bool
    var pane = Pane.browse

    /// Whether the page may receive touches at all.
    ///
    /// **Off is the useful setting.** A `WKWebView` claims gestures for its own
    /// recognisers, and YouTube's page has its own swipe-down — it collapses
    /// the video into `ytd-miniplayer`. This app has a swipe-down too, so one
    /// drag was doing both things and a viewer who pulled a video into the
    /// corner found YouTube's miniplayer sitting inside the app's corner
    /// window. Swallowing the moves in JavaScript was not enough: YouTube binds
    /// its handlers before this app's script runs, and a capture listener
    /// registered later cannot get in front of one registered earlier.
    ///
    /// With input off, SwiftUI owns every gesture over the picture and there is
    /// nothing to arbitrate. The video plays either way — playback is driven
    /// through the player API, not by touching the page.
    ///
    /// An ad is the exception: its skip control, its countdown and the
    /// advertiser's own link are YouTube's to handle, and an app that made them
    /// unpressable would be interfering with the ad rather than wrapping it.
    var isInteractive = true

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        attachWebViewIfNeeded(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        attachWebViewIfNeeded(to: container)
        if let webView = container.subviews.first as? WKWebView {
            webView.isUserInteractionEnabled = isInteractive
        }
    }

    private func attachWebViewIfNeeded(to container: UIView) {
        guard isActive else { return }
        let webView = switch pane {
        case .browse: session.obtainWebViewForRepresentable()
        case .playback: session.obtainPlaybackWebView()
        }
        guard webView.superview !== container else { return }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}
