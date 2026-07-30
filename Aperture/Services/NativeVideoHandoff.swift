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
/// survive the handoff. `NetflixPlayerMetadata` puts the subtitles back by
/// mirroring them into a real `TextTrack`; Skip Intro and Next Episode stay
/// lost.
///
/// **Seeking is lost too, and cannot be recovered here.** Measured at
/// handover: the element reports a finite duration and its whole range as
/// seekable, and still the system player's scrubber and skip buttons are
/// inert — because the media is Media Source Extensions (`mse=1`), which
/// WebKit's native fullscreen does not give an interactive timeline. Nothing
/// the page does changes that, and the app cannot offer controls of its own
/// while the system player owns the window. Anyone who needs to scrub turns
/// this switch off and gets Netflix's own controls back.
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

            /* Waiting for a described timeline before handing over.
               Measured at handover on device: `dur=4121 seekable=[0-4121]
               ready=4` — so the element is fully seekable and the system
               player's dead scrubber is NOT about the timeline being unknown.
               The same reading says `mse=1`: this is Media Source Extensions,
               and WebKit's native fullscreen does not give MSE-backed media
               an interactive timeline. That is not fixable from the page.
               The gate stays because handing over a video that cannot yet
               describe itself is wrong regardless. */
            function hasTimeline() {
                try {
                    if (!isFinite(video.duration) || video.duration <= 0) { return false; }
                    return video.seekable && video.seekable.length > 0;
                } catch (e) { return false; }
            }

            function enter() {
                try {
                    if (!on || settled || !video) { return false; }
                    if (video.webkitDisplayingFullscreen) { return true; }
                    /* Only true once metadata has landed; before that the
                       call is a guaranteed no-op, so we wait and retry.  */
                    if (!video.webkitSupportsFullscreen) { return false; }
                    if (typeof video.webkitEnterFullscreen !== 'function') { return false; }
                    if (!hasTimeline()) { return false; }
                    video.webkitEnterFullscreen();
                    return true;
                } catch (e) { return false; }
            }

            /* The app puts its own cover over the web view while this works,
               and needs to know when to take it away. */
            function report(phase, detail) {
                try {
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apPlayer;
                    if (h) { h.postMessage({ phase: phase, detail: detail || '' }); }
                } catch (e) { /* fail open */ }
            }

            /* What AVKit is actually handed. Two rounds of reasoning about
               why its scrubber is dead have been wrong, so this reports the
               element's own account of itself at the moment of handover
               instead of guessing again. */
            function describeVideo() {
                try {
                    var ranges = [];
                    for (var i = 0; i < video.seekable.length; i++) {
                        ranges.push(Math.round(video.seekable.start(i)) + '-' +
                                    Math.round(video.seekable.end(i)));
                    }
                    var src = video.currentSrc || video.src || '';
                    return 'dur=' + (isFinite(video.duration) ? Math.round(video.duration) : String(video.duration)) +
                        ' seekable=[' + ranges.join(',') + ']' +
                        ' ready=' + video.readyState +
                        ' net=' + video.networkState +
                        /* blob: means Media Source Extensions, which is the
                           likeliest reason a native scrubber refuses. */
                        ' mse=' + (src.indexOf('blob:') === 0 ? 1 : 0) +
                        ' dims=' + video.videoWidth + 'x' + video.videoHeight +
                        ' tracks=' + video.textTracks.length +
                        ' loop=' + (video.loop ? 1 : 0);
                } catch (e) { return 'describe failed: ' + e; }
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

            /* The handoff cannot be instant: webkitEnterFullscreen is a
               no-op until the video reports metadata, so Netflix's own
               player is on screen for the second or two in between. That
               reads as the web player opening and the real one arriving
               late. Covering the page until the system player takes over
               turns it into one transition instead of two.

               The style is this script's own rather than the page
               treatments', so turning those off cannot leave the handoff
               covering a page it can no longer uncover. An attribute
               rather than inline styles, so one removal always undoes it
               completely. */
            var COVER = 'data-ap-handoff';

            /* An overlay, NOT `visibility: hidden` on the body. Hiding the
               body took the video out of the render tree, and WebKit will
               not put an unrendered element into fullscreen — the first
               version of this cover stopped the handoff it was meant to
               smooth. Occluding leaves the video rendered and enterable.

               `pointer-events: none` so the gesture retry can still see the
               viewer's next pinch through it. */
            function installCoverStyle() {
                try {
                    if (document.getElementById('ap-handoff-style')) { return; }
                    var style = document.createElement('style');
                    style.id = 'ap-handoff-style';
                    style.textContent =
                        ':root[' + COVER + ']::after {' +
                        '  content: ""; position: fixed; inset: 0;' +
                        '  background: #000; z-index: 2147483647;' +
                        '  pointer-events: none; }';
                    (document.head || document.documentElement).appendChild(style);
                } catch (e) { /* fail open — the web player just shows */ }
            }

            function cover() {
                try {
                    if (!on || settled) { return; }
                    installCoverStyle();
                    document.documentElement.setAttribute(COVER, '');
                } catch (e) { /* fail open */ }
            }

            function uncover() {
                try { document.documentElement.removeAttribute(COVER); }
                catch (e) { /* fail open */ }
            }

            function onBegin() {
                /* The system player is up; stop trying. */
                settled = true;
                disarmGesture();
                uncover();
                report('fullscreen');
                report('report', 'at handover ' + describeVideo());
            }

            function onEnd() {
                /* The viewer pinched Done. Respect it — never yank them
                   back — until they navigate to a different title. The page
                   has to come back with them.                           */
                settled = true;
                disarmGesture();
                uncover();
                report('left');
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
                        uncover();
                    }

                    if (!isWatch()) { untrack(); uncover(); return; }

                    /* Hide the page from the moment a watch route appears,
                       not from when the video is found — the web player is
                       already drawing by then. */
                    cover();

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
                        uncover();
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apNativeVideo.enable();
        } catch (e) { /* fail open: the stock web player is untouched */ }
    })();
    """#
}
