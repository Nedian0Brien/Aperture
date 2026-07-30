import WebKit

/// Hands Netflix's `<video>` on a watch page to the system's native video
/// player.
///
/// On visionOS WebKit presents a fullscreen `<video>` through AVKit rather
/// than rendering it in the page. That is the only route to the system
/// transport controls and, more importantly, to environment docking — the
/// system can only lift video into an Environment once it owns the
/// presentation. Inline web video stays a flat rectangle in the window.
///
/// The trade is real and the reason this has its own switch: WebKit's
/// fullscreen isolates the video element, so every HTML overlay Netflix
/// draws on top of it disappears. Netflix renders subtitles, "Skip Intro"
/// and "Next Episode" as HTML, not as in-band tracks, so none of them
/// survive the handoff. Users who need subtitles turn this off.
///
/// Like every other injection in this app, it fails open: a miss leaves the
/// stock web player exactly as it was.
enum NativeVideoHandoff {
    /// UserDefaults key for the switch. Registered `true` at session init;
    /// Settings exposes it as "Native Video Player".
    nonisolated static let defaultsKey = "web.nativeVideoPlayer"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    /// Evaluated in `.defaultClient` when the switch turns off. If the
    /// script never ran, `__apNativeVideo` is undefined and this is a no-op.
    nonisolated static let disableSource = "window.__apNativeVideo && window.__apNativeVideo.disable(); undefined;"

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apNativeVideo) { window.__apNativeVideo.enable(); return; }

            var on = false;
            var timer = null;
            var video = null;      /* the element we've wired up            */
            var settled = false;   /* entered, or the user chose to leave   */
            var armed = false;     /* a gesture retry is listening          */
            var lastPath = null;

            function isWatch() {
                var p = location.pathname;
                return p === '/watch' || p.indexOf('/watch/') === 0;
            }

            /* Netflix's player owns the only full-size video on a watch
               page. Picking the largest one keeps this correct even if an
               ad or preview element shares the document.                 */
            function pickVideo() {
                var best = null, bestArea = -1;
                var all = document.getElementsByTagName('video');
                for (var i = 0; i < all.length; i++) {
                    var v = all[i];
                    var area = (v.videoWidth || 0) * (v.videoHeight || 0);
                    if (area > bestArea) { best = v; bestArea = area; }
                }
                return best;
            }

            function enter() {
                try {
                    if (!on || settled || !video) { return false; }
                    if (video.webkitDisplayingFullscreen) { return true; }
                    /* Only true once metadata has landed; before that the
                       call is a guaranteed no-op, so we wait and retry.  */
                    if (!video.webkitSupportsFullscreen) { return false; }
                    if (typeof video.webkitEnterFullscreen !== 'function') { return false; }
                    video.webkitEnterFullscreen();
                    return true;
                } catch (e) { return false; }
            }

            /* WebKit can refuse a scripted fullscreen outside a user
               gesture, and Netflix autoplays on /watch — so there may be
               no gesture to ride in on. Arm a one-shot capture-phase
               listener; the viewer's next pinch anywhere carries it. */
            function armGesture() {
                try {
                    if (armed || settled) { return; }
                    armed = true;
                    document.addEventListener('pointerdown', onGesture, true);
                } catch (e) { /* fail open */ }
            }

            function disarmGesture() {
                try {
                    if (!armed) { return; }
                    armed = false;
                    document.removeEventListener('pointerdown', onGesture, true);
                } catch (e) { /* fail open */ }
            }

            function onGesture() {
                try {
                    disarmGesture();
                    enter();
                } catch (e) { /* fail open */ }
            }

            function onBegin() {
                /* The system player is up; stop trying. */
                settled = true;
                disarmGesture();
            }

            function onEnd() {
                /* The viewer pinched Done. Respect it — never yank them
                   back — until they navigate to a different title.      */
                settled = true;
                disarmGesture();
            }

            function untrack() {
                try {
                    if (video) {
                        video.removeEventListener('webkitbeginfullscreen', onBegin);
                        video.removeEventListener('webkitendfullscreen', onEnd);
                        video.removeEventListener('loadedmetadata', enter);
                        video.removeEventListener('playing', enter);
                    }
                } catch (e) { /* fail open */ }
                video = null;
                disarmGesture();
            }

            function track(next) {
                if (next === video) { return; }
                untrack();
                video = next;
                if (!video) { return; }
                try {
                    video.addEventListener('webkitbeginfullscreen', onBegin);
                    video.addEventListener('webkitendfullscreen', onEnd);
                    video.addEventListener('loadedmetadata', enter);
                    video.addEventListener('playing', enter);
                } catch (e) { /* fail open */ }
            }

            /* Netflix routes client-side, so there is no navigation event
               to hang this on — the same 400 ms cadence the page
               treatments use is enough to catch a new title.           */
            function poll() {
                try {
                    if (!on) { return; }

                    var path = location.pathname;
                    if (path !== lastPath) {
                        lastPath = path;
                        /* A different title is a fresh decision. */
                        settled = false;
                        untrack();
                    }

                    if (!isWatch()) { untrack(); return; }

                    track(pickVideo());
                    if (!video || settled) { return; }
                    if (!enter()) { armGesture(); }
                } catch (e) { /* fail open */ }
            }

            window.__apNativeVideo = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        settled = false;
                        lastPath = null;
                        if (timer === null) { timer = setInterval(poll, 400); }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        untrack();
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apNativeVideo.enable();
        } catch (e) { /* fail open: the stock web player is untouched */ }
    })();
    """#
}
