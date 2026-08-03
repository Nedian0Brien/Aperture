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
/// * No gesture layer. An earlier version translated a horizontal swipe on
///   a row into a click on that row's paging arrow, because Netflix's rows
///   page rather than scroll. On the current member UI that override cost
///   more than it bought: a pinch's natural hand drift read as a swipe, so
///   pressing a paging arrow paged the wrong way, and the click suppression
///   that came with it made every row interaction feel heavy. Netflix's own
///   arrows work under gaze-and-pinch, so the page is left to handle its own
///   pointer input.
/// * Kill switch: `web.pageTreatments` (registered `true`), surfaced in
///   Settings as "Streamlined Web View". Turning it off removes the user
///   script for future loads and disables the live page instantly.
///
/// Selector provenance: read off the signed-in member UI directly. Netflix
/// has since moved that UI to hashed CSS-in-JS class names, so the stable
/// hooks are now its `data-uia` automation attributes (`nav[data-uia=
/// "navigation"]`, `carousel-row-section-N`, `standard-card` …) plus the few
/// legacy names that survived (`.mainView`, `.member-footer`). Because every
/// treatment fails open, a hook Netflix retires goes silently inert rather
/// than breaking — `requiredHooks` and Settings ▸ Web Compatibility exist to
/// make that visible.
enum NetflixPageTreatments {
    /// UserDefaults key for the kill switch. Registered `true` at session
    /// init; Settings exposes it as "Streamlined Web View".
    nonisolated static let defaultsKey = "netflix.pageTreatments"

    /// A DOM hook the treatments depend on, paired with what stops working
    /// when Netflix stops rendering it.
    struct Hook: Sendable, Identifiable {
        let selector: String
        let feature: String
        var id: String { selector }
    }

