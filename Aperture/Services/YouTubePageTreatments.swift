import WebKit

/// Strips YouTube's watch page down to the picture.
///
/// **Without this the "player" pane is a small web browser.** Measured on a
/// watch page at 1190px wide: `ytd-app` is 4,005px tall and the picture is
/// 669px of it. The other 3,300px are YouTube's masthead, its description, its
/// comments and its related column — all of which this app already draws
/// natively in the panel beside the video. Showing them again inside the video
/// pane is not a native surface; it is a web page with native furniture around
/// it.
///
/// So the page is reduced to one *visible* element. Everything the viewer reads
/// comes from `YouTubeWatchReader` and is drawn by SwiftUI; the web view keeps
/// only what SwiftUI cannot draw — the licensed, DRM-capable picture itself.
///
/// **Reduced to look at, not to read.** The page around the picture stays fully
/// laid out, because the app reads its comments and its related column out of
/// that layout. Hiding it with `display: none` — which is what this did first —
/// takes the layout away and the reads come back empty. The stylesheet says why
/// in detail, with the measurement.
///
/// **Nothing here knows which layout YouTube chose.** The player has two homes
/// — measured, `#full-bleed-container` in theatre mode and
/// `#player-container-inner` outside it — and an earlier version named the
/// first, which left a black window with the audio playing whenever the page
/// was in the second. So the rules name `#movie_player` and pin it to the
/// viewport, and every container between it and the document stops mattering.
///
/// Every rule is scoped to `html.ap-watch`, which the script adds only on a
/// watch route. YouTube routes client-side, so the class is re-evaluated on
/// navigation rather than set once — the same reason the readers poll instead
/// of trusting a load event.
///
/// Fails open throughout: a renamed hook leaves the page as stock YouTube
/// rather than breaking the app.
enum YouTubePageTreatments {
    nonisolated static let defaultsKey = "youtube.pageTreatments"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apYTTreatments && window.__apYTTreatments.disable(); undefined;"

    nonisolated static let enableSource =
        "window.__apYTTreatments && window.__apYTTreatments.enable(); undefined;"

    /// The CSS, kept separate so a test can assert what it hides without
    /// running the routing around it.
    nonisolated static let css: String = #"""
    /* **Hidden, not removed — and that distinction is the whole file.**

       The first version hid the watch page with display: none on #columns,
       #below, #secondary and #comments, which are exactly where
       YouTubeWatchReader looks. Measured on a live watch page with that rule
       applied: document.documentElement.scrollHeight collapsed from 3,259px
       to 1,096px, the viewport, so window.scrollTo could not move at all.
       Six sweep steps all reported scrollY 0 and the comment panel came back
       empty. It would have looked like a video nobody had commented on.

       visibility: hidden paints nothing while leaving the layout, the
       intersection observers YouTube pages its comments with, and the
       scrollable overflow intact. Same page, same sweep, this rule instead:
       20 threads on the first step under a header reading "댓글 10,556,837개",
       and the related column at 20 lockups. Comment avatars came back 8 of 12
       loaded either way, so nothing here changes what YouTube fetches — that
       ratio is its own lazy loading.

       So the page is covered rather than dismantled. It is still there, still
       laid out, still readable; the viewer simply never sees any of it. */
    html.ap-watch body {
        visibility: hidden !important;
    }

