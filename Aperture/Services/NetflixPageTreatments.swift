import WebKit

/// Cosmetic, fail-open treatments for the signed-in Netflix web app.
///
/// Design rules, in priority order:
/// * One `WKUserScript` (`.atDocumentEnd`, main frame only, isolated
///   `.defaultClient` content world) injects a single `<style>` element and
///   keeps a `data-nv-route` attribute on `<html>` in sync with Netflix's
///   SPA route. All hiding is pure CSS (`display: none`); no Netflix DOM is
///   removed or rewritten, and no Netflix JS is patched — the only Netflix
///   code ever invoked is `.click()` on its own hidden header nav link, to
///   drive a section switch through Netflix's router (see `navigate`).
/// * Fail open: if Netflix renames a class, the selector stops matching and
///   the page renders exactly as it does today. Every JS block is wrapped in
///   try/catch; a thrown error degrades to current behavior.
/// * Scope: the route classifier only ever emits `browse` (/browse,
///   /latest) and `search` (/search). Login, signup, account, billing,
///   title and watch pages never gain the attribute, so route-scoped rules
///   can never touch them.
/// * Row gestures: Netflix desktop rows do not scroll — `.slider` uses
///   `overflow: hidden` and pages via `translateX` driven by its
///   `.handlePrev`/`.handleNext` arrows, so a horizontal pinch-drag has no
///   scrollable target and falls through as synthesized mouse events: edge
///   drags land on the large arrow hitboxes (full-page jumps) and the
///   release can deliver a click to whatever tile sits under the end
///   position (wrong title opens). Capture-phase pointer listeners (touch
///   fallback when pointer events are absent) translate a horizontal swipe
///   that *started inside a row* into a `.click()` on that row's own
///   visible arrow, and a capture-phase click listener swallows the single
///   stray click that trails a real drag (movement > 12 px). Both act only
///   while `data-nv-route` is present — login, watch and account pages
///   never carry it, so their gestures are untouched. Rows virtualize, so
///   the row container is resolved at gesture time via `closest()`; no
///   MutationObserver anywhere.
/// * Kill switch: `web.pageTreatments` (registered `true`), surfaced in
///   Settings as "Streamlined Web View". Turning it off removes the user
///   script for future loads and disables the live page instantly —
///   including removal of every gesture listener.
///
/// Selector provenance: read off the signed-in member UI directly. Netflix
/// has since moved that UI to hashed CSS-in-JS class names, so the stable
/// hooks are now its `data-uia` automation attributes (`nav[data-uia=
/// "navigation"]`, `carousel-row-section-N`, `standard-card` …) plus the few
/// legacy names that survived (`.mainView`, `.member-footer`). Because every
/// treatment fails open, a hook Netflix retires goes silently inert rather
/// than breaking.
enum NetflixPageTreatments {
    /// UserDefaults key for the kill switch. Registered `true` at session
    /// init; Settings exposes it as "Streamlined Web View".
    static let defaultsKey = "web.pageTreatments"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    /// Evaluated in `.defaultClient` when the toggle turns off. If the
    /// script never ran, `__nvTreatments` is undefined and this is a no-op.
    static let disableSource = "window.__nvTreatments && window.__nvTreatments.disable(); undefined;"

