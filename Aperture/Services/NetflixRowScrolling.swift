import WebKit

/// Turns Netflix's paging carousels into real scroll containers.
///
/// Netflix's rows do not scroll. The track is exactly one viewport wide
/// (`width: 100%`, `display: flex`), every card is sized as a share of that
/// track, and paging happens purely by stepping `translateX`. Three layers
/// are rebuilt to make that a scroll view: each card is pinned to the pixel
/// width Netflix's own layout just gave it, which breaks the circularity that
/// otherwise inflates a `max-content` track to sixteen thousand pixels; the
/// track is then sized to its content; and the clip element becomes the
/// scroll port.
///
/// Owning the layout is also what finally fixed the tap-pages-the-row bug.
/// Netflix ships a phone swipe handler that reads a swipe from a few pixels,
/// and a pinch always drifts a little between press and release, so tapping a
/// tile paged the row — in Safari too, not just here. Three attempts to
/// suppress it (hover guard, drag-event guard, `touch-action`) all failed,
/// because the handler is reached by paths we cannot see. Neutralising the
/// transform ends it structurally instead: whatever Netflix decides, it no
/// longer has a means to move the row.
///
/// What this cannot do is make a row endless. Netflix keeps only about
/// fourteen cards in the DOM — a row whose page indicator shows 38 pages
/// still holds fourteen elements, and pressing an arrow swaps their contents
/// rather than appending. So scrolling is smooth across the loaded window,
/// and the arrows still hand off to Netflix's pager to bring in the next one.
/// A genuinely continuous row would mean fetching the catalogue ourselves,
/// which is Netflix's private API and out of bounds.
///
/// Fails open like every other injection here: if the row structure stops
/// matching, no style is applied and no click is intercepted, leaving
/// Netflix's own carousel exactly as it ships.
enum NetflixRowScrolling {
    /// UserDefaults key for the switch. Registered `true` at session init;
    /// Settings exposes it as "Scrollable Rows".
    nonisolated static let defaultsKey = "netflix.rowScrolling"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    /// Evaluated in `.defaultClient` when the switch turns off. If the
    /// script never ran, `__apRows` is undefined and this is a no-op.
    nonisolated static let disableSource = "window.__apRows && window.__apRows.disable(); undefined;"

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apRows) { window.__apRows.enable(); return; }

            var SCROLLER = '[data-uia="carousel-scroller"]';
            var ARROWS = '[data-uia="carousel-left-button"], [data-uia="carousel-right-button"]';
            /* Treat "within a card's width of the end" as the edge: the last */
            /* partial card should recycle rather than creep.                 */
            var EDGE_SLOP = 24;
            /* Capture, so it beats handlers bound further down the tree;
               passive, because nothing here ever calls preventDefault.   */
            var DRAG_OPTS = { capture: true, passive: true };

            /* Gated per row on data-ap-row, not globally: the leading offset
               has to be measured while Netflix's transform is still in
               effect, so a row only converts after it has been read.      */
            var css = [
                /* Cards are declared `flex: 0 0 var(--slot-width, calc((100%
                   - 96px) / 4))`, so their size is a share of the track. Ask
                   the track to size to its content and that is circular — a
                   fourteen-card row inflates to sixteen thousand pixels. So
                   the measured card width is pinned in pixels first; the
                   circularity is gone, and `max-content` then resolves to
                   exactly the sum of the cards.                          */
                '[data-ap-row] > div > div > *',
                '  { flex: 0 0 var(--ap-slot) !important;',
                '    width: var(--ap-slot) !important; max-width: var(--ap-slot) !important; }',
                '[data-ap-row] > div',
                '  { overflow-x: auto !important; overflow-y: hidden !important;',
                '    overscroll-behavior-x: contain !important;',
                /* Hands both panning axes to the browser. Once it claims a  */
                /* drag for scrolling it cancels the pointer stream, so      */
                /* Netflix's own touch swipe-to-page handler — written for   */
                /* phones, and the thing still fighting the scroll — aborts  */
                /* instead of paging. Vertical drags still scroll the page.  */
                '    touch-action: pan-x pan-y !important; }',
                '[data-ap-row] > div::-webkit-scrollbar',
                '  { width: 0 !important; height: 0 !important; }',
                /* Neutralising the transform is what hands position control  */
                /* to scrollLeft — and it also disarms the backwards spring,  */
                /* which was Netflix resetting this same property.            */
                '[data-ap-row] > div > div',
                '  { transform: none !important; transition: none !important;',
                '    width: max-content !important; }'
            ].join('\n');

            var root = document.documentElement;
            var on = false;
            var timer = null;

            function active() {
                var p = location.pathname;
                return p === '/browse' || p.indexOf('/browse/') === 0
                    || p === '/latest' || p.indexOf('/latest/') === 0
                    || p === '/search' || p.indexOf('/search/') === 0;
            }

            function ensureStyle() {
                try {
                    if (document.getElementById('ap-row-scrolling')) { return; }
                    var style = document.createElement('style');
                    style.id = 'ap-row-scrolling';
                    style.textContent = css;
                    (document.head || root).appendChild(style);
                } catch (e) { /* fail open */ }
            }

            /* A row converts once, and only after its leading offset has been
               read. Netflix parks the track at translateX(-125% + 116px), so
               the first cards in the DOM sit off to the left as a previous-
               page buffer. Neutralising the transform without carrying that
               offset into scrollLeft strands the viewer inside the buffer,
               and the actual first page looks like it is missing.        */
            function convert(scroller) {
                try {
                    if (scroller.hasAttribute('data-ap-row')) { return; }
                    var port = portFor(scroller);
                    if (!port) { return; }
                    var track = port.firstElementChild;
                    if (!track) { return; }
                    var card = track.children[0];
                    if (!card) { return; }
                    /* Measured before anything is overridden — this is the
                       width Netflix's own layout arrived at for this window
                       size, so pinning it changes nothing visually.      */
                    var slot = Math.round(card.getBoundingClientRect().width);
                    if (!(slot > 0)) { return; }
                    var lead = Math.round(
                        port.getBoundingClientRect().left - track.getBoundingClientRect().left
                    );
                    if (!(lead >= 0)) { lead = 0; }
                    scroller.style.setProperty('--ap-slot', slot + 'px');
                    scroller.setAttribute('data-ap-lead', String(lead));
                    scroller.setAttribute('data-ap-row', '');
                    /* Keep the viewer looking at what they were looking at:
                       the transform that held this position is gone now. */
                    port.scrollLeft = lead;
                } catch (e) { /* fail open */ }
            }

            function revert(scroller) {
                try {
                    scroller.removeAttribute('data-ap-row');
                    scroller.removeAttribute('data-ap-lead');
                    scroller.style.removeProperty('--ap-slot');
                } catch (e) { /* fail open */ }
            }

            function leadOf(node) {
                try {
                    var scroller = node.closest(SCROLLER);
                    var v = scroller ? parseInt(scroller.getAttribute('data-ap-lead') || '0', 10) : 0;
                    return (isFinite(v) && v > 0) ? v : 0;
                } catch (e) { return 0; }
            }

            function apply() {
                try {
                    var live = on && active();
                    var scrollers = document.querySelectorAll(SCROLLER);
                    for (var i = 0; i < scrollers.length; i++) {
                        if (live) { convert(scrollers[i]); } else { revert(scrollers[i]); }
                    }
                } catch (e) { /* fail open */ }
            }

            /* The scroll port is the scroller's only element child that is a
               div — the other two children are the arrow buttons.          */
            function portFor(node) {
                try {
                    var scroller = node.closest(SCROLLER);
                    if (!scroller) { return null; }
                    var kids = scroller.children;
                    for (var i = 0; i < kids.length; i++) {
                        if (kids[i].tagName === 'DIV') { return kids[i]; }
                    }
                } catch (e) { /* fail open */ }
                return null;
            }

            /* Identity of the loaded window, used to tell when Netflix has
               finished swapping cards in.                                  */
            function signature(port) {
                try {
                    var a = port.querySelector('a[href*="jbv="]');
                    return (a && a.getAttribute('href')) || String(port.scrollWidth);
                } catch (e) { return ''; }
            }

            /* Netflix recycles asynchronously — about a tenth of a second in
               practice. Wait for the swap, then land on the edge the viewer
               is travelling towards so the next scroll continues naturally. */
            function landAfterRecycle(port, forward, lead) {
                try {
                    var before = signature(port);
                    var tries = 0;
                    var poll = setInterval(function () {
                        try {
                            tries++;
                            if (signature(port) === before && tries < 20) { return; }
                            clearInterval(poll);
                            /* The new window carries the same buffers, so land
                               on its first page rather than on its edge.   */
                            port.scrollLeft = forward
                                ? lead
                                : Math.max(0, port.scrollWidth - port.clientWidth - lead);
                        } catch (e) { clearInterval(poll); }
                    }, 50);
                } catch (e) { /* fail open */ }
            }

            function onClick(e) {
                try {
                    if (!on) { return; }
                    var t = e.target;
                    if (t && t.nodeType !== 1) { t = t.parentElement; }
                    if (!t || typeof t.closest !== 'function') { return; }
                    var button = t.closest(ARROWS);
                    if (!button || !button.closest('[data-ap-row]')) { return; }

                    var port = portFor(button);
                    if (!port) { return; }

                    var forward = button.getAttribute('data-uia') === 'carousel-right-button';
                    var lead = leadOf(button);
                    /* Room is measured against the page area, not the raw
                       scroll extent: the buffers at each end belong to the
                       neighbouring windows, so reaching one means recycle. */
                    var room = forward
                        ? (port.scrollWidth - port.clientWidth - lead - port.scrollLeft)
                        : (port.scrollLeft - lead);

                    if (room > EDGE_SLOP) {
                        /* Still inside the loaded window: scroll, and keep
                           Netflix's pager out of it entirely. Capture phase
                           means this runs before React's root listener.   */
                        e.preventDefault();
                        e.stopPropagation();
                        port.scrollBy({
                            left: forward ? port.clientWidth : -port.clientWidth,
                            behavior: 'smooth'
                        });
                        return;
                    }

                    /* At the edge — Netflix's own handler runs and brings in
                       the next window; we only place the viewport after.  */
                    landAfterRecycle(port, forward, lead);
                } catch (err) { /* fail open */ }
            }

            window.__apRows = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        ensureStyle();
                        apply();
                        document.addEventListener('click', onClick, true);
                        document.addEventListener('pointermove', onDrag, DRAG_OPTS);
                        document.addEventListener('touchmove', onDrag, DRAG_OPTS);
                        /* Netflix routes via pushState, which fires no event.
                           The same tick also converts rows as they mount and
                           re-mount — they virtualize, so this never stops. */
                        if (timer === null) { timer = setInterval(apply, 400); }
                        window.addEventListener('popstate', apply);
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        document.removeEventListener('click', onClick, true);
                        document.removeEventListener('pointermove', onDrag, DRAG_OPTS);
                        document.removeEventListener('touchmove', onDrag, DRAG_OPTS);
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        window.removeEventListener('popstate', apply);
                        apply(); /* on = false, so this reverts every row */
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apRows.enable();
        } catch (e) { /* fail open: Netflix's carousel behaves as it ships */ }
    })();
    """#
}