    /* The picture, painted back in.

       **Anchored on the player, not on the box YouTube keeps it in.** This
       named #full-bleed-container, which holds the player only in theatre
       mode. Measured on a wide window with theatre off: the player moves to
       #player-container-inner under #primary-inner, and
       #full-bleed-container is left 1650×0 with nothing inside it. The rules
       would then have promoted an empty box and revealed nothing — a black
       window, with the audio playing, and no way for the viewer to guess why.

       #movie_player is the player in every one of those layouts, so it is
       what the rules ask for. Measured with theatre on and off, at 900px and
       at 1650px: 1650×807 and 1100×907, the whole pane, every time.

       visibility is also the one property a descendant wins back from a
       hidden ancestor, which is what lets this be an allow-list — "the player,
       and nothing else" — rather than a list of things to hide. A list of
       things to hide is what rots the next time YouTube renames a container. */
    html.ap-watch #movie_player,
    html.ap-watch #movie_player * {
        visibility: visible !important;
    }

    /* **The viewer cannot scroll; the readers still can.**

       No height: 100% here — that is the half of the old rule that collapsed
       the scrollable overflow and took the comments with it. overflow: hidden
       on its own stops a drag from moving the page and leaves window.scrollTo
       working, which is the entire bargain the comment sweep needs. */
    html.ap-watch,
    html.ap-watch body {
        overflow: hidden !important;
        margin: 0 !important;
        padding: 0 !important;
    }

    /* The picture fills the pane, wherever in the page it happens to live.
       Pinning the player itself to the viewport is what makes every container
       between it and the document irrelevant — theatre or not, one column or
       two, the app never has to care which layout YouTube chose.

       Transparent, so what shows around a video that is not the pane's shape
       is the panel the app drew behind it rather than a second black. */
    html.ap-watch #movie_player {
        position: fixed !important;
        inset: 0 !important;
        width: 100vw !important;
        height: 100vh !important;
        max-width: none !important;
        max-height: none !important;
        min-width: 0 !important;
        min-height: 0 !important;
        margin: 0 !important;
        padding: 0 !important;
        background: transparent !important;
        /* The browser generates no pan or zoom of its own from a touch on the
           picture, so a drag across it is the app's to interpret. Half of the
           fix for YouTube's own swipe-down collapsing the video into
           ytd-miniplayer; the other half is in YouTubeSurfaceTap, which
           stops the moves reaching YouTube's own handlers. */
        touch-action: none !important;
        /* Above YouTube's own fixed chrome, which carries z-indexes in the
           2000s. Measured while the comment sweep ran: the player held
           1650×807 at the top of the page, part-way down, and at the bottom. */
        z-index: 2147483000 !important;
    }

    /* **The picture is sized by CSS here, not by YouTube's arithmetic.**

       YouTube writes the video's size onto the element as inline pixels —
       measured width: 1100px; height: 619px; left: 0px; top: 144px —
       computed from its own idea of how big the player is. That number is
       stale the moment the pane changes size, and this app changes the pane's
       size for a living: it is a window someone can grab a corner of.

       object-fit: contain gets the same result without the arithmetic. The
       video fills the pane and keeps its shape at every size, with no resize
       event needed and nothing to go stale. Measured at three window sizes:
       the video's rect matched the pane exactly while the inline pixels
       YouTube had written were still the old ones. */
    html.ap-watch #movie_player .html5-video-container {
        position: absolute !important;
        inset: 0 !important;
        width: 100% !important;
        height: 100% !important;
    }

    html.ap-watch #movie_player video {
        position: absolute !important;
        inset: 0 !important;
        left: 0 !important;
        top: 0 !important;
        width: 100% !important;
        height: 100% !important;
        object-fit: contain !important;
    }

    /* **Every piece of YouTube's own chrome, gone — except during an ad.**

       Hiding only the scrubber left the rest: a press on the picture summoned
       YouTube's play button, its settings gear, its title bar. Native controls
       with a web player's UI underneath them is the worst of both, and it is
       what made this read as cheap.

       Written as "everything that is not the video" rather than as a list of
       class names. The chrome pieces are all direct children of the player —
       measured: .html5-video-container, .ytp-chrome-top, .ytp-gradient-*,
       .ytp-overlays-container, .ytp-cued-thumbnail-overlay, .ytp-spinner
       and a dozen more — and YouTube adds to that list whenever it likes. A
       list would rot; this does not.

       .ytp-ad-module is spared because an ad's own controls are YouTube's to
       show and the app must not cover them. The class itself is only applied
       while no ad is running; see the script. */
    html.ap-watch.ap-hide-chrome #movie_player > *:not(.html5-video-container):not(.ytp-ad-module) {
        display: none !important;
    }
    """#

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apYTTreatments) { window.__apYTTreatments.enable(); return; }

            var STYLE_ID = 'ap-youtube-treatments';
            var on = true;
            var timer = null;

            function style() {
                var el = document.getElementById(STYLE_ID);
                if (el) { return el; }
                el = document.createElement('style');
                el.id = STYLE_ID;
                el.textContent = \#(cssLiteral);
                /* `documentElement` because at document start there is no head
                   yet, and waiting for one is the beat the raw page paints in. */
                (document.head || document.documentElement).appendChild(el);
                return el;
            }

            /* Watch routes only. A Short has its own surface and its own shape,
               and the feed is read from a page that must stay whole. */
            function isWatch() {
                try { return location.pathname === '/watch'; } catch (e) { return false; }
            }

            /* An ad is YouTube's to present. Its skip control, its countdown
               and its "why this ad" all live in the chrome this otherwise
               hides, so the hiding stands down for the length of one. */
            function adShowing() {
                try {
                    var player = document.querySelector('#movie_player');
                    var cls = player ? String(player.className || '') : '';
                    return cls.indexOf('ad-showing') >= 0
                        || cls.indexOf('ad-interrupting') >= 0;
                } catch (e) { return false; }
            }

            /* No "has it been treated yet" check, and none is needed. The
               stylesheet hides the body outright and only paints the player
               back in, so before the player exists there is simply nothing
               visible — the raw page cannot flash through a gap that the CSS
               closes from document start. */
            function apply() {
                try {
                    if (!on) { return; }
                    style();
                    var root = document.documentElement;
                    if (isWatch()) {
                        root.classList.add('ap-watch');
                        if (adShowing()) {
                            root.classList.remove('ap-hide-chrome');
                        } else {
                            root.classList.add('ap-hide-chrome');
                        }
                    } else {
                        root.classList.remove('ap-watch');
                        root.classList.remove('ap-hide-chrome');
                    }
                } catch (e) {}
            }

            /* YouTube routes client-side, so there is no navigation event to
               hang this on — the same reason every reader here polls. Cheap:
               a class check on an interval, not a DOM walk. */
            function start() {
                apply();
                if (timer) { return; }
                timer = setInterval(apply, 100);
            }

            window.__apYTTreatments = {
                enable: function () { on = true; start(); },
                disable: function () {
                    on = false;
                    try {
                        document.documentElement.classList.remove('ap-watch');
                        document.documentElement.classList.remove('ap-hide-chrome');
                        var el = document.getElementById(STYLE_ID);
                        if (el && el.parentNode) { el.parentNode.removeChild(el); }
                    } catch (e) {}
                }
            };

            start();
        } catch (e) { /* fail open: the page is stock YouTube */ }
    })();
    """#

    /// The CSS as a JavaScript string literal. JSON is a safe one, and the CSS
    /// is arbitrary text with quotes and newlines in it.
    nonisolated private static var cssLiteral: String {
        guard let data = try? JSONEncoder().encode(css),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }
}
