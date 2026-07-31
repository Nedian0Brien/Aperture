import WebKit

/// Fullscreen *is* the player.
///
/// Watching happens in one place: fullscreen, where visionOS offers to dock
/// the picture into an Environment. Pressing play goes straight there, and
/// leaving fullscreen ends playback and returns to the catalogue. There is no
/// second, smaller player to pass through, because a viewer who presses play
/// once should not watch a player open twice.
///
/// **No user-gesture hack is needed, and one was never needed.** Every public
/// `WKWebView` script entry point runs the script with a gesture attached:
///
/// ```objc
/// - (void)callAsyncJavaScript:… { [self _evaluateJavaScript:… forceUserGesture:YES …]; }
/// ```
///
/// which `ScriptController` turns into a real activation
/// (`UserGestureType::ActivationTriggering`). So each call the app makes mints
/// its own gesture and `requestFullscreen()` is allowed. The one rule is that
/// it must be called *synchronously* inside that script — the token dies at
/// the end of the turn, and an earlier version that asked from a polling loop
/// was outside it, which is why it seemed to need a `pointerdown` listener and
/// threw the viewer into fullscreen on their first tap anywhere.
///
/// **Element fullscreen, not `webkitEnterFullscreen`.** Both reach an
/// Environment; only this one keeps a working scrubber. The AVKit route loses
/// it for a reason nothing on our side can reach — WebKit disables seeking for
/// this domain outright:
///
/// * `Quirks.cpp` → `handleNetflixQuirks` enables
///   `NeedsSeekingSupportDisabledQuirk` for `netflix.com`
///   (webkit.org/b/173030, "should always use the livestream UI")
/// * → `HTMLMediaElement::supportsSeeking()` returns false
/// * → `PlaybackSessionModelMediaElement::seekableRanges()` returns `{ }`
/// * → `PlaybackSessionInterfaceLMK::seekableRangesChanged` does
///   `[m_player setCanSeek:!![seekableRanges count]]` → `NO`
///
/// Note what it does *not* touch: `HTMLMediaElement::seekable()` skips the
/// quirk, so `video.seekable` still reads `[0, duration]` in script and
/// writing `currentTime` still lands. Only the system player's view of the
/// element is blanked. Injecting `mediaSession.setPositionState` was tried
/// against this and moved the clock but not the scrubber, which fits: the
/// visionOS fullscreen player is LinearMediaKit, and it reads the element
/// through `PlaybackSessionModel`, not through Media Session.
enum NetflixFullscreen {
    static let channel = "apPlayer"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apFullscreen && window.__apFullscreen.disable(); undefined;"

    /// Asks for fullscreen on Netflix's player, which is the known-good target
    /// once there is one. Synchronous on purpose: the gesture the app's own
    /// evaluation carries lasts only for this turn.
    nonisolated static let enterSource =
        "window.__apFullscreen && window.__apFullscreen.enter(); undefined;"

    /// Asks for fullscreen on the document, for the moment play is pressed —
    /// when the watch route has not been reached and Netflix's player does not
    /// exist yet. The document does, it is the one element guaranteed to
    /// outlive the route change, and it cannot be confused with the trailer
    /// player inside the open modal.
    nonisolated static let enterDocumentSource =
        "window.__apFullscreen && window.__apFullscreen.enterDocument(); undefined;"

    /// Ends a viewing. Leaving fullscreen is leaving the player, so the video
    /// stops and the route goes back to where playback started.
    nonisolated static let stopWatchingSource =
        "window.__apFullscreen && window.__apFullscreen.stopWatching(); undefined;"

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apFullscreen) { window.__apFullscreen.enable(); return; }

            var on = false;

            function report(phase) {
                try {
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apPlayer;
                    if (h) { h.postMessage({ phase: phase, detail: '' }); }
                } catch (e) { /* fail open */ }
            }

            function playerElement() {
                try {
                    return document.querySelector('[data-uia="watch-video"]')
                        || document.documentElement;
                } catch (e) { return document.documentElement; }
            }

            function onFullscreenChange() {
                report(document.fullscreenElement ? 'fullscreen' : 'left');
            }

            /* Surface input — the tap that toggles playback and the double tap
               that leaves fullscreen — belongs to `NetflixPlayerControls`,
               which draws the layer that replaces both. It was tried here
               first, on `document` capture, and never fired in time: `window`
               is a hop earlier in the capture path and something there had
               already run. That is why it moved rather than got deleted. */

            window.__apFullscreen = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        document.addEventListener('fullscreenchange', onFullscreenChange);
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        document.removeEventListener('fullscreenchange', onFullscreenChange);
                    } catch (e) { /* fail open */ }
                },
                enterDocument: function () {
                    try {
                        if (document.fullscreenElement) { return true; }
                        var el = document.documentElement;
                        if (!el || typeof el.requestFullscreen !== 'function') { return false; }
                        el.requestFullscreen().catch(function () {});
                        return true;
                    } catch (e) { return false; }
                },
                enter: function () {
                    try {
                        if (document.fullscreenElement) { return true; }
                        /* Netflix's own button first, when its chrome is
                           mounted, so its layout does whatever it normally
                           does on the way in. */
                        var button = document.querySelector('[data-uia="control-fullscreen-enter"]');
                        if (button) { button.click(); return true; }

                        var el = playerElement();
                        if (el && typeof el.requestFullscreen === 'function') {
                            el.requestFullscreen().catch(function () {});
                            return true;
                        }
                        return false;
                    } catch (e) { return false; }
                },
                /* Silence first — audio outliving the picture is the worst
                   version of this — then unwind the route. Netflix's own exit
                   controls navigate on their way out, so the route is checked
                   again after a beat rather than stepped back blindly, which
                   would land a screen further than the viewer asked for. */
                stopWatching: function () {
                    try {
                        var all = document.getElementsByTagName('video');
                        for (var i = 0; i < all.length; i++) {
                            try { all[i].pause(); } catch (e) { /* fail open */ }
                        }
                        setTimeout(function () {
                            try {
                                if (location.pathname.indexOf('/watch') === 0) { history.back(); }
                            } catch (e) { /* fail open */ }
                        }, 400);
                        return true;
                    } catch (e) { return false; }
                }
            };

            window.__apFullscreen.enable();
        } catch (e) { /* fail open: Netflix's own player is untouched */ }
    })();
    """#
}