    static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__nvTreatments) { window.__nvTreatments.enable(); return; }

            var css = [
                /* The window is the viewport — it must never pan. Netflix's */
                /* row tracks overflow far past the viewport (a 1568px       */
                /* window carries a 5024px track) on `overflow: visible`,    */
                /* which makes the whole document horizontally scrollable.   */
                /* `clip` stops the pan without turning the element into a   */
                /* scroll container the way `hidden` would — so vertical     */
                /* scrolling and any sticky descendant still behave.         */
                ':root[data-nv-route], :root[data-nv-route] body',
                '  { overflow-x: clip !important; overscroll-behavior: none !important; }',

                /* Duplicate chrome: the app's tab rail owns navigation.    */
                /* The sticky top bar overlays the billboard, so hiding it  */
                /* leaves no hole. The notifications bell goes with it — a  */
                /* deliberate trade; the account ornament owns profile.     */
                ':root[data-nv-route] nav[data-uia="navigation"] { display: none !important; }',

                /* Corporate footer under the browse rows reads "website".  */
                ':root[data-nv-route="browse"] .member-footer { display: none !important; }',

                /* visionOS derives system gaze-highlight regions from      */
                /* interactive elements including cursor:pointer targets.   */
                /* Cards are anchors already; this guarantees the carousel  */
                /* buttons and their inner glyphs qualify too.              */
                ':root[data-nv-route] [data-uia="carousel-left-button"],',
                ':root[data-nv-route] [data-uia="carousel-right-button"],',
                ':root[data-nv-route] [data-uia="carousel-left-button"] *,',
                ':root[data-nv-route] [data-uia="carousel-right-button"] *,',
                ':root[data-nv-route] [data-uia="play-video-button"],',
                ':root[data-nv-route] [data-uia="billboard-more-info"]',
                '  { cursor: pointer; }',

                /* Netflix's paging arrows are thin full-height strips, sized */
                /* for a mouse thrown at the edge of the screen. Gaze needs a */
                /* target it can rest on, so they become round buttons with a */
                /* real hit area.                                             */
                /*                                                            */
                /* They float over the row rather than sitting in its flow:   */
                /* as flex siblings the enlarged buttons took 82px off each   */
                /* end of the track, and a press meant for the first tile     */
                /* landed on the button instead — instrumented as presses on  */
                /* the arrow's own <svg>, with no card under them.            */
                ':root[data-nv-route] [data-uia="carousel-scroller"]',
                '  { position: relative !important; }',
                ':root[data-nv-route] [data-uia="carousel-left-button"] { left: 6px !important; }',
                ':root[data-nv-route] [data-uia="carousel-right-button"] { right: 6px !important; }',
                ':root[data-nv-route] [data-uia="carousel-left-button"],',
                ':root[data-nv-route] [data-uia="carousel-right-button"]',
                '  { position: absolute !important; z-index: 2 !important;',
                '    top: 50% !important; transform: translateY(-50%) !important;',
                '    width: 62px !important; min-width: 62px !important;',
                '    height: 62px !important; min-height: 62px !important;',
                '    border-radius: 50% !important; padding: 0 !important;',
                '    background: rgba(44, 44, 48, 0.55) !important;',
                '    -webkit-backdrop-filter: blur(24px) saturate(180%) !important;',
                '    backdrop-filter: blur(24px) saturate(180%) !important;',
                '    border: 1px solid rgba(255, 255, 255, 0.22) !important;',
                '    box-shadow: 0 10px 28px rgba(0, 0, 0, 0.38) !important;',
                '    opacity: 1 !important;',
                '    transition: background 140ms ease-out, filter 140ms ease-out !important; }',
                /* :active is the pinch — the only press signal the page gets. */
                ':root[data-nv-route] [data-uia="carousel-left-button"]:active,',
                ':root[data-nv-route] [data-uia="carousel-right-button"]:active',
                '  { background: rgba(88, 88, 94, 0.72) !important;',
                '    filter: brightness(1.25) !important; }',

                /* :active fires on pinch (gaze never reaches the page), so */
                /* this is real press feedback, not a hover effect.         */
                ':root[data-nv-route] [data-uia="standard-card"],',
                ':root[data-nv-route] [data-uia="ranked-card"],',
                ':root[data-nv-route] [data-uia="progress-card"]',
                '  { transition: transform 120ms ease-out; }',
                ':root[data-nv-route] [data-uia="standard-card"]:active,',
                ':root[data-nv-route] [data-uia="ranked-card"]:active,',
                ':root[data-nv-route] [data-uia="progress-card"]:active',
                '  { transform: scale(0.97); }',

                /* Glass: Netflix paints flat black on several stacked      */
                /* layers, and the topmost opaque one wins — so every one   */
                /* of them has to go transparent before the window's own    */
                /* visionOS material can show through. Any selector that    */
                /* misses just leaves that layer black, never broken.       */
                /* Only html and body actually paint the page backdrop;      */
                /* the mount and view wrappers are already transparent. The  */
                /* two extra selectors are belt-and-braces for a redesign     */
                /* that moves the fill down a level — going broader than     */
                /* this would strip surfaces modals and the title jawbone    */
                /* need to stay readable.                                    */
                ':root[data-nv-route], :root[data-nv-route] body,',
                ':root[data-nv-route] #appMountPoint, :root[data-nv-route] .mainView',
                '  { background-color: transparent !important; }',

                /* Netflix's type is white and its rows carry no surface of */
                /* their own, so raw glass in a bright Environment leaves   */
                /* titles unreadable. A scrim under the rows restores the   */
                /* contrast the black page used to provide, while the edges */
                /* and gaps stay glass.                                     */
                /* Painted on .mainView, so it sits behind the rows without */
                /* darkening the billboard artwork stacked on top of it.    */
                ':root[data-nv-route] .mainView',
                '  { background-image: linear-gradient(rgba(0, 0, 0, 0.5), rgba(0, 0, 0, 0.35)) !important; }',

                /* Browser tells: web scrollbars on inner scrollers, blue   */
                /* selection, light form controls, drag-select while        */
                /* swiping a carousel, long-pinch callouts.                 */
                ':root:not([data-nv-off]) ::-webkit-scrollbar { width: 0 !important; height: 0 !important; }',
                ':root:not([data-nv-off]) ::selection { background: rgba(229, 9, 20, 0.35); }',
                ':root[data-nv-route] { color-scheme: dark; }',
                ':root[data-nv-route] [data-uia^="carousel-row-section"],',
                ':root[data-nv-route] [data-uia="carousel-scroller"],',
                ':root[data-nv-route] [data-uia="standard-card"],',
                ':root[data-nv-route] [data-uia="ranked-card"],',
                ':root[data-nv-route] [data-uia="progress-card"]',
                '  { -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }',

                /* The system drags any image or link out of the window   */
                /* and opens it in Safari — an app never does that.       */
                ':root[data-nv-route] img, :root[data-nv-route] a',
                '  { -webkit-user-drag: none; }',
                ':root[data-nv-route] input, :root[data-nv-route] textarea',
                '  { -webkit-user-select: auto !important; user-select: auto !important; }'
            ].join('\n');

            var root = document.documentElement;
            var timer = null;

            function classify(path) {
                if (path === '/browse' || path.indexOf('/browse/') === 0) { return 'browse'; }
                if (path === '/latest' || path.indexOf('/latest/') === 0) { return 'browse'; }
                if (path === '/search' || path.indexOf('/search/') === 0) { return 'search'; }
                return null; /* login, signup, account, watch, title… untouched */
            }

            function apply() {
                try {
                    var route = classify(location.pathname);
                    if (route === null) {
                        if (root.hasAttribute('data-nv-route')) { root.removeAttribute('data-nv-route'); }
                    } else if (root.getAttribute('data-nv-route') !== route) {
                        root.setAttribute('data-nv-route', route);
                    }
                } catch (e) { /* fail open */ }
            }

            function ensureStyle() {
                try {
                    if (document.getElementById('nv-page-treatments')) { return; }
                    var style = document.createElement('style');
                    style.id = 'nv-page-treatments';
                    style.textContent = css;
                    (document.head || root).appendChild(style);
                } catch (e) { /* fail open */ }
            }

            /* ---- Row swipe-to-page + drag-click suppression ---------- */
            /* Rows page via .handlePrev/.handleNext, they never scroll.  */
            /* A horizontal pinch-drag therefore falls through as         */
            /* synthesized mouse events: edge drags hit the big arrow     */
            /* hitboxes and the release can click the tile under the end  */
            /* position. Translate a swipe that STARTED inside a row into */
            /* a click on that row's own arrow, and swallow the one stray */
            /* click that trails any real drag. Everything below is inert */
            /* unless data-nv-route is present.                           */

            var HAS_POINTER = ('PointerEvent' in window);
            var EV_DOWN   = HAS_POINTER ? 'pointerdown'   : 'touchstart';
            var EV_MOVE   = HAS_POINTER ? 'pointermove'   : 'touchmove';
            var EV_UP     = HAS_POINTER ? 'pointerup'     : 'touchend';
            var EV_CANCEL = HAS_POINTER ? 'pointercancel' : 'touchcancel';
            /* Down/move/up/cancel never call preventDefault → passive.   */
            /* The click listener DOES preventDefault → not passive.      */
            var MOVE_OPTS  = { capture: true, passive: true };
            var CLICK_OPTS = { capture: true };
            var SWIPE_MIN = 50; /* px of horizontal travel = a swipe      */
            var DRAG_MAX  = 12; /* px beyond which a release is no tap    */

            var gesture = { tracking: false, moved: false, row: null,
                            startX: 0, startY: 0, lastX: 0, lastY: 0 };
            var suppressClick = false;
            var gesturesOn = false;

            function resetGesture() {
                gesture.tracking = false;
                gesture.moved = false;
                gesture.row = null;
            }

            function point(e) {
                if (e.touches && e.touches.length) { return e.touches[0]; }
                if (e.changedTouches && e.changedTouches.length) { return e.changedTouches[0]; }
                return e;
            }

            function findHandle(row, forward) {
                try {
                    var scope = row.closest('.lolomoRow, .rowContainer') || row;
                    var h = scope.querySelector(forward ? '.handleNext' : '.handlePrev') ||
                            scope.querySelector(forward ? '[data-uia="slider-next"]' : '[data-uia="slider-prev"]');
                    if (!h || typeof h.click !== 'function') { return null; }
                    if (h.disabled) { return null; }
                    /* Hidden or inert handles (first page has no prev):  */
                    /* do nothing rather than guess.                      */
                    if (!(h.offsetWidth > 0 && h.offsetHeight > 0)) { return null; }
                    var cs = window.getComputedStyle(h);
                    if (cs && (cs.display === 'none' || cs.visibility === 'hidden' ||
                               cs.pointerEvents === 'none')) { return null; }
                    return h;
                } catch (e) { return null; }
            }

            function onDown(e) {
                try {
                    /* Secondary pointers must not clobber the primary    */
                    /* gesture's state — guard before any reset.          */
                    if (HAS_POINTER) {
                        if (e.isPrimary === false) { return; }
                        if (typeof e.button === 'number' && e.button !== 0) { return; }
                    }
                    /* A fresh primary press always re-arms clicks, so a  */
                    /* stale suppression flag can never eat a later tap.  */
                    suppressClick = false;
                    resetGesture();
                    if (!root.hasAttribute('data-nv-route')) { return; }
                    var p = point(e);
                    if (typeof p.clientX !== 'number') { return; }
                    gesture.tracking = true;
                    gesture.startX = p.clientX;
                    gesture.startY = p.clientY;
                    gesture.lastX = p.clientX;
                    gesture.lastY = p.clientY;
                    /* Rows virtualize — resolve the container NOW, at    */
                    /* gesture time, never via observers.                 */
                    var t = e.target;
                    if (t && t.nodeType !== 1) { t = t.parentElement || null; }
                    gesture.row = (t && typeof t.closest === 'function')
                        ? t.closest('.lolomoRow, .slider, [data-uia*="slider"]')
                        : null;
                } catch (err) { try { resetGesture(); } catch (e2) { /* fail open */ } }
            }

            function onMove(e) {
                try {
                    if (!gesture.tracking) { return; }
                    if (HAS_POINTER && e.isPrimary === false) { return; }
                    var p = point(e);
                    if (typeof p.clientX !== 'number') { return; }
                    gesture.lastX = p.clientX;
                    gesture.lastY = p.clientY;
                    if (!gesture.moved &&
                        (Math.abs(p.clientX - gesture.startX) > DRAG_MAX ||
                         Math.abs(p.clientY - gesture.startY) > DRAG_MAX)) {
                        gesture.moved = true;
                    }
                } catch (err) { /* fail open */ }
            }

            function onUp(e) {
                try {
                    if (!gesture.tracking) { return; }
                    if (HAS_POINTER && e.isPrimary === false) { return; }
                    var p = point(e);
                    if (typeof p.clientX === 'number') {
                        gesture.lastX = p.clientX;
                        gesture.lastY = p.clientY;
                    }
                    var dx = gesture.lastX - gesture.startX;
                    var dy = gesture.lastY - gesture.startY;
                    var moved = gesture.moved;
                    var row = gesture.row;
                    resetGesture();
                    if (!root.hasAttribute('data-nv-route')) { return; }
                    /* Swipe-to-page: horizontal, decisive, started in a  */
                    /* row. Swipe left = content follows finger = next.   */
                    if (row && Math.abs(dx) >= SWIPE_MIN && Math.abs(dx) > 2 * Math.abs(dy)) {
                        var handle = findHandle(row, dx < 0);
                        if (handle) { handle.click(); }
                    }
                    /* Arm suppression only AFTER the programmatic click  */
                    /* above (it dispatches synchronously), so we swallow */
                    /* the browser-synthesized click that trails a real   */
                    /* drag — never our own arrow click, and never a      */
                    /* clean sub-threshold tap. Final displacement also   */
                    /* counts: coalesced pointermoves may never latch     */
                    /* `moved` even though the pointer clearly travelled. */
                    if (moved || Math.abs(dx) > DRAG_MAX || Math.abs(dy) > DRAG_MAX) {
                        suppressClick = true;
                    }
                } catch (err) { try { resetGesture(); } catch (e2) { /* fail open */ } }
            }

            function onCancel() {
                try {
                    resetGesture();
                    suppressClick = false;
                } catch (err) { /* fail open */ }
            }

            function onClick(e) {
                try {
                    if (!suppressClick) { return; }
                    /* Scripted clicks (ours or Netflix's) pass through.  */
                    if (e.isTrusted === false) { return; }
                    suppressClick = false; /* one-shot */
                    if (!root.hasAttribute('data-nv-route')) { return; }
                    e.preventDefault();
                    e.stopPropagation();
                } catch (err) { suppressClick = false; }
            }

            function addGestureListeners() {
                try {
                    if (gesturesOn) { return; }
                    document.addEventListener(EV_DOWN, onDown, MOVE_OPTS);
                    document.addEventListener(EV_MOVE, onMove, MOVE_OPTS);
                    document.addEventListener(EV_UP, onUp, MOVE_OPTS);
                    document.addEventListener(EV_CANCEL, onCancel, MOVE_OPTS);
                    document.addEventListener('click', onClick, CLICK_OPTS);
                    gesturesOn = true;
                } catch (err) { /* fail open */ }
            }

            function removeGestureListeners() {
                try {
                    document.removeEventListener(EV_DOWN, onDown, MOVE_OPTS);
                    document.removeEventListener(EV_MOVE, onMove, MOVE_OPTS);
                    document.removeEventListener(EV_UP, onUp, MOVE_OPTS);
                    document.removeEventListener(EV_CANCEL, onCancel, MOVE_OPTS);
                    document.removeEventListener('click', onClick, CLICK_OPTS);
                    gesturesOn = false;
                    resetGesture();
                    suppressClick = false;
                } catch (err) { /* fail open */ }
            }

            window.__nvTreatments = {
                enable: function () {
                    try {
                        root.removeAttribute('data-nv-off');
                        ensureStyle();
                        apply();
                        /* Netflix routes via pushState, which fires no     */
                        /* event; a cheap 400 ms poll of the path covers    */
                        /* it without touching Netflix code. popstate       */
                        /* catches back/forward instantly.                  */
                        if (timer === null) { timer = setInterval(apply, 400); }
                        window.addEventListener('popstate', apply);
                        addGestureListeners();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        root.setAttribute('data-nv-off', '');
                        root.removeAttribute('data-nv-route');
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        window.removeEventListener('popstate', apply);
                        removeGestureListeners();
                    } catch (e) { /* fail open */ }
                },
                /* Drives Netflix's own client-side router by clicking    */
                /* its (CSS-hidden) header nav link for the target path — */
                /* a section switch with no document reload. Returns      */
                /* whether a matching link was found; false → the native  */
                /* side performs a normal load.                           */
                navigate: function (path) {
                    try {
                        if (root.hasAttribute('data-nv-off')) { return false; }
                        if (typeof path !== 'string' || path.charAt(0) !== '/') { return false; }
                        /* The nav is display:none by the CSS above, but it */
                        /* stays in the DOM — clicking its link still runs  */
                        /* Netflix's router, which is the whole point.      */
                        var links = document.querySelectorAll('nav[data-uia="navigation"] a[href]');
                        for (var i = 0; i < links.length; i++) {
                            var href = (links[i].getAttribute('href') || '').split('?')[0];
                            if (href === path) {
                                links[i].click();
                                apply();
                                return true;
                            }
                        }
                        return false;
                    } catch (e) { return false; }
                }
            };

            window.__nvTreatments.enable();
        } catch (e) { /* fail open: the page behaves exactly as before */ }
    })();
    """#
}
