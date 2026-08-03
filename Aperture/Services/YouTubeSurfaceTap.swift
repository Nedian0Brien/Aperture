import WebKit

/// Reports a tap on the picture so the app's transport can toggle.
///
/// **A SwiftUI gesture over the web view is the shape that does not work.** The
/// Netflix side started there and moved to a bridge for exactly this reason: a
/// `WKWebView` consumes the touch for its own gesture recognisers and what
/// SwiftUI sees is unreliable, so the tap has to come from the page. This is
/// that bridge, and it is deliberately narrow — it reports a tap and does
/// nothing else.
///
/// It listens on the player rather than on the document so a press on YouTube's
/// own controls — its skip-ad button most of all — still goes to YouTube.
/// Capture phase would take those too.
///
/// This lived inside `YouTubeShortsReader` for a while, which is nowhere anyone
/// would look for it: it belongs to the watch surface and has nothing to do
/// with Shorts. It was put there because that file happened to be open.
enum YouTubeSurfaceTap {
    static let channel = "apYouTubeSurface"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apSurfaceTap) { return; }
            window.__apSurfaceTap = true;

            function adShowing() {
                try {
                    var player = document.querySelector('#movie_player');
                    var cls = player ? String(player.className || '') : '';
                    return cls.indexOf('ad-showing') >= 0
                        || cls.indexOf('ad-interrupting') >= 0;
                } catch (e) { return false; }
            }

            /* **Capture phase, and the press is taken rather than observed.**

               With YouTube's chrome hidden, a press on the picture still
               reached YouTube's own handler and toggled playback — so a tap
               meant to raise the app's transport paused the video instead.
               Taking the event in the capture phase and stopping it there
               leaves this app as the only thing that responds to a press.

               **Except during an ad.** Then nothing is intercepted: the skip
               control, the countdown and the advertiser's own link are
               YouTube's to handle, and an app that swallowed those presses
               would be interfering with the ad rather than wrapping it. */
            function inPicture(event) {
                try {
                    var target = event.target;
                    if (!target || !target.closest) { return false; }
                    return !!target.closest('video, .html5-video-container');
                } catch (e) { return false; }
            }

            document.addEventListener('click', function (event) {
                try {
                    if (!inPicture(event)) { return; }
                    if (adShowing()) { return; }

                    event.preventDefault();
                    event.stopPropagation();
                    window.webkit.messageHandlers.apYouTubeSurface.postMessage('tap');
                } catch (e) {}
            }, true);

            /* **A drag on the picture belongs to the app, not to YouTube.**

               YouTube has its own swipe-down on a touch device: it collapses the
               video into `ytd-miniplayer`. This app has a swipe-down too — it
               puts the picture in the corner as the app's own miniplayer — and
               both were firing off one gesture, so pulling a video down left
               YouTube's miniplayer sitting inside the app's video panel.

               Only the *moves* are taken. A drag is made of moves, so stopping
               them there kills YouTube's swipe recogniser; `pointerdown`,
               `pointerup` and the `click` they produce are left alone, because
               taking those would take the tap that raises the transport with
               them.

               `stopImmediatePropagation` as well as `stopPropagation`: YouTube
               binds some of its own handlers in the capture phase on `document`
               too, and those run before anything further down the tree. */
            ['pointermove', 'touchmove'].forEach(function (type) {
                document.addEventListener(type, function (event) {
                    try {
                        if (!inPicture(event)) { return; }
                        /* An ad's own controls are YouTube's to drive, and a
                           drag across one is not this app's to take. */
                        if (adShowing()) { return; }
                        event.stopPropagation();
                        event.stopImmediatePropagation();
                    } catch (e) {}
                }, true);
            });
        } catch (e) { /* fail open: the page is stock YouTube */ }
    })();
    """#
}

/// Carries the tap back to the app.
@MainActor
final class YouTubeSurfaceTapBridge: NSObject, WKScriptMessageHandler {
    private let onTap: () -> Void

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init()
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        MainActor.assumeIsolated { onTap() }
    }
}

/// Watches the sign-in sheet's web view for the flow landing back on YouTube.
///
/// Its own delegate rather than the session's: the session's policy sends
/// anything off YouTube's hosts to Safari, which is exactly what must not
/// happen inside the credential flow.
@MainActor
final class YouTubeSignInDelegate: NSObject, WKNavigationDelegate {
    private let onArrive: (URL) -> Void

    init(onArrive: @escaping (URL) -> Void) {
        self.onArrive = onArrive
        super.init()
    }

    /// **Every link press is re-issued as a programmatic load, and that is the
    /// whole point of this method.**
    ///
    /// `WKWebView` honours universal links for `.linkActivated` navigations: a
    /// press on anything YouTube claims hands the URL to the installed YouTube
    /// app and the sign-in flow ends up in the wrong application. It does *not*
    /// do this for navigations the app issues itself. So a link press is
    /// cancelled and re-loaded, which turns it into one of those and keeps the
    /// flow inside this sheet.
    ///
    /// This is the second half of the fix; the first is entering on
    /// `accounts.google.com` rather than on YouTube's own redirector. Either
    /// alone leaves a way out.
    nonisolated func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let url = navigationAction.request.url
        fputs("[apYouTube] sheet nav \(navigationAction.navigationType.rawValue): "
              + (url?.absoluteString.prefix(120) ?? "nil") + "\n", stderr)
        guard navigationAction.navigationType == .linkActivated, let url else {
            decisionHandler(.allow)
            return
        }
        fputs("[apYouTube] sheet re-issuing link press programmatically\n", stderr)
        decisionHandler(.cancel)
        MainActor.assumeIsolated {
            webView.load(URLRequest(url: url))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            guard let url = webView.url else { return }
            onArrive(url)
        }
    }
}

/// Carries the sweep's partial harvests back to the app.
///
/// The feed read takes about ten seconds to reach the bottom of a page, and
/// holding the grid blank for all of it wastes tiles that were readable in one.
/// Each sweep step that finds something new posts here and the grid grows under
/// the viewer; the call's own return value still decides whether the read
/// failed.
@MainActor
final class YouTubeFeedBridge: NSObject, WKScriptMessageHandler {
    private let onPartial: (String) -> Void

    init(onPartial: @escaping (String) -> Void) {
        self.onPartial = onPartial
        super.init()
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let json = message.body as? String else { return }
        MainActor.assumeIsolated { onPartial(json) }
    }
}
