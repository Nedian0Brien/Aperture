import WebKit

/// Playback with the app's own transport controls, driving Netflix's video
/// where it already is instead of handing it to AVKit.
///
/// `NativeVideoHandoff` lifts the `<video>` into the system player, which is
/// the only route to Environment docking — but that player will not give
/// Media Source Extensions an interactive timeline, so its scrubber and skip
/// buttons are inert. Measured at handover: `dur=4121 seekable=[0-4121]
/// ready=4 mse=1`. The element is perfectly seekable; the player just will
/// not offer it.
///
/// So this does not hand it over. The video stays in the page, the app draws
/// the controls, and they seek the element directly. Confirmed on device
/// before any of this was built:
///
/// ```
/// seek probe: from=1375 target=1380 landed=1383 sameElement=1 videos=1
/// ```
///
/// That probe matters because the same test in a desktop browser tore the
/// video element down every time — but that browser had an automation channel
/// attached, and Netflix reacts to tampering. Reading a real device was the
/// only way to tell the two apart, and it reversed the conclusion.
///
/// Keeping the video in the page also keeps everything Netflix draws around
/// it that the handoff loses: subtitles, Skip Intro, Next Episode. Nothing has
/// to be mirrored because nothing was taken away.
enum NetflixInlinePlayer {
    /// UserDefaults key for the switch. Registered **`false`**.
    ///
    /// Keeping the video in the page is what makes the app's transport
    /// possible, and it is also what forfeits docking into a system
    /// Environment — that only happens once the video is presented
    /// fullscreen. Environments are the point of this app, so the handoff
    /// stays the default and this is the alternative for anyone who would
    /// rather scrub than dock.
    nonisolated static let defaultsKey = "web.appPlayerControls"

    static let channel = "apInline"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apInline && window.__apInline.disable(); undefined;"

    /// Commands from the app. Each is a whole expression so it can go through
    /// `evaluateJavaScript` without ceremony.
    static func seekSource(to seconds: Double) -> String {
        "window.__apInline && window.__apInline.seek(\(seconds)); undefined;"
    }

    static func nudgeSource(by seconds: Double) -> String {
        "window.__apInline && window.__apInline.nudge(\(seconds)); undefined;"
    }

    static let togglePlaySource = "window.__apInline && window.__apInline.toggle(); undefined;"

    /// What the page reports back, often enough for a scrubber to track.
    struct State: Sendable, Equatable {
        var currentTime: Double = 0
        var duration: Double = 0
        var isPaused = true
        var isSeekable = false
        /// True while the page is fullscreen. The app's overlay cannot be
        /// seen there, so the controls step aside and Netflix's own take
        /// over — proven by a probe: a marker in the window's own hierarchy
        /// disappears the moment the web view goes fullscreen.
        var isFullscreen = false

        init() {}

        init?(body: Any) {
            guard let payload = body as? [String: Any],
                  let duration = payload["duration"] as? Double else { return nil }
            self.currentTime = payload["currentTime"] as? Double ?? 0
            self.duration = duration
            self.isPaused = payload["paused"] as? Bool ?? true
            self.isSeekable = payload["seekable"] as? Bool ?? false
            self.isFullscreen = payload["fullscreen"] as? Bool ?? false
        }

        var hasTimeline: Bool { duration > 0 && duration.isFinite }
    }

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apInline) { window.__apInline.enable(); return; }

            var on = false;
            var timer = null;
            var video = null;

            function isWatch() {
                var p = location.pathname;
                return p === '/watch' || p.indexOf('/watch/') === 0;
            }

            /* Netflix's player owns the only full-size video on a watch page;
               picking the largest keeps this right if a preview shares the
               document. */
            function pick() {
                var best = null, bestArea = -1;
                var all = document.getElementsByTagName('video');
                for (var i = 0; i < all.length; i++) {
                    var area = (all[i].videoWidth || 0) * (all[i].videoHeight || 0);
                    if (area > bestArea) { best = all[i]; bestArea = area; }
                }
                return best;
            }

            function post() {
                try {
                    if (!video) { return; }
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apInline;
                    if (!h) { return; }
                    h.postMessage({
                        currentTime: video.currentTime || 0,
                        duration: isFinite(video.duration) ? video.duration : 0,
                        paused: !!video.paused,
                        seekable: !!(video.seekable && video.seekable.length),
                        fullscreen: !!document.fullscreenElement
                    });
                } catch (e) { /* fail open */ }
            }

            function poll() {
                try {
                    if (!on) { return; }
                    if (!isWatch()) { video = null; return; }
                    var next = pick();
                    if (next !== video) { video = next; }
                    post();
                } catch (e) { /* fail open */ }
            }

            window.__apInline = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        /* Fast enough that a scrubber does not visibly lag,
                           slow enough not to be a cost while watching. */
                        if (timer === null) { timer = setInterval(poll, 500); }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        video = null;
                    } catch (e) { /* fail open */ }
                },
                seek: function (seconds) {
                    try {
                        if (!video || !isFinite(video.duration)) { return; }
                        var t = Math.max(0, Math.min(video.duration - 1, seconds));
                        video.currentTime = t;
                        post();
                    } catch (e) { /* fail open */ }
                },
                nudge: function (delta) {
                    try {
                        if (!video) { return; }
                        window.__apInline.seek((video.currentTime || 0) + delta);
                    } catch (e) { /* fail open */ }
                },
                toggle: function () {
                    try {
                        if (!video) { return; }
                        if (video.paused) { video.play(); } else { video.pause(); }
                        post();
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apInline.enable();
        } catch (e) { /* fail open: Netflix's own player is untouched */ }
    })();
    """#
}

/// Receives player state for the app's transport controls.
@MainActor
final class NetflixInlinePlayerBridge: NSObject, WKScriptMessageHandler {
    private let onState: (NetflixInlinePlayer.State) -> Void

    init(onState: @escaping (NetflixInlinePlayer.State) -> Void) {
        self.onState = onState
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let state = NetflixInlinePlayer.State(body: message.body) else { return }
        onState(state)
    }
}
