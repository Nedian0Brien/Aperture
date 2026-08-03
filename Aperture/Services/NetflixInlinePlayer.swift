import WebKit

/// Playback in the window, driving Netflix's video where it already is.
///
/// This is the whole of playback now. Fullscreen used to be the player, and
/// everything that cost is written up in `ROADMAP.md`; the short version is
/// that WebKit presents fullscreen outside our window, so nothing the app
/// draws can sit over the picture, and the transport had to be drawn into the
/// page instead. Keeping the video inline gives that surface back to SwiftUI.
///
/// Keeping it inline also keeps everything Netflix draws around it — subtitles,
/// Skip Intro, Next Episode. Nothing has to be mirrored because nothing was
/// taken away. The one thing it forfeits is docking into a visionOS
/// Environment, which is `NativeVideoHandoff`'s job and a deliberate second
/// surface rather than the default.
///
/// **Seeking does not live here any more.** `NetflixPlayerAPI` owns it, and
/// what is left in this file is the last two rungs of its ladder.
///
/// The history is worth keeping because it is what closed each route. Writing
/// `currentTime` works, narrowly — a device probe landed a five-second nudge
/// and the element came through it:
///
/// ```
/// seek probe: from=1375 target=1380 landed=1383 sameElement=1 videos=1
/// ```
///
/// — but only inside what Netflix has already fetched. The stream is Media
/// Source; land outside the buffer and the element waits for data Netflix will
/// never append, because as far as Netflix knows no seek happened. Measured on
/// a real title, a buffered window is about **forty-five seconds** wide:
///
/// ```
/// seek direct no-timeline from=698 target=1745 buffered=686-729 allowed=0
/// ```
///
/// Pressing Netflix's own scrub bar would go *through* its player and lift that
/// ceiling. It is still tried, and it is the reason the chrome below is hidden
/// with `opacity` rather than `display`. But on device the bar was not there to
/// press:
///
/// ```
/// timeline probe: no bar. chrome=0 sliders=0 uias=
/// ```
///
/// Netflix unmounts its controls when it decides nobody is looking, and a
/// synthetic pointer move did not bring them back. So the working route turned
/// out to be neither of these: it is Netflix's own player object, which needs
/// no DOM at all.
enum NetflixInlinePlayer {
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

    static let stopSource = "window.__apInline && window.__apInline.stop(); undefined;"

    static func setRateSource(_ rate: Double) -> String {
        "window.__apInline && window.__apInline.setRate(\(rate)); undefined;"
    }

    /// Dims the picture while the transport is up, the way every media player
    /// does — the controls are what is being looked at, so the film steps back.
    ///
    /// Done in the page rather than with a SwiftUI scrim because a scrim would
    /// have to be drawn *inside* the window, and SwiftUI drawn inside the
    /// window does not appear over a playing video at all. Measured: the scrub
    /// preview was invisible there while its frames were arriving perfectly.
    static func setDimSource(_ on: Bool) -> String {
        "window.__apInline && window.__apInline.setDim(\(on)); undefined;"
    }

    /// What the page reports back, often enough for a scrubber to track.
    struct State: Sendable, Equatable {
        var currentTime: Double = 0
        var duration: Double = 0
        var isPaused = true
        var isSeekable = false
        /// The stretch Netflix has actually fetched around the playhead. The
        /// scrubber draws it, the way every other player does.
        var bufferedStart: Double = 0
        var bufferedEnd: Double = 0
        /// The video's own shape, so the window can be made to match it and
        /// stop drawing bars around a picture that does not need them.
        var aspectRatio: Double = 0
        /// The rendition actually being decoded, which is what a quality badge
        /// should report — not what the title is capable of.
        var videoWidth: Double = 0
        var videoHeight: Double = 0
        var rate: Double = 1

        init() {}

        init?(body: Any) {
            guard let payload = body as? [String: Any],
                  let duration = payload["duration"] as? Double else { return nil }
            self.currentTime = payload["currentTime"] as? Double ?? 0
            self.duration = duration
            self.isPaused = payload["paused"] as? Bool ?? true
            self.isSeekable = payload["seekable"] as? Bool ?? false
            self.bufferedStart = payload["bufferedStart"] as? Double ?? 0
            self.bufferedEnd = payload["bufferedEnd"] as? Double ?? 0
            self.aspectRatio = payload["aspect"] as? Double ?? 0
            self.videoWidth = payload["width"] as? Double ?? 0
            self.videoHeight = payload["height"] as? Double ?? 0
            self.rate = payload["rate"] as? Double ?? 1
        }

