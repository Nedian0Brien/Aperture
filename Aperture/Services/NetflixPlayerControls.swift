import WebKit

/// The app's transport, drawn inside the page.
///
/// **Why in the page, when the app draws everything else natively.** Playback
/// is fullscreen, and WebKit presents fullscreen outside our window — measured:
/// a marker in the window's own view hierarchy vanishes the moment the web
/// view goes fullscreen, and the app's ornaments vanish with it. Nothing the
/// app draws can sit over the picture. Something inside the fullscreen element
/// can, because it is part of what is being presented.
///
/// This was ruled out once, and the ruling was right at the time: the plan then
/// was to hand the video to AVKit, so page-drawn controls were a worse copy of
/// controls the system would have given us. That route is now closed for good —
/// WebKit disables seeking for `netflix.com` outright, so the system player's
/// timeline is dead no matter what it is told (`NetflixFullscreen` carries the
/// chain). With AVKit gone this is not a worse copy of anything. It is the only
/// surface that exists.
///
/// **It also owns the input.** Netflix reads a tap on the picture as play/pause
/// and a double tap as leave-fullscreen, and leaving fullscreen now ends the
/// viewing, so a stray double tap costs the whole thing. Blocking `dblclick` at
/// `document` capture did not stop it — `window` is one hop earlier in the
/// capture path, and a listener there runs before anything on `document` can.
/// So the surface is claimed at `window`, and what a tap summons is this rather
/// than Netflix's own bar.
///
/// Fail open throughout: every block is wrapped, and if Netflix renames a hook
/// the layer simply does less. Turning off `web.appPlayerControls` removes it
/// and gives Netflix's player back exactly as it ships.
enum NetflixPlayerControls {
    /// Shared with `NetflixInlinePlayer`: one switch for "the app's transport,
    /// rather than Netflix's".
    nonisolated static let defaultsKey = NetflixInlinePlayer.defaultsKey

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apControls && window.__apControls.disable(); undefined;"

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apControls) { window.__apControls.enable(); return; }

            var ROOT_ID = 'ap-ctl';
            var STYLE_ID = 'ap-ctl-style';
            /* Netflix's own bar, replaced by this one. Skip Intro and the
               next-episode card are not in here and stay where they are. */
            var NETFLIX_CHROME = '[data-uia="controls-standard"]';
            /* Anything built to be pressed is let through by its own markup
               rather than by a list of Netflix's buttons, so the ones this
               layer does not replace keep working without being named. */
            var PRESSABLE = 'button, a, input, select, textarea, [role="button"],'
                + ' [role="slider"], [role="menuitem"]';
            var SKIP = 15;
            var HIDE_AFTER_MS = 3500;

            var on = false;
            var timer = null;
            var hideTimer = null;
            var root = null;
            var video = null;
            var scrubbing = false;

            function isWatch() {
                var p = location.pathname;
                return p === '/watch' || p.indexOf('/watch/') === 0;
            }

            /* Netflix's player owns the only full-size video on a watch page;
               picking the largest keeps this right if a preview shares the
               document. */
            function pickVideo() {
                var best = null, bestArea = -1;
                var all = document.getElementsByTagName('video');
                for (var i = 0; i < all.length; i++) {
                    var area = (all[i].videoWidth || 0) * (all[i].videoHeight || 0);
                    if (area > bestArea) { best = all[i]; bestArea = area; }
                }
                return best;
            }

            function timecode(seconds) {
                if (!isFinite(seconds) || seconds < 0) { return '0:00'; }
                var total = Math.floor(seconds);
                var h = Math.floor(total / 3600);
                var m = Math.floor((total % 3600) / 60);
                var s = total % 60;
                function pad(n) { return n < 10 ? '0' + n : '' + n; }
                return h > 0 ? (h + ':' + pad(m) + ':' + pad(s)) : (m + ':' + pad(s));
            }

            /* ---- markup -------------------------------------------------- */

            function icon(paths) {
                return '<svg viewBox="0 0 24 24" aria-hidden="true">' + paths + '</svg>';
            }

            var ICON_PLAY = icon('<path d="M8 5.2v13.6L19 12z" fill="currentColor"/>');
            var ICON_PAUSE = icon('<path d="M7 5h3.4v14H7zM13.6 5H17v14h-3.4z" fill="currentColor"/>');
            var STROKE = ' fill="none" stroke="currentColor" stroke-width="1.9"'
                + ' stroke-linecap="round" stroke-linejoin="round"';
            var ICON_BACK = icon(
                '<path d="M12 6a6 6 0 1 0 6 6"' + STROKE + '/>'
                + '<path d="M12 2.6 8.4 6 12 9.4"' + STROKE + '/>'
                + '<text x="12" y="15.4" text-anchor="middle" font-size="7.4"'
                + ' font-weight="600" fill="currentColor">15</text>'
            );
            var ICON_FORWARD = icon(
                '<path d="M12 6a6 6 0 1 1-6 6"' + STROKE + '/>'
                + '<path d="M12 2.6 15.6 6 12 9.4"' + STROKE + '/>'
                + '<text x="12" y="15.4" text-anchor="middle" font-size="7.4"'
                + ' font-weight="600" fill="currentColor">15</text>'
            );
            var ICON_CLOSE = icon('<path d="M6.5 6.5 17.5 17.5M17.5 6.5 6.5 17.5"' + STROKE + '/>');

            /* Sized for gaze and pinch rather than for a cursor: targets are
               large, spacing is generous, and every one of them carries a
               hover state, because on visionOS `:hover` is what a look is. */
            var CSS = ''
                + '#ap-ctl{position:fixed;inset:0;z-index:2147483000;'
                + 'pointer-events:none;opacity:0;transition:opacity .28s ease;'
                + 'font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;'
                + 'color:#fff;-webkit-user-select:none;user-select:none;}'
                + '#ap-ctl[data-shown="1"]{opacity:1;}'
                + '#ap-ctl[data-shown="1"] .ap-hit{pointer-events:auto;}'

                + '#ap-ctl .ap-scrim{position:absolute;left:0;right:0;bottom:0;height:34vh;'
                + 'background:linear-gradient(to top,rgba(0,0,0,.72),rgba(0,0,0,0));}'
                + '#ap-ctl .ap-scrim-top{position:absolute;left:0;right:0;top:0;height:22vh;'
                + 'background:linear-gradient(to bottom,rgba(0,0,0,.62),rgba(0,0,0,0));}'

                + '#ap-ctl .ap-top{position:absolute;top:40px;left:48px;right:48px;'
                + 'display:flex;align-items:center;gap:22px;}'
                + '#ap-ctl .ap-title{font-size:30px;font-weight:600;letter-spacing:-.01em;'
                + 'text-shadow:0 2px 12px rgba(0,0,0,.6);overflow:hidden;'
                + 'text-overflow:ellipsis;white-space:nowrap;}'

                + '#ap-ctl .ap-bottom{position:absolute;left:48px;right:48px;bottom:46px;'
                + 'display:flex;align-items:center;justify-content:center;}'
                + '#ap-ctl .ap-bar{display:flex;align-items:center;gap:18px;'
                + 'padding:16px 26px;border-radius:999px;'
                + 'background:rgba(38,38,44,.52);'
                + '-webkit-backdrop-filter:blur(44px) saturate(170%);'
                + 'backdrop-filter:blur(44px) saturate(170%);'
                + 'border:1px solid rgba(255,255,255,.15);'
                + 'box-shadow:0 18px 48px rgba(0,0,0,.42);max-width:100%;}'

                + '#ap-ctl .ap-btn{width:72px;height:72px;flex:0 0 auto;border:0;padding:0;'
                + 'border-radius:50%;background:transparent;color:#fff;cursor:pointer;'
                + 'display:flex;align-items:center;justify-content:center;'
                + 'transition:background .18s ease,transform .18s ease;}'
                + '#ap-ctl .ap-btn svg{width:34px;height:34px;display:block;}'
                + '#ap-ctl .ap-btn.ap-main{width:88px;height:88px;}'
                + '#ap-ctl .ap-btn.ap-main svg{width:42px;height:42px;}'
                + '#ap-ctl .ap-btn:hover{background:rgba(255,255,255,.24);transform:scale(1.06);}'
                + '#ap-ctl .ap-btn:active{background:rgba(255,255,255,.34);transform:scale(.97);}'

                + '#ap-ctl .ap-close{width:64px;height:64px;flex:0 0 auto;border:0;padding:0;'
                + 'border-radius:50%;color:#fff;cursor:pointer;'
                + 'display:flex;align-items:center;justify-content:center;'
                + 'background:rgba(38,38,44,.52);'
                + '-webkit-backdrop-filter:blur(44px) saturate(170%);'
                + 'backdrop-filter:blur(44px) saturate(170%);'
                + 'border:1px solid rgba(255,255,255,.15);'
                + 'transition:background .18s ease,transform .18s ease;}'
                + '#ap-ctl .ap-close svg{width:30px;height:30px;display:block;}'
                + '#ap-ctl .ap-close:hover{background:rgba(255,255,255,.26);transform:scale(1.06);}'

                + '#ap-ctl .ap-time{font-size:22px;font-weight:500;'
                + 'font-variant-numeric:tabular-nums;opacity:.82;'
                + 'min-width:86px;flex:0 0 auto;}'
                + '#ap-ctl .ap-time.ap-elapsed{text-align:right;}'

                /* A real range input: it is the one control that already knows
                   how to be dragged by whatever the platform calls a pointer,
                   which is not worth reimplementing on an input system this
                   unusual. Everything below is only its skin. */
                + '#ap-ctl .ap-range{-webkit-appearance:none;appearance:none;'
                + 'flex:1 1 420px;min-width:220px;height:44px;background:transparent;'
                + 'cursor:pointer;margin:0;}'
                + '#ap-ctl .ap-range::-webkit-slider-runnable-track{height:10px;border-radius:5px;'
                + 'background:rgba(255,255,255,.26);}'
                + '#ap-ctl .ap-range::-webkit-slider-thumb{-webkit-appearance:none;appearance:none;'
                + 'width:30px;height:30px;border-radius:50%;background:#fff;margin-top:-10px;'
                + 'box-shadow:0 2px 10px rgba(0,0,0,.45);'
                + 'transition:transform .18s ease;}'
                + '#ap-ctl .ap-range:hover::-webkit-slider-thumb{transform:scale(1.18);}'
                + '#ap-ctl .ap-range::-webkit-slider-thumb:active{transform:scale(1.28);}'

                + '#ap-ctl .ap-hit{position:absolute;inset:0;}'
                + NETFLIX_CHROME + '{display:none !important;}';

            function ensureStyle() {
                try {
                    if (document.getElementById(STYLE_ID)) { return; }
                    var style = document.createElement('style');
                    style.id = STYLE_ID;
                    style.textContent = CSS;
                    (document.head || document.documentElement).appendChild(style);
                } catch (e) { /* fail open */ }
            }

            function removeStyle() {
                try {
                    var style = document.getElementById(STYLE_ID);
                    if (style && style.parentNode) { style.parentNode.removeChild(style); }
                } catch (e) { /* fail open */ }
            }

            function build() {
                var el = document.createElement('div');
                el.id = ROOT_ID;
                el.setAttribute('data-shown', '0');
                el.innerHTML = ''
                    + '<div class="ap-scrim-top"></div>'
                    + '<div class="ap-scrim"></div>'
                    + '<div class="ap-top">'
                    +   '<button class="ap-close" data-ap="exit" aria-label="시청 종료">'
                    +     ICON_CLOSE + '</button>'
                    +   '<div class="ap-title"></div>'
                    + '</div>'
                    + '<div class="ap-bottom"><div class="ap-bar">'
                    +   '<button class="ap-btn" data-ap="back" aria-label="15초 뒤로">'
                    +     ICON_BACK + '</button>'
                    +   '<button class="ap-btn ap-main" data-ap="toggle" aria-label="재생 또는 일시정지">'
                    +     ICON_PLAY + '</button>'
                    +   '<button class="ap-btn" data-ap="forward" aria-label="15초 앞으로">'
                    +     ICON_FORWARD + '</button>'
                    +   '<span class="ap-time ap-elapsed">0:00</span>'
                    +   '<input class="ap-range" type="range" min="0" max="1000" value="0"'
                    +     ' step="1" aria-label="재생 위치">'
                    +   '<span class="ap-time ap-total">0:00</span>'
                    + '</div></div>';
                return el;
            }

            function mount() {
                try {
                    if (root && root.isConnected) { return; }
                    ensureStyle();
                    root = build();
                    (document.body || document.documentElement).appendChild(root);
                    wire();
                    show();
                } catch (e) { root = null; /* fail open */ }
            }

            function unmount() {
                try {
                    if (root && root.parentNode) { root.parentNode.removeChild(root); }
                } catch (e) { /* fail open */ }
                root = null;
                video = null;
                scrubbing = false;
                if (hideTimer !== null) { clearTimeout(hideTimer); hideTimer = null; }
                removeStyle();
            }

            /* ---- visibility ---------------------------------------------- */

            function show() {
                try {
                    if (!root) { return; }
                    root.setAttribute('data-shown', '1');
                    armHide();
                } catch (e) { /* fail open */ }
            }

            function hide() {
                try {
                    if (!root || scrubbing) { return; }
                    root.setAttribute('data-shown', '0');
                } catch (e) { /* fail open */ }
            }

            /* Paused means the viewer is looking at something rather than
               watching it, so the controls stay up until they are not. */
            function armHide() {
                try {
                    if (hideTimer !== null) { clearTimeout(hideTimer); hideTimer = null; }
                    if (!video || video.paused || scrubbing) { return; }
                    hideTimer = setTimeout(function () { hideTimer = null; hide(); }, HIDE_AFTER_MS);
                } catch (e) { /* fail open */ }
            }

            function isShown() {
                try { return !!root && root.getAttribute('data-shown') === '1'; }
                catch (e) { return false; }
            }

            /* ---- transport ----------------------------------------------- */

            function seekTo(seconds) {
                try {
                    if (!video || !isFinite(video.duration)) { return; }
                    video.currentTime = Math.max(0, Math.min(video.duration - 1, seconds));
                } catch (e) { /* fail open */ }
            }

            function act(name) {
                try {
                    switch (name) {
                    case 'toggle':
                        if (!video) { return; }
                        if (video.paused) { video.play(); } else { video.pause(); }
                        break;
                    case 'back':
                        if (video) { seekTo((video.currentTime || 0) - SKIP); }
                        break;
                    case 'forward':
                        if (video) { seekTo((video.currentTime || 0) + SKIP); }
                        break;
                    case 'exit':
                        /* One way out, whichever state we are in: leaving
                           fullscreen is what the app watches for, and it ends
                           the viewing from there. */
                        if (document.fullscreenElement && document.exitFullscreen) {
                            document.exitFullscreen();
                        } else if (window.__apFullscreen) {
                            window.__apFullscreen.stopWatching();
                        }
                        break;
                    }
                    render();
                    show();
                } catch (e) { /* fail open */ }
            }

            function wire() {
                try {
                    root.addEventListener('click', function (e) {
                        try {
                            var target = e.target && e.target.closest
                                ? e.target.closest('[data-ap]') : null;
                            if (!target) { return; }
                            e.stopPropagation();
                            act(target.getAttribute('data-ap'));
                        } catch (e2) { /* fail open */ }
                    });

                    var range = root.querySelector('.ap-range');
                    if (!range) { return; }

                    /* Follow the thumb while it moves, commit when it is let
                       go: asking Netflix to rebuild its buffer on every sample
                       of a drag is a request it should not be given. */
                    range.addEventListener('pointerdown', function () {
                        scrubbing = true;
                        armHide();
                    });
                    range.addEventListener('input', function () {
                        try {
                            scrubbing = true;
                            var elapsed = root.querySelector('.ap-elapsed');
                            if (elapsed && video && isFinite(video.duration)) {
                                elapsed.textContent =
                                    timecode(video.duration * (range.value / 1000));
                            }
                        } catch (e) { /* fail open */ }
                    });
                    range.addEventListener('change', function () {
                        try {
                            if (video && isFinite(video.duration)) {
                                seekTo(video.duration * (range.value / 1000));
                            }
                        } finally {
                            scrubbing = false;
                            armHide();
                        }
                    });
                } catch (e) { /* fail open */ }
            }

            /* ---- surface input ------------------------------------------- */

            function isPressable(target) {
                try {
                    if (!target || typeof target.closest !== 'function') { return false; }
                    return !!target.closest(PRESSABLE);
                } catch (e) { return true; /* unsure: let it through */ }
            }

            /* Registered on `window`, which is the earliest node in the capture
               path. An earlier version sat on `document` and never fired in
               time — a listener a hop further out had already run. */
            function onSurface(e) {
                try {
                    if (!isWatch()) { return; }
                    /* The app presses Netflix's own buttons in script. Those
                       are not the taps this is here to stop. */
                    if (e.isTrusted === false) { return; }
                    var target = e.target;
                    if (root && root.contains(target)) { return; }
                    if (isPressable(target)) { return; }

                    e.stopImmediatePropagation();
                    e.stopPropagation();
                    e.preventDefault();

                    /* A tap on the picture summons this layer rather than
                       toggling playback, and a double tap does nothing at all
                       — which is the point, since leaving fullscreen ends the
                       viewing and a double tap is easy to fire by accident. */
                    if (e.type === 'click') {
                        if (isShown()) { hide(); } else { show(); }
                    }
                } catch (e2) { /* fail open */ }
            }

            /* Narrow this set first if something on a watch page stops
               responding: `click` and `dblclick` are what Netflix is known to
               bind, and the pointer pair is here only in case it counts taps
               itself. */
            var SURFACE_EVENTS = ['click', 'dblclick', 'pointerdown', 'pointerup'];

            function addSurfaceGuards() {
                try {
                    for (var i = 0; i < SURFACE_EVENTS.length; i++) {
                        window.addEventListener(SURFACE_EVENTS[i], onSurface, true);
                    }
                } catch (e) { /* fail open */ }
            }

            function removeSurfaceGuards() {
                try {
                    for (var i = 0; i < SURFACE_EVENTS.length; i++) {
                        window.removeEventListener(SURFACE_EVENTS[i], onSurface, true);
                    }
                } catch (e) { /* fail open */ }
            }

            /* ---- render -------------------------------------------------- */

            function titleText() {
                try {
                    var meta = navigator.mediaSession && navigator.mediaSession.metadata;
                    if (meta && meta.title) {
                        return meta.artist ? (meta.title + ' · ' + meta.artist) : meta.title;
                    }
                } catch (e) { /* fail open */ }
                return '';
            }

            function render() {
                try {
                    if (!root || !video) { return; }

                    var toggle = root.querySelector('[data-ap="toggle"]');
                    if (toggle) {
                        var wanted = video.paused ? ICON_PLAY : ICON_PAUSE;
                        if (toggle.getAttribute('data-icon') !== (video.paused ? 'p' : 'x')) {
                            toggle.innerHTML = wanted;
                            toggle.setAttribute('data-icon', video.paused ? 'p' : 'x');
                        }
                    }

                    var title = root.querySelector('.ap-title');
                    if (title) {
                        var text = titleText();
                        if (text && title.textContent !== text) { title.textContent = text; }
                    }

                    var hasTimeline = isFinite(video.duration) && video.duration > 0;
                    var total = root.querySelector('.ap-total');
                    if (total) { total.textContent = timecode(hasTimeline ? video.duration : 0); }

                    if (scrubbing) { return; }

                    var elapsed = root.querySelector('.ap-elapsed');
                    if (elapsed) { elapsed.textContent = timecode(video.currentTime || 0); }

                    var range = root.querySelector('.ap-range');
                    if (range && hasTimeline) {
                        range.value = String(
                            Math.round(1000 * Math.max(0, Math.min(1,
                                (video.currentTime || 0) / video.duration)))
                        );
                    }
                } catch (e) { /* fail open */ }
            }

            function poll() {
                try {
                    if (!on) { return; }
                    if (!isWatch()) { if (root) { unmount(); } return; }

                    mount();

                    var next = pickVideo();
                    if (next !== video) {
                        video = next;
                        /* A new video is a new viewing: show the controls once
                           and let them settle out of the way on their own. */
                        show();
                    }
                    render();
                } catch (e) { /* fail open */ }
            }

            window.__apControls = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        addSurfaceGuards();
                        if (timer === null) { timer = setInterval(poll, 400); }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        removeSurfaceGuards();
                        unmount();
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apControls.enable();
        } catch (e) { /* fail open: Netflix's own player is untouched */ }
    })();
    """#
}
