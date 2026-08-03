import WebKit

/// Hands Netflix's `<video>` to the system player, which is the one route to
/// docking the picture into a visionOS Environment.
///
/// **A second surface, never the default.** Playback lives in the window with
/// the app's own transport; this is what a viewer asks for when they want the
/// theatre instead of the controls. `ROADMAP.md` carries the trade in full and
/// it is not a small one:
///
/// | | window | docked |
/// |---|---|---|
/// | Environment | ✗ | **✓** |
/// | Scrubber | ✓ | ✗ |
/// | Skip ±15 | ✓ | ✗ |
/// | Skip Intro / Next Episode | ✓ | ✗ |
/// | Subtitles | Netflix's own | mirrored track |
///
/// **The scrubber cannot be recovered, and this is why.** WebKit disables
/// seeking for this domain outright, so the system player is handed a video it
/// believes cannot be seeked:
///
/// * `Quirks.cpp` → `handleNetflixQuirks` enables
///   `NeedsSeekingSupportDisabledQuirk` for `netflix.com`
///   (webkit.org/b/173030, "should always use the livestream UI")
/// * → `HTMLMediaElement::supportsSeeking()` returns false
/// * → `PlaybackSessionModelMediaElement::seekableRanges()` returns `{ }`
/// * → `PlaybackSessionInterfaceLMK::seekableRangesChanged` does
///   `[m_player setCanSeek:!![seekableRanges count]]` → `NO`
///
/// Measured at handover, the element itself is perfectly fine —
/// `dur=4121 seekable=[0-4121] ready=4 mse=1` — and the player still refuses.
/// Injecting `mediaSession.setPositionState` was tried against this and moved
/// the clock but not the scrubber, which fits: the visionOS fullscreen player
/// is LinearMediaKit and reads the element through `PlaybackSessionModel`, not
/// through Media Session. The quirk does not touch
/// `HTMLMediaElement::seekable()`, which is why `NetflixInlinePlayer` can still
/// scrub the same element in the window.
///
/// **Why AVKit rather than element fullscreen.** Both reach an Environment.
/// Element fullscreen presents the *page*, so nothing the app draws can sit
/// over the picture and the transport would have to be drawn into the DOM —
/// which is exactly the 593-line layer this direction deleted. The system
/// player brings its own UI, so there is nothing for us to draw. Its single
/// legible loss is the point of it.
///
/// **No gesture arming.** An earlier version armed a one-shot `pointerdown`
/// listener, on the belief that a scripted `webkitEnterFullscreen` needed a
/// user gesture it could not supply. It does not: every public `WKWebView`
/// script entry point runs with `forceUserGesture:YES`, which `ScriptController`
/// turns into a real activation. The one rule is that the call be reached
/// synchronously inside that script. The listener only ever threw viewers into
/// the system player on their first tap anywhere.
enum NativeVideoHandoff {
    /// Shares `NetflixPlayerMetadata`'s channel: both report on the same
    /// picture, and the app wants one place to hear about it.
    static let channel = NetflixPlayerMetadata.channel

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apHandoff && window.__apHandoff.disable(); undefined;"

    /// Asks for the handoff. Synchronous on purpose: the gesture the app's own
    /// evaluation carries lasts only for this turn.
    nonisolated static let enterSource =
        "window.__apHandoff && window.__apHandoff.enter(); undefined;"

    /// Brings the picture back to the window without waiting for the viewer to
    /// find Done.
    nonisolated static let leaveSource =
        "window.__apHandoff && window.__apHandoff.leave(); undefined;"

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apHandoff) { window.__apHandoff.enable(); return; }

            var on = false;
            var timer = null;
            var video = null;

            function isWatch() {
                var p = location.pathname;
                return p === '/watch' || p.indexOf('/watch/') === 0;
            }

            function pickVideo() {
                var best = null, bestArea = -1;
                var all = document.getElementsByTagName('video');
                for (var i = 0; i < all.length; i++) {
                    var area = (all[i].videoWidth || 0) * (all[i].videoHeight || 0);
                    if (area > bestArea) { best = all[i]; bestArea = area; }
                }
                return best;
            }

            function report(phase, detail) {
                try {
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apPlayer;
                    if (h) { h.postMessage({ phase: phase, detail: detail || '' }); }
                } catch (e) { /* fail open */ }
            }

            /* What the system player is actually handed. Two rounds of
               reasoning about why its scrubber is dead have been wrong, so
               this reports the element's own account of itself at the moment
               of handover instead of guessing a third time. */
            function describe() {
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
                        /* blob: means Media Source Extensions, which is the
                           likeliest reason a native scrubber refuses. */
                        ' mse=' + (src.indexOf('blob:') === 0 ? 1 : 0) +
                        ' dims=' + video.videoWidth + 'x' + video.videoHeight +
                        ' tracks=' + video.textTracks.length;
                } catch (e) { return 'describe failed: ' + e; }
            }

            function onBegin() {
                report('docked');
                report('report', 'at handover ' + describe());
            }

            function onEnd() { report('undocked'); }

            function untrack() {
                try {
                    if (video) {
                        video.removeEventListener('webkitbeginfullscreen', onBegin);
                        video.removeEventListener('webkitendfullscreen', onEnd);
                    }
                } catch (e) { /* fail open */ }
                video = null;
            }

            function track(next) {
                if (next === video) { return; }
                untrack();
                video = next;
                if (!video) { return; }
                try {
                    video.addEventListener('webkitbeginfullscreen', onBegin);
                    video.addEventListener('webkitendfullscreen', onEnd);
                } catch (e) { /* fail open */ }
            }

            /* Netflix routes client-side, so there is no navigation event to
               hang this on. Only the listeners need keeping current — nothing
               here enters anything on its own. */
            function poll() {
                try {
                    if (!on) { return; }
                    if (!isWatch()) { untrack(); return; }
                    track(pickVideo());
                } catch (e) { /* fail open */ }
            }

            window.__apHandoff = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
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
                },
                enter: function () {
                    try {
                        track(pickVideo());
                        if (!video) { return false; }
                        if (video.webkitDisplayingFullscreen) { return true; }
                        /* Only true once metadata has landed. Playback is
                           already running by the time anyone presses this, so
                           it has, but a refusal is reported rather than
                           swallowed — a button that silently does nothing is
                           the worst version of this. */
                        if (!video.webkitSupportsFullscreen) {
                            report('report', 'handoff refused: no fullscreen support');
                            return false;
                        }
                        video.webkitEnterFullscreen();
                        return true;
                    } catch (e) {
                        report('report', 'handoff threw: ' + e);
                        return false;
                    }
                },
                leave: function () {
                    try {
                        if (video && video.webkitDisplayingFullscreen
                            && typeof video.webkitExitFullscreen === 'function') {
                            video.webkitExitFullscreen();
                            return true;
                        }
                        return false;
                    } catch (e) { return false; }
                }
            };

            window.__apHandoff.enable();
        } catch (e) { /* fail open: Netflix's own player is untouched */ }
    })();
    """#
}
