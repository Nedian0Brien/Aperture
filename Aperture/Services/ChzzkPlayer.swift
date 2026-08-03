import WebKit

/// The page's `<video>`, reported to Swift so the app can draw its own
/// transport.
///
/// ## Why this is short, and `NetflixPlayerAPI` is not
///
/// Netflix plays through Media Source with DRM: writing `currentTime` goes
/// around its player, seeks outside the buffered range are refused, and the
/// repo ended up driving Netflix's own player object through a documented
/// private-API use to get scrubbing at all.
///
/// None of that applies here. Measured on both a live stream and a VOD, the
/// element's `src` is a `data:application/x-mpegURL` master playlist — native
/// HLS handed straight to the element. No MSE, no `blob:`, no DRM. So
/// `paused`, `volume`, `muted`, `currentTime` and `duration` are ordinary
/// properties and ordinary assignments, and this file is a state pump.
///
/// ## Finding the element
///
/// **There are four `<video>` elements on a live page and three are 0×0 ad
/// slots.** `querySelector('video')` takes the wrong one. The real element
/// carries `class="webplayer-internal-video"` — Naver's player uses stable
/// BEM-ish names (`pzp-*`, `webplayer-internal-*`) rather than the CSS-module
/// hashes the rest of the site is built from, so for once a class is the right
/// anchor. Measured: exactly one match on live and on VOD.
///
/// ## Live versus VOD
///
/// A live stream has no duration — the element reports `NaN` — and nothing to
/// scrub. That is the signal the transport uses to draw a LIVE badge instead of
/// a scrubber, rather than any URL parsing.
enum ChzzkPlayer {
    static let channel = "apChzzkPlayer"
    static let surfaceChannel = "apChzzkSurface"