        var hasTimeline: Bool { duration > 0 && duration.isFinite }

        /// Only meaningful once the video has described itself; before that
        /// the window has nothing to match and should keep its own shape.
        var hasAspectRatio: Bool { aspectRatio > 0.2 && aspectRatio < 5 }
    }


    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apInline) { window.__apInline.enable(); return; }

            /* Netflix's own scrub bar, and the container its chrome lives in.
               Both are `data-uia` hooks rather than class names, because every
               class name in Netflix's member UI is now a hashed CSS-in-JS
               token and cannot be relied on. */
            var TIMELINE = '[data-uia="timeline-bounding-box"]';
            var PLAYER = '[data-uia="watch-video"]';

            var STYLE_ID = 'ap-watch-style';
            var DIM_ID = 'ap-dim-style';

            /* Netflix's own transport, replaced by the app's.
             *
             * Hidden with `opacity`, never `display` — and this is not a
             * preference. A bar that is not laid out has no rectangle, and the
             * seek route aims at a point along its timeline. `display: none`
             * would take the scrubber out with the chrome.
             *
             * `pointer-events: none` is safe alongside it: it governs hit
             * testing of real input, so a gaze cannot land on a bar nobody can
             * see, while `dispatchEvent` still runs the listeners because
             * dispatching does not hit-test.
             *
             * Skip Intro and the next-episode card are not in here. They are
             * Netflix's, they still work, and they stay visible. */
            var CSS = ''
                + '[data-uia="controls-standard"]{opacity:0 !important;'
                + 'pointer-events:none !important;}'
                /* Netflix's pause card — the title, the synopsis and a
                   "시청 중인 콘텐츠" heading — which says the same things the
                   app now draws over the picture itself. Two of everything is
                   worse than either.
                   Hidden by `opacity` like the rest, which also keeps
                   `NetflixPlayerMetadata`'s fallback working: it reads the
                   evidence overlay's `textContent`, and text survives being
                   invisible in a way it would not survive `display: none`.
                   Selectors are a best guess at markup nobody has dumped yet;
                   `pauseOverlayProbe` reports what is actually there. */
                + '[data-uia="player-pause-overlay"],'
                + '[data-uia^="evidence-overlay"],'
                + '.watch-video--evidence-overlay'
                + '{opacity:0 !important;pointer-events:none !important;}';

            var on = false;
            var dimmed = false;
            var timer = null;
            var video = null;

            function ensureStyle() {
                try {
                    if (document.getElementById(STYLE_ID)) { return; }
                    var style = document.createElement('style');
                    style.id = STYLE_ID;
                    style.textContent = CSS;
                    (document.head || document.documentElement).appendChild(style);
                } catch (e) { /* fail open — Netflix's own bar simply shows */ }
            }

            /* The transition is on the element rather than on a wrapper so it
               survives Netflix re-rendering everything around the video. */
            /* Always present, never removed — only its value changes.
               Netflix dims the picture itself once a pause has sat for a
               while, and a rule that is merely absent cannot override that.
               A rule that is always there, and says `brightness(1)` when the
               app is not dimming, does. */
            function setDim(on) {
                try {
                    var style = document.getElementById(DIM_ID);
                    if (!style) {
                        style = document.createElement('style');
                        style.id = DIM_ID;
                        (document.head || document.documentElement).appendChild(style);
                    }
                    style.textContent = 'video{filter:brightness('
                        + (on ? '0.62' : '1')
                        + ') !important;transition:filter .28s ease !important;}';
                } catch (e) { /* fail open — the picture simply stays bright */ }
            }

            function clearDim() {
                try {
                    var style = document.getElementById(DIM_ID);
                    if (style && style.parentNode) { style.parentNode.removeChild(style); }
                } catch (e) { /* fail open */ }
            }

            function removeStyle() {
                try {
                    var style = document.getElementById(STYLE_ID);
                    if (style && style.parentNode) { style.parentNode.removeChild(style); }
                } catch (e) { /* fail open */ }
            }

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

            /* DEBUG builds carry a diagnostics channel; release builds do not,
               and this is a no-op there. */
            function trace(line) {
                try {
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apDiag;
                    if (h) { h.postMessage({ phase: 'seek', detail: line }); }
                } catch (e) { /* fail open */ }
            }

            /* The stretch of the stream that is actually in hand. */
            function bufferedWindow() {
                try {
                    if (!video || !video.buffered || !video.buffered.length) { return null; }
                    var now = video.currentTime || 0;
                    for (var i = 0; i < video.buffered.length; i++) {
                        var s = video.buffered.start(i), e = video.buffered.end(i);
                        if (now >= s - 1 && now <= e + 1) { return { start: s, end: e }; }
                    }
                    return null;
                } catch (e) { return null; }
            }

            /* ---- seeking ------------------------------------------------ */

            function fire(el, type, x, y) {
                try {
                    var isPointer = type.indexOf('pointer') === 0;
                    var Ctor = (isPointer && window.PointerEvent)
                        ? window.PointerEvent : window.MouseEvent;
                    var init = {
                        bubbles: true, cancelable: true, composed: true, view: window,
                        clientX: x, clientY: y, button: 0,
                        buttons: (type === 'pointerup' || type === 'mouseup') ? 0 : 1
                    };
                    if (isPointer) {
                        init.pointerId = 1; init.pointerType = 'mouse'; init.isPrimary = true;
                    }
                    el.dispatchEvent(new Ctor(type, init));
                } catch (e) { /* fail open */ }
            }

            /* Both families, because a React component binds one or the other
               and there is no telling which from here. A listener that sees
               only its own family is unaffected by the other. */
            var PRESS_ORDER = ['pointerover', 'pointerenter', 'pointerdown', 'mousedown',
                               'pointermove', 'mousemove', 'pointerup', 'mouseup', 'click'];

            function pressAt(el, x, y) {
                for (var i = 0; i < PRESS_ORDER.length; i++) { fire(el, PRESS_ORDER[i], x, y); }
            }

            /* Netflix unmounts its bar when it decides nobody is looking, and
               an unmounted bar has no rectangle to aim at. A pointer move over
               the player is what its own code watches for. This is also why
               the page treatments hide that chrome with `opacity` rather than
               `display` — a bar that is not laid out cannot be measured. */
            function revealChrome() {
                try {
                    var target = document.querySelector(PLAYER) || document.body;
                    if (!target) { return; }
                    var r = target.getBoundingClientRect();
                    var x = r.left + r.width / 2, y = r.top + r.height / 2;
                    fire(target, 'pointermove', x, y);
                    fire(target, 'mousemove', x, y);
                } catch (e) { /* fail open */ }
            }

            function timelineElement() {
                try {
                    var el = document.querySelector(TIMELINE);
                    if (el && el.getBoundingClientRect().width > 0) { return el; }
                    /* Netflix renames things. A wide, short slider is the
                       generic shape of a scrub bar, and is what to fall back
                       to rather than giving up outright. */
                    var all = document.querySelectorAll('[role="slider"]');
                    for (var i = 0; i < all.length; i++) {
                        var r = all[i].getBoundingClientRect();
                        if (r.width > 240 && r.height > 0 && r.height < 140) { return all[i]; }
                    }
                    return null;
                } catch (e) { return null; }
            }

            function seekThroughTimeline(target) {
                try {
                    revealChrome();
                    var el = timelineElement();
                    if (!el) { return false; }
                    var r = el.getBoundingClientRect();
                    if (!(r.width > 0)) { return false; }
                    var f = Math.max(0, Math.min(1, target / video.duration));
                    pressAt(el, r.left + r.width * f, r.top + r.height / 2);
                    return true;
                } catch (e) { return false; }
            }

            /* The fallback, and the reason it is only a fallback: this writes
               `currentTime` directly, which Netflix never learns about, so
               landing outside what it has already fetched strands the element
               waiting for data nobody will append. `seekable` claims the whole
               duration and is no guide here; `buffered` is. */
            function seekDirect(target, why) {
                try {
                    var win = bufferedWindow();
                    var allowed = !!win && target >= win.start && target <= win.end;
                    trace('direct ' + (why || '?')
                        + ' from=' + Math.round(video.currentTime || 0)
                        + ' target=' + Math.round(target)
                        + ' buffered=' + (win ? Math.round(win.start) + '-' + Math.round(win.end) : 'none')
                        + ' allowed=' + (allowed ? 1 : 0));
                    if (!allowed) { return false; }
                    video.currentTime = target;
                    post();
                    return true;
                } catch (e) { return false; }
            }

            function seek(seconds) {
                try {
                    if (!video || !isFinite(video.duration) || video.duration <= 0) { return false; }
                    var target = Math.max(0, Math.min(video.duration - 1, seconds));
                    var before = video.currentTime || 0;

                    if (!seekThroughTimeline(target)) { return seekDirect(target, 'no-timeline'); }

                    /* Dispatching is not landing. If Netflix's bar did not
                       take it the playhead is still where it was, and a
                       bounded direct write — which sometimes refuses, and says
                       so — is better than a control that quietly does nothing. */
                    setTimeout(function () {
                        try {
                            if (!video) { return; }
                            var now = video.currentTime || 0;
                            var arrived = Math.abs(now - target) < 5;
                            var moved = Math.abs(now - before) > 2;
                            trace('timeline target=' + Math.round(target)
                                + ' from=' + Math.round(before)
                                + ' landed=' + Math.round(now)
                                + ' arrived=' + (arrived ? 1 : 0));
                            if (!arrived && !moved) { seekDirect(target, 'timeline-missed'); }
                        } catch (e) { /* fail open */ }
                    }, 700);
                    return true;
                } catch (e) { return false; }
            }

            /* ---- state -------------------------------------------------- */

            function post() {
                try {
                    if (!video) { return; }
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apInline;
                    if (!h) { return; }
                    var win = bufferedWindow();
                    var w = video.videoWidth || 0, ht = video.videoHeight || 0;
                    h.postMessage({
                        currentTime: video.currentTime || 0,
                        duration: isFinite(video.duration) ? video.duration : 0,
                        paused: !!video.paused,
                        seekable: !!(video.seekable && video.seekable.length),
                        bufferedStart: win ? win.start : 0,
                        bufferedEnd: win ? win.end : 0,
                        aspect: (w > 0 && ht > 0) ? (w / ht) : 0,
                        width: w,
                        height: ht,
                        rate: video.playbackRate || 1
                    });
                } catch (e) { /* fail open */ }
            }

            /* ---- surface input ------------------------------------------ */

            /* A double tap on the picture puts Netflix's page into element
               fullscreen, and fullscreen is presented outside our window — so
               the transport ornament, the close button and the dimming toggle
               all vanish with it, for a gesture nobody meant to make.
               Measured on device after the guard that used to stop this was
               deleted along with the in-page transport:

                   ev=dblclick fs=0 → fullscreenchange fs=1

               Registered on `window`, which is the earliest node in the capture
               path; an earlier version sat on `document` and a listener a hop
               further out had already run.

               Propagation only, never `preventDefault()`. Cancelling the event
               also suppressed whatever visionOS reveals its own fullscreen
               chrome from. And anything built to be pressed is let through by
               its markup rather than by name, so Skip Intro and the
               next-episode card keep working without being enumerated. */
            var PRESSABLE = 'button, a, input, select, textarea, [role="button"],'
                + ' [role="slider"], [role="menuitem"], [role="menuitemradio"]';

            /* The picture belongs to the app's transport, and to nothing else.
               A tap summons the transport or puts it away; a double tap does
               nothing at all.

               **Netflix's own surface handling is swallowed, not shared.** It
               reads a tap as play/pause and a double tap as fullscreen, so
               letting the tap through meant reaching for the controls also
               paused the film, and a stray double tap took the window — and
               with it every control the app draws. Both are stopped here.

               Skip Intro and the next-episode card are unaffected: they are
               real buttons, and anything built to be pressed returns above by
               its own markup rather than by being named.

               Propagation only, never `preventDefault()`. Cancelling the event
               also suppressed whatever visionOS reveals its own chrome from. */
            function onSurface(e) {
                try {
                    if (!isWatch()) { return; }
                    /* The app presses Netflix's own buttons in script. Those
                       are not the taps this is here for. */
                    if (e.isTrusted === false) { return; }
                    var t = e.target;
                    if (t && typeof t.closest === 'function' && t.closest(PRESSABLE)) { return; }

                    e.stopImmediatePropagation();
                    e.stopPropagation();

                    if (e.type === 'dblclick') { return; }

                    /* Reported rather than acted on: what a tap toggles is a
                       SwiftUI ornament, which the page knows nothing about. */
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apInline;
                    if (h) { h.postMessage({ tap: true }); }
                } catch (e2) { /* fail open */ }
            }

            var SURFACE_EVENTS = ['click', 'dblclick'];

            function addSurfaceGuard() {
                try {
                    for (var i = 0; i < SURFACE_EVENTS.length; i++) {
                        window.addEventListener(SURFACE_EVENTS[i], onSurface, true);
                    }
                } catch (e) { /* fail open */ }
            }

            function removeSurfaceGuard() {
                try {
                    for (var i = 0; i < SURFACE_EVENTS.length; i++) {
                        window.removeEventListener(SURFACE_EVENTS[i], onSurface, true);
                    }
                } catch (e) { /* fail open */ }
            }

            function poll() {
                try {
                    if (!on) { return; }
                    if (!isWatch()) { video = null; removeStyle(); clearDim(); return; }
                    ensureStyle();
                    /* Netflix's idle dim is applied whenever it likes, so the
                       app's rule has to be standing rather than applied once. */
                    setDim(dimmed);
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
                        addSurfaceGuard();
                        /* Fast enough that a scrubber does not visibly lag,
                           slow enough not to be a cost while watching. */
                        if (timer === null) { timer = setInterval(poll, 250); }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        removeSurfaceGuard();
                        video = null;
                        removeStyle();
                        clearDim();
                    } catch (e) { /* fail open */ }
                },
                seek: function (seconds) { return seek(seconds); },
                nudge: function (delta) {
                    try {
                        if (!video) { return false; }
                        return seek((video.currentTime || 0) + delta);
                    } catch (e) { return false; }
                },
                toggle: function () {
                    try {
                        if (!video) { return; }
                        if (video.paused) { video.play(); } else { video.pause(); }
                        post();
                    } catch (e) { /* fail open */ }
                },
                setDim: function (on) { dimmed = !!on; setDim(dimmed); },
                setRate: function (rate) {
                    try {
                        if (!video) { return; }
                        video.playbackRate = rate;
                        post();
                    } catch (e) { /* fail open */ }
                },
                /* Ending a viewing. Silence first — audio outliving the
                   picture is the worst version of this — then unwind the
                   route, checked again after a beat because Netflix's own
                   exit controls navigate on their way out and stepping back
                   blindly lands a screen further than was asked for. */
                stop: function () {
                    try {
                        var all = document.getElementsByTagName('video');
                        for (var i = 0; i < all.length; i++) {
                            try { all[i].pause(); } catch (e) { /* fail open */ }
                        }
                        setTimeout(function () {
                            try {
                                if (location.pathname.indexOf('/watch') === 0) { history.back(); }
                            } catch (e) { /* fail open */ }
                        }, 350);
                        return true;
                    } catch (e) { return false; }
                }
            };

            window.__apInline.enable();
        } catch (e) { /* fail open: Netflix's own player is untouched */ }
    })();
    """#
}

/// Receives player state for the app's transport controls, and the taps on the
/// picture that summon them.
@MainActor
final class NetflixInlinePlayerBridge: NSObject, WKScriptMessageHandler {
    private let onState: (NetflixInlinePlayer.State) -> Void
    private let onSurfaceTap: () -> Void

    init(
        onState: @escaping (NetflixInlinePlayer.State) -> Void,
        onSurfaceTap: @escaping () -> Void
    ) {
        self.onState = onState
        self.onSurfaceTap = onSurfaceTap
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        if let payload = message.body as? [String: Any], payload["tap"] as? Bool == true {
            onSurfaceTap()
            return
        }
        guard let state = NetflixInlinePlayer.State(body: message.body) else { return }
        onState(state)
    }
}