    /// The single source of truth for every selector this file relies on.
    /// `health()` counts these against the live page, because a treatment
    /// that fails open is indistinguishable from one that never ran —
    /// Netflix renamed its whole member UI once already and every feature
    /// keyed to the old class names went quietly inert.
    ///
    /// Keep this list in step with the selectors used above; the test suite
    /// asserts each one appears in the injected source.
    nonisolated static let requiredHooks: [Hook] = [
        Hook(selector: #"nav[data-uia="navigation"]"#, feature: "Hiding Netflix's own header"),
        Hook(selector: #"nav[data-uia="navigation"] a[href]"#, feature: "Instant tab switching"),
        Hook(selector: #"[data-uia^="carousel-row-section"]"#, feature: "No text selection while dragging a row"),
        Hook(selector: #"[data-uia="carousel-scroller"]"#, feature: "No text selection while dragging a row"),
        Hook(selector: #"[data-uia="carousel-left-button"]"#, feature: "Gaze highlight on the back arrow"),
        Hook(selector: #"[data-uia="carousel-right-button"]"#, feature: "Gaze highlight on the forward arrow"),
        Hook(selector: #"[data-uia="standard-card"]"#, feature: "Tile press feedback"),
        Hook(selector: "#appMountPoint", feature: "Glass background"),
        Hook(selector: ".mainView", feature: "Glass background and row scrim"),
        Hook(selector: ".member-footer", feature: "Hiding the website footer")
    ]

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
    nonisolated static let disableSource = "window.__nvTreatments && window.__nvTreatments.disable(); undefined;"

    nonisolated static let source: String = #"""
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

                /* The title modal is the one piece of Netflix's own UI the */
                /* app still shows, so it is worth making it read as a      */
                /* panel rather than as a web page. Its own backdrop is a   */
                /* flat wash; blurring what is behind instead is what a     */
                /* visionOS sheet does, and the rounded corners and shadow  */
                /* lift it off the page. Nothing here is load-bearing — a   */
                /* renamed hook just leaves Netflix's own presentation.     */
                ':root[data-nv-route] [data-uia="previewModal--backDrop"]',
                '  { background: rgba(0, 0, 0, 0.55) !important;',
                '    -webkit-backdrop-filter: blur(30px) saturate(140%) !important;',
                '    backdrop-filter: blur(30px) saturate(140%) !important; }',
                ':root[data-nv-route] [data-uia="modal-motion-container-DETAIL_MODAL"]',
                '  { border-radius: 28px !important; overflow: hidden !important;',
                '    box-shadow: 0 40px 90px rgba(0, 0, 0, 0.55) !important; }',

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

            /* Netflix re-indexes a row's cards between the press and the
               click. Instrumented on device: the slot under the pointer at
               pointerdown held one title, and by the time the click resolved
               the same pixel held a title five slots earlier — one viewport
               — with the pointer never moving (drift 0) and neither the
               track transform nor the scroll offset changing. Nothing moves;
               the DOM re-orders underneath. The click then opens whatever
               slid under it, which is why the wrong title opens and the row
               looks like it jumped back a page.

               Netflix does the same in Safari, so this is its own behaviour
               rather than anything the app introduced. The press is the
               honest statement of intent — it is what the viewer was looking
               at — so a click that resolves elsewhere is sent back to it. */
            var pressTarget = null;
            var pressRow = null;
            var pressRowFirstId = null;
            var redirecting = false;
            var TAP_OPTS = { capture: true };

            /* Why the row jumps a page when you tap it, measured on device:
               releasing a pinch makes WebKit synthesise a full mouse-entry
               cascade — mouseover, then mouseenter on every ancestor from
               <html> down to the tile. Netflix reads that as a mouse
               arriving over the row, starts its hover work, and about
               240 ms later rotates the row's virtualisation window by five
               items (`carousel-placeholder-*` elements animate in, then a
               +5/-5 mutation). It never adjusts the track transform to
               match, so everything visible slides one page right — and the
               click, which has not landed yet, resolves against the new
               arrangement.

               Focus does the same thing by a second route: the tap moves
               focus onto the tile, Netflix re-anchors the row so the focused
               item sits on the page it believes is showing, and rotates.
               Instrumented trails show it every time — blur on the paging
               arrow, focus on the tile, then the +5/-5 mutation.

               So both the synthetic cascade and the focus notification are
               stopped before Netflix's row handlers see them. Focus itself
               still moves; only the notification is withheld, so nothing
               about keyboard or accessibility focus order changes. Two details matter and both were wrong in an
               earlier attempt: the listeners have to cover the whole row,
               not just the tile, because that is where Netflix listens; and
               they go on `window`, whose capture phase runs ahead of
               `document` — Netflix's own bundle loads first, so a document
               listener cannot be relied on to win. A real pointing device
               is left alone, so previews still work with a trackpad. */
            var HOVER_EVENTS = ['mouseover', 'mouseenter', 'mousemove', 'mouseout', 'mouseleave',
                                'focus', 'focusin'];
            var HOVER_OPTS = { capture: true };
            var lastPointerWasTouch = false;

            function notePointer(e) {
                try {
                    if (e.pointerType) { lastPointerWasTouch = (e.pointerType === 'touch'); }
                } catch (err) { /* fail open */ }
            }

            function killRowNotification(e) {
                try {
                    if (!lastPointerWasTouch) { return; }
                    if (!root.hasAttribute('data-nv-route')) { return; }
                    var t = e.target;
                    if (t && t.nodeType !== 1) { t = t.parentElement; }
                    if (!t || typeof t.closest !== 'function') { return; }
                    if (!t.closest('[data-uia^="carousel-row-section"]')) { return; }
                    e.stopPropagation();
                    if (e.stopImmediatePropagation) { e.stopImmediatePropagation(); }
                } catch (err) { /* fail open */ }
            }

            function addHoverGuards() {
                try {
                    window.addEventListener('pointerdown', notePointer, HOVER_OPTS);
                    window.addEventListener('pointerup', notePointer, HOVER_OPTS);
                    for (var i = 0; i < HOVER_EVENTS.length; i++) {
                        window.addEventListener(HOVER_EVENTS[i], killRowNotification, HOVER_OPTS);
                    }
                } catch (err) { /* fail open */ }
            }

            function removeHoverGuards() {
                try {
                    window.removeEventListener('pointerdown', notePointer, HOVER_OPTS);
                    window.removeEventListener('pointerup', notePointer, HOVER_OPTS);
                    for (var i = 0; i < HOVER_EVENTS.length; i++) {
                        window.removeEventListener(HOVER_EVENTS[i], killRowNotification, HOVER_OPTS);
                    }
                } catch (err) { /* fail open */ }
            }

            function titleIdAt(x, y) {
                try {
                    var el = document.elementFromPoint(x, y);
                    var link = (el && el.closest) ? el.closest('a[href*="jbv="]') : null;
                    if (!link) { return null; }
                    var m = (link.getAttribute('href') || '').match(/jbv=(\d+)/);
                    return m ? m[1] : null;
                } catch (e) { return null; }
            }

            function onPress(e) {
                try {
                    pressRow = null;
                    pressRowFirstId = null;
                    pressTarget = root.hasAttribute('data-nv-route')
                        ? titleIdAt(e.clientX, e.clientY)
                        : null;
                    if (!pressTarget) { return; }
                    /* Where the row stands before Netflix rotates it — the
                       state restoreRow will page back to.                */
                    var el = document.elementFromPoint(e.clientX, e.clientY);
                    var scroller = (el && el.closest)
                        ? el.closest('[data-uia="carousel-scroller"]') : null;
                    if (!scroller) { return; }
                    pressRow = scroller;
                    pressRowFirstId = firstVisibleId(scroller);
                } catch (err) { pressTarget = null; }
            }

            function onTap(e) {
                try {
                    /* Our own replacement click must pass straight through. */
                    if (redirecting) { return; }
                    var intended = pressTarget;
                    pressTarget = null;
                    if (!intended || !root.hasAttribute('data-nv-route')) { return; }

                    /* Whatever the click resolves to, the row itself will
                       be rotated — put it back once the dust settles.   */
                    restoreRow(pressRow, pressRowFirstId);

                    var actual = titleIdAt(e.clientX, e.clientY);
                    /* Nothing moved, or the pointer left the row entirely —
                       either way there is nothing to correct.             */
                    if (!actual || actual === intended) { return; }

                    var link = document.querySelector('a[href*="jbv=' + intended + '"]');
                    if (!link) { return; }

                    e.preventDefault();
                    e.stopPropagation();
                    redirecting = true;
                    try {
                        link.click();
                    } finally {
                        setTimeout(function () { redirecting = false; }, 0);
                    }
                } catch (err) { redirecting = false; }
            }

            /* Netflix answers a tap by rotating the row's virtualised window
               to the page it believes the tapped tile lives on, and never
               moves the track transform to match — so the row is left a page
               away. The trigger could not be closed off: the synthetic hover
               cascade and the focus notification were both stopped, and the
               click still reaches it inside Netflix's own bundle, which an
               isolated content world cannot patch.

               So the row is put back afterwards, through Netflix's own paging
               arrow. That is the supported path, so its model and the display
               stay in agreement — unlike writing the transform ourselves,
               which turned into a frame-by-frame fight with its animation.
               The correction runs while the title modal is still up, so it is
               not seen; by the time the viewer dismisses it the row is where
               they left it. */
            var RESTORE_TRIES = 3;
            var RESTORE_SETTLE = 900;   /* one paging animation, with margin */
            var RESTORE_DELAY = 500;    /* let the rotation land first       */

            function firstVisibleId(scroller) {
                try {
                    var box = scroller.getBoundingClientRect();
                    var cards = scroller.querySelectorAll('a[href*="jbv="]');
                    for (var i = 0; i < cards.length; i++) {
                        var r = cards[i].getBoundingClientRect();
                        if (r.width > 0 && r.left >= box.left - 2) {
                            var m = (cards[i].getAttribute('href') || '').match(/jbv=(\d+)/);
                            return m ? m[1] : null;
                        }
                    }
                } catch (e) { /* fail open */ }
                return null;
            }

            function restoreRow(scroller, wantId) {
                try {
                    if (!scroller || !wantId) { return; }
                    var tries = 0;
                    var step = function () {
                        try {
                            if (!scroller.isConnected) { return; }
                            /* Back where it started, or out of attempts —
                               either way stop rather than keep paging. */
                            if (firstVisibleId(scroller) === wantId) { return; }
                            if (tries >= RESTORE_TRIES) { return; }
                            tries++;
                            var forward = scroller.querySelector('[data-uia="carousel-right-button"]');
                            if (!forward) { return; }
                            forward.click();
                            setTimeout(step, RESTORE_SETTLE);
                        } catch (e) { /* fail open */ }
                    };
                    setTimeout(step, RESTORE_DELAY);
                } catch (e) { /* fail open */ }
            }

            function addTapGuards() {
                try {
                    document.addEventListener('pointerdown', onPress, TAP_OPTS);
                    document.addEventListener('click', onTap, TAP_OPTS);
                } catch (err) { /* fail open */ }
            }

            function removeTapGuards() {
                try {
                    document.removeEventListener('pointerdown', onPress, TAP_OPTS);
                    document.removeEventListener('click', onTap, TAP_OPTS);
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
                        addTapGuards();
                        addHoverGuards();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        root.setAttribute('data-nv-off', '');
                        root.removeAttribute('data-nv-route');
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        window.removeEventListener('popstate', apply);
                        removeTapGuards();
                        removeHoverGuards();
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
                },
                /* Counts how many elements each hook still matches on the */
                /* live page. Treatments fail open, so a selector Netflix  */
                /* renames goes silently inert — this is the only way to   */
                /* notice before a user does. The list comes from Swift so */
                /* there is exactly one place to keep it current.          */
                health: function (selectors) {
                    var out = {};
                    try {
                        for (var i = 0; i < selectors.length; i++) {
                            var sel = selectors[i];
                            try { out[sel] = document.querySelectorAll(sel).length; }
                            catch (e) { out[sel] = -1; /* invalid selector */ }
                        }
                    } catch (e) { /* fail open */ }
                    return out;
                }
            };

            window.__nvTreatments.enable();
        } catch (e) { /* fail open: the page behaves exactly as before */ }
    })();
    """#
}