    /// Reports a press on the picture so the app's transport can toggle.
    ///
    /// **A SwiftUI gesture over the web view is the shape that does not work.**
    /// Both other services landed on a bridge for the same reason: a `WKWebView`
    /// takes the touch for its own recognisers and what SwiftUI sees is
    /// unreliable, so the press has to come from the page.
    ///
    /// Scoped to `.pzp`, the player root — measured as the ancestor two levels
    /// above `.pzp-pc__video` and the only one of its kind on the page. A press
    /// outside it is the site's own business.
    ///
    /// **The press is taken, not observed.** Chzzk's player toggles playback on
    /// a click in the picture, so a press meant to raise the app's transport
    /// would pause the stream. Capture phase plus `stopPropagation` leaves this
    /// app as the only thing that answers.
    ///
    /// **Except when the app is not hiding the site's controls.** With page
    /// treatments switched off, Chzzk's own play button, scrubber and volume are
    /// on screen and are the only controls there are — swallowing presses then
    /// would leave a viewer with a player that cannot be operated at all. The
    /// treatments announce themselves on `<html>`, so this can tell.
    static var surfaceTapUserScript: WKUserScript {
        WKUserScript(
            source: surfaceTapSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let surfaceTapSource: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apChzzkSurfaceTap) { return; }
            window.__apChzzkSurfaceTap = true;

            document.addEventListener('click', function (event) {
                try {
                    if (!window.__apChzzkTreatmentsRan) { return; }
                    var target = event.target;
                    if (!target || !target.closest) { return; }
                    if (!target.closest('.pzp')) { return; }

                    event.preventDefault();
                    event.stopPropagation();
                    window.webkit.messageHandlers.apChzzkSurface.postMessage('tap');
                } catch (e) { /* fail open */ }
            }, true);
        } catch (e) { /* fail open: the page is stock Chzzk */ }
    })();
    """#

    /// The one element worth talking to. Also used by the page treatments, so
    /// both agree on what "the video" means.
    static let videoSelector = "video.webplayer-internal-video"

    struct State: Equatable, Sendable {
        var isPresent = false
        var isPaused = true
        var isMuted = false
        var volume = 1.0
        var currentTime = 0.0
        /// Zero while live, which is what `isLive` is for.
        var duration = 0.0
        var isLive = false
        var bufferedEnd = 0.0
        var width = 0
        var height = 0

        /// Nil until the first frames have decoded and the element knows its
        /// own size — before that there is no shape to give the window.
        var aspectRatio: Double? {
            guard width > 0, height > 0 else { return nil }
            return Double(width) / Double(height)
        }

        var isScrubbable: Bool { isLive == false && duration > 0 }

        init() {}

        init?(body: Any) {
            guard let d = body as? [String: Any], let present = d["present"] as? Bool else {
                return nil
            }
            isPresent = present
            isPaused = d["paused"] as? Bool ?? true
            isMuted = d["muted"] as? Bool ?? false
            volume = d["volume"] as? Double ?? 1
            currentTime = d["currentTime"] as? Double ?? 0
            duration = d["duration"] as? Double ?? 0
            isLive = d["isLive"] as? Bool ?? false
            bufferedEnd = d["buffered"] as? Double ?? 0
            width = d["width"] as? Int ?? 0
            height = d["height"] as? Int ?? 0
        }
    }

    /// Pushes state on a tick, and only when it has changed.
    ///
    /// A tick rather than media events: `timeupdate` fires about four times a
    /// second on its own schedule, and the element is replaced outright when the
    /// viewer moves between streams, which would strand any listener attached to
    /// the old one. Re-reading a handful of properties twice a second is
    /// cheaper than it sounds and survives the swap.
    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            // Same world as the handler, like every other injection here.
            in: .defaultClient
        )
    }

    static let source = """
    (() => {
      try {
        if (window.__apChzzkPlayer) return;
        window.__apChzzkPlayer = true;

        var last = '';
        function post(payload) {
          try { window.webkit.messageHandlers.\(channel).postMessage(payload); } catch (e) {}
        }

        function read() {
          var v = document.querySelector('\(videoSelector)');
          if (!v) return { present: false };
          var d = v.duration;
          var live = !isFinite(d) || d <= 0;
          return {
            present: true,
            paused: !!v.paused,
            muted: !!v.muted,
            volume: v.volume,
            currentTime: v.currentTime || 0,
            duration: live ? 0 : d,
            isLive: live,
            buffered: v.buffered && v.buffered.length ? v.buffered.end(v.buffered.length - 1) : 0,
            width: v.videoWidth || 0,
            height: v.videoHeight || 0
          };
        }

        function tick() {
          var state = read();
          var key = JSON.stringify(state);
          // Only on change: a paused player would otherwise post twice a second
          // forever.
          if (key === last) return;
          last = key;
          post(state);
        }

        tick();
        setInterval(tick, 500);
      } catch (error) {
        // Fail open: no transport is a working page with its own controls.
      }
    })();
    """

    /// Commands run as plain assignments against the same element. Returned as
    /// a function body for `callAsyncJavaScript`, which is how every script in
    /// this repo is invoked.
    static func command(_ body: String) -> String {
        """
        var v = document.querySelector('\(videoSelector)');
        if (!v) { return false; }
        try { \(body) } catch (e) { return false; }
        return true;
        """
    }

    /// Hands the picture to the system's own player — visionOS's full-screen
    /// video experience, the one that can be pushed into an Environment.
    ///
    /// **The whole app's chrome goes away for the duration.** Element
    /// fullscreen presents outside the window, and every ornament the window
    /// carries goes with it: the transport, and the chat panel beside it. That
    /// is the trade, and it is why this is a button rather than a default —
    /// `NativeVideoHandoff` records the same one for Netflix.
    ///
    /// What Netflix loses and this should not: WebKit's `handleNetflixQuirks`
    /// disables seeking for netflix.com outright, so the system player is
    /// handed a video it believes cannot be seeked. That quirk is keyed to that
    /// host. This element is native HLS off a `data:application/x-mpegURL`
    /// playlist with no MSE and no DRM, so a VOD should keep its scrubber here.
    /// *Should* — that is a reading of the quirk, not a measurement of this
    /// player, and it has not been checked on a device.
    ///
    /// **Synchronous on purpose.** `webkitEnterFullscreen` needs a user
    /// gesture; every `WKWebView` script entry point supplies one with
    /// `forceUserGesture:YES`, but only for the turn it runs in. Reaching the
    /// call after an `await` would lose it, so this is written to be evaluated
    /// rather than awaited.
    ///
    /// **Tries even when `webkitSupportsFullscreen` says no, and says what
    /// happened.** That property is only true once metadata has landed, and it
    /// could not be observed true here: a measuring harness never got this
    /// element past `readyState 0` at `0×0`, so its answer there means "nothing
    /// has loaded", not "unsupported". Refusing on it would risk a button that
    /// silently does nothing, which is the one outcome this control has already
    /// been through. So the attempt is made regardless and the result is
    /// returned as a string for Swift to act on.
    static let enterSystemPlayerSource = """
    (function () {
      try {
        var v = document.querySelector('\(videoSelector)');
        if (!v) { return 'no-video'; }
        if (v.webkitDisplayingFullscreen) { return 'already'; }
        if (typeof v.webkitEnterFullscreen !== 'function') { return 'unsupported'; }
        v.webkitEnterFullscreen();
        return v.webkitSupportsFullscreen ? 'entered' : 'entered-unreported';
      } catch (e) { return 'threw: ' + e; }
    })();
    """
}

final class ChzzkPlayerBridge: NSObject, WKScriptMessageHandler {
    private let onState: (Any) -> Void

    init(onState: @escaping (Any) -> Void) {
        self.onState = onState
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        onState(message.body)
    }
}

/// Carries a press on the picture back to the app.
final class ChzzkSurfaceTapBridge: NSObject, WKScriptMessageHandler {
    private let onTap: () -> Void

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        onTap()
    }
}
