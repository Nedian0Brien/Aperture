import WebKit

/// Takes Netflix's player fullscreen on a watch page, so it can be docked
/// into a visionOS Environment.
///
/// Environments are the point of this app, and the route to one is a
/// fullscreen video: Safari for visionOS 2 added docking for exactly that,
/// and the mountain button appears whenever something is playing fullscreen.
///
/// **Element fullscreen, not video fullscreen.** An earlier version called
/// `video.webkitEnterFullscreen()`, which hands the element to AVKit. That
/// works — the Environment button does appear — but it takes Netflix's entire
/// UI away with it and then refuses to scrub what it was given: measured at
/// handover, `dur=4121 seekable=[0-4121] ready=4` and still a dead timeline.
/// Two commits tried to explain that away and both were wrong.
///
/// The answer was in front of us: Safari plays Netflix in Netflix's own web
/// player, not AVKit, and Environments are reachable there all the same. So
/// this puts Netflix's *player element* into fullscreen through the standard
/// Fullscreen API and leaves everything else alone. Its scrubber, subtitles,
/// Skip Intro and Next Episode all keep working, because none of them were
/// ever taken away — and the video is still fullscreen, which is all docking
/// asks for.
///
/// Netflix's own fullscreen button is pressed when its chrome is mounted, so
/// its layout does whatever it normally does; `requestFullscreen()` on the
/// player container is the fallback.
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

            /* Element fullscreen, not video fullscreen.
               `video.webkitEnterFullscreen()` hands the element to AVKit,
               which takes Netflix's whole UI away with it — and then refuses
               to scrub what it was given. Putting Netflix's *player element*
               into fullscreen instead keeps its own controls, subtitles,
               Skip Intro and Next Episode exactly as they are, and docking
               into an Environment still works: that is what Safari does with
               Netflix, and Environments are reachable there.

               Netflix's own fullscreen button is preferred when the chrome
               is mounted, so its layout does whatever it normally does. */
            function playerElement() {
                try {
                    return document.querySelector('[data-uia="watch-video"]')
                        || (video && video.parentElement)
                        || document.documentElement;
                } catch (e) { return document.documentElement; }
            }

            function enter() {
                try {
                    if (!on || settled || !video) { return false; }
                    if (document.fullscreenElement) { return true; }
                    if (!hasTimeline()) { return false; }

                    var button = document.querySelector('[data-uia="control-fullscreen-enter"]');
                    if (button) { button.click(); return true; }

                    var el = playerElement();
                    if (el && typeof el.requestFullscreen === 'function') {
                        /* Rejects without a user gesture; the gesture retry
                           below carries it in on the viewer's next pinch. */
                        el.requestFullscreen().catch(function () {});
                        return true;
                    }
                    return false;
                } catch (e) { return false; }
            }

            /* The app watches these to know where the handoff got to. */
            function report(phase, detail) {
                try {
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apPlayer;
                    if (h) { h.postMessage({ phase: phase, detail: detail || '' }); }
                } catch (e) { /* fail open */ }
            }

            /* The element's own account of itself at the moment it goes
               fullscreen. Reasoning about this was wrong twice; the reading
               is cheap and settles it. */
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

            function onBegin() {
                /* The system player is up; stop trying. */
                settled = true;
                disarmGesture();
                report('fullscreen');
                report('report', 'at handover ' + describeVideo());
            }

            function onEnd() {
                /* The viewer pinched Done. Respect it — never yank them
                   back — until they navigate to a different title. The page
                   has to come back with them.                           */
                settled = true;
                disarmGesture();
                report('left');
            }

            function onFullscreenChange() {
                try {
                    if (document.fullscreenElement) { onBegin(); } else { onEnd(); }
                } catch (e) { /* fail open */ }
            }

            function untrack() {
                try {
                    if (video) {
                        video.removeEventListener('loadedmetadata', enter);
                        video.removeEventListener('playing', enter);
                    }
                    document.removeEventListener('fullscreenchange', onFullscreenChange);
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
                    video.addEventListener('loadedmetadata', enter);
                    video.addEventListener('playing', enter);
                    document.addEventListener('fullscreenchange', onFullscreenChange);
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
