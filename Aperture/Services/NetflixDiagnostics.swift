#if DEBUG
import Foundation
import WebKit

/// Development-only bridge that lets the injected page scripts report to the
/// device console. Read it with:
///
/// ```
/// xcrun devicectl device process launch --console --terminate-existing \
///   --device <DEVICE> com.nedian.aperture
/// ```
///
/// This exists because the row-tap bug cannot be reproduced anywhere the page
/// can be inspected: Netflix ignores synthesised events, so a scripted click
/// in a desktop browser never triggers it, and every fix attempted from
/// reasoning alone has missed. The instrumentation below answers one question
/// with evidence — when a tap opens the wrong title, is the element under the
/// pointer the one that opens?
@MainActor
final class NetflixDiagnostics: NSObject, WKScriptMessageHandler {
    static let channel = "apDiag"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            // The default world, so it sees the same DOM Netflix mutates.
            in: .defaultClient
        )
    }

    /// Diagnostics land in a file rather than the console: neither stdout nor
    /// stderr from a windowed visionOS app reaches `devicectl … --console`,
    /// so nothing was ever captured that way. The file comes back with
    ///
    /// ```
    /// xcrun devicectl device copy from --device <DEVICE> \
    ///   --domain-type appDataContainer --domain-identifier com.nedian.aperture \
    ///   --source Documents/apdiag.log --destination .
    /// ```
    private lazy var logURL: URL? = {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("apdiag.log")
    }()

    private lazy var handle: FileHandle? = {
        guard let logURL else { return nil }
        // Truncate per launch, so a pulled log only covers this session.
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        return try? FileHandle(forWritingTo: logURL)
    }()

    /// For the app's own tracing. `stderr` from a windowed visionOS app reaches
    /// nothing — not `devicectl … --console`, not the device console — so
    /// anything the app wants to be able to read back later has to go through
    /// the same file the page scripts use.
    func note(_ line: String) {
        emit(line)
    }

    private func emit(_ line: String) {
        let stamped = "[apDiag] " + line + "\n"
        fputs(stamped, stderr)
        guard let data = stamped.data(using: .utf8) else { return }
        handle?.write(data)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let payload = message.body as? [String: Any] else {
            emit("\(message.body)")
            return
        }
        let phase = payload["phase"] as? String ?? "?"
        let rest = payload
            .filter { $0.key != "phase" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        emit("\(phase) \(rest)")
    }

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apDiag) { return; }
            window.__apDiag = true;

            function post(o) {
                try { window.webkit.messageHandlers.apDiag.postMessage(o); } catch (e) {}
            }

            function jbvOf(node) {
                try {
                    var a = node && node.closest ? node.closest('a[href*="jbv="]') : null;
                    if (!a) { return null; }
                    var m = (a.getAttribute('href') || '').match(/jbv=(\d+)/);
                    return m ? m[1] : null;
                } catch (e) { return null; }
            }

            function rowOf(node) {
                try { return node && node.closest ? node.closest('[data-uia="carousel-scroller"]') : null; }
                catch (e) { return null; }
            }

            function portOf(scroller) {
                try {
                    for (var i = 0; i < scroller.children.length; i++) {
                        if (scroller.children[i].tagName === 'DIV') { return scroller.children[i]; }
                    }
                } catch (e) {}
                return null;
            }

            function txOf(el) {
                try {
                    var m = getComputedStyle(el).transform
                        .match(/matrix\([^,]+,[^,]+,[^,]+,[^,]+,\s*(-?[\d.]+)/);
                    return m ? Math.round(parseFloat(m[1])) : 0;
                } catch (e) { return 0; }
            }

            /* Where the pointer is, what the layout says is under it, and
               where the row sits — captured at press and again at click, so a
               row that moves in between is visible in the difference.     */
            function sample(x, y) {
                var out = { x: Math.round(x), y: Math.round(y) };
                try {
                    var el = document.elementFromPoint(x, y);
                    out.hit = jbvOf(el);
                    var scroller = rowOf(el);
                    if (!scroller) { return out; }
                    out.row = scroller.getAttribute('data-uia') ||
                        (scroller.closest('[data-uia^="carousel-row-section"]') || {}).dataset &&
                        scroller.closest('[data-uia^="carousel-row-section"]').getAttribute('data-uia');
                    var port = portOf(scroller);
                    if (!port) { return out; }
                    var track = port.firstElementChild;
                    out.sl = Math.round(port.scrollLeft);
                    out.tx = track ? txOf(track) : null;
                    out.portW = port.clientWidth;
                    if (track) {
                        var cards = track.querySelectorAll('a[href*="jbv="]');
                        out.n = cards.length;
                        for (var i = 0; i < cards.length; i++) {
                            if (jbvOf(cards[i]) === out.hit) { out.slot = i; break; }
                        }
                        if (cards.length) {
                            out.slotW = Math.round(cards[0].getBoundingClientRect().width);
                        }
                    }
                } catch (e) {}
                return out;
            }

            /* Identifying the node that was pressed, then interrogating that
               same node at click time, is what separates the possibilities:
               a reorder leaves it connected at a new index, a rebuild
               disconnects it, and React reusing nodes leaves it in place
               with a different href. Its on-screen position tells whether
               anything actually moved.                                   */
            function anchorAt(x, y) {
                try {
                    var el = document.elementFromPoint(x, y);
                    return (el && el.closest) ? el.closest('a[href*="jbv="]') : null;
                } catch (e) { return null; }
            }

            function indexOfNode(track, node) {
                try {
                    var cards = track.querySelectorAll('a[href*="jbv="]');
                    for (var i = 0; i < cards.length; i++) {
                        if (cards[i] === node) { return i; }
                    }
                } catch (e) {}
                return -1;
            }

            function idsOf(track) {
                try {
                    var cards = track.querySelectorAll('a[href*="jbv="]');
                    var out = [];
                    for (var i = 0; i < cards.length && i < 4; i++) { out.push(jbvOf(cards[i])); }
                    return out.join(',');
                } catch (e) { return ''; }
            }

            /* The pressed card moves exactly one page right between press and
               click while the track's own transform never changes — so the
               mover is some other ancestor. This walks the chain from the
               card up to the row and records what each level contributes:
               its translateX, its scroll offset, and its left edge. Whatever
               is doing it will be the one entry that differs.            */
            function chainOf(node) {
                try {
                    var parts = [];
                    var el = node;
                    var depth = 0;
                    while (el && depth < 9) {
                        var tag = el.tagName.toLowerCase();
                        var uia = el.getAttribute && el.getAttribute('data-uia');
                        parts.push(
                            depth + ':' + (uia || tag) +
                            ':tx' + txOf(el) +
                            ':sl' + Math.round(el.scrollLeft || 0) +
                            ':L' + Math.round(el.getBoundingClientRect().left)
                        );
                        if (uia && uia.indexOf('carousel-row-section') === 0) { break; }
                        el = el.parentElement;
                        depth++;
                    }
                    return parts.join(' | ');
                } catch (e) { return 'err'; }
            }

            function trackFor(node) {
                try {
                    var scroller = rowOf(node);
                    if (!scroller) { return null; }
                    var port = portOf(scroller);
                    return port ? port.firstElementChild : null;
                } catch (e) { return null; }
            }

            /* The rotation is press-triggered and always exactly one page
               backwards, so something fired between press and click causes
               it. This watches the pressed card's left edge frame by frame
               and, the moment it jumps, reports the events and DOM
               mutations that preceded it — which names the trigger instead
               of guessing at it.                                         */
            var WATCH_TYPES = [
                'pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click',
                'pointerover', 'mouseover', 'pointerenter', 'mouseenter',
                'focusin', 'focus', 'blur', 'focusout',
                'transitionstart', 'transitionend', 'animationstart', 'scroll'
            ];

            function watchForShift(node, startLeft, track) {
                try {
                    if (!node || startLeft === null) { return; }
                    var t0 = performance.now();
                    var log = [];
                    var stamp = function () { return Math.round(performance.now() - t0); };

                    var onAny = function (ev) {
                        try {
                            var t = ev.target;
                            var name = (t && t.getAttribute && t.getAttribute('data-uia'))
                                || (t && t.tagName) || '?';
                            log.push(stamp() + ':' + ev.type + ':' + name);
                            if (log.length > 40) { log.shift(); }
                        } catch (err) {}
                    };
                    for (var i = 0; i < WATCH_TYPES.length; i++) {
                        document.addEventListener(WATCH_TYPES[i], onAny, true);
                    }

                    var mo = null;
                    try {
                        if (track && window.MutationObserver) {
                            mo = new MutationObserver(function (records) {
                                try {
                                    var added = 0, removed = 0;
                                    for (var k = 0; k < records.length; k++) {
                                        added += records[k].addedNodes.length;
                                        removed += records[k].removedNodes.length;
                                    }
                                    log.push(stamp() + ':MUTATE:+' + added + '-' + removed);
                                } catch (err) {}
                            });
                            mo.observe(track, { childList: true });
                        }
                    } catch (err) {}

                    var stop = function (phase, extra) {
                        try {
                            for (var j = 0; j < WATCH_TYPES.length; j++) {
                                document.removeEventListener(WATCH_TYPES[j], onAny, true);
                            }
                            if (mo) { mo.disconnect(); }
                            var payload = { phase: phase, trail: log.join(' | ') };
                            for (var key in extra) { payload[key] = extra[key]; }
                            post(payload);
                        } catch (err) {}
                    };

                    var poll = setInterval(function () {
                        try {
                            var at = stamp();
                            if (!node.isConnected) {
                                clearInterval(poll);
                                stop('shiftGone', { at: at });
                                return;
                            }
                            var left = Math.round(node.getBoundingClientRect().left);
                            if (Math.abs(left - startLeft) > 100) {
                                clearInterval(poll);
                                stop('shift', { at: at, from: startLeft, to: left });
                                return;
                            }
                            if (at > 1200) {
                                clearInterval(poll);
                                stop('noShift', { at: at });
                            }
                        } catch (err) { clearInterval(poll); }
                    }, 16);
                } catch (err) {}
            }

            var pressed = null;

            document.addEventListener('pointerdown', function (e) {
                try {
                    pressed = sample(e.clientX, e.clientY);
                    pressed.type = e.pointerType || '?';
                    var node = anchorAt(e.clientX, e.clientY);
                    pressed.node = node;
                    pressed.href = node ? node.getAttribute('href') : null;
                    pressed.left = node ? Math.round(node.getBoundingClientRect().left) : null;
                    var track = node ? trackFor(node) : null;
                    pressed.track = track;
                    pressed.idx = track ? indexOfNode(track, node) : -1;
                    pressed.head = track ? idsOf(track) : '';
                    pressed.count = track ? track.querySelectorAll('a[href*="jbv="]').length : 0;
                    pressed.chain = node ? chainOf(node) : '';
                    watchForShift(node, pressed.left, track);
                    /* Total element children, not just the ones carrying a
                       jbv link: if the count holds while the jbv count drops,
                       the new head entries are placeholders without links. */
                    pressed.kids = track ? track.children.length : 0;
                    pressed.firstKid = (track && track.children[0])
                        ? (track.children[0].tagName.toLowerCase() +
                           (track.children[0].querySelector('a[href*="jbv="]') ? ':linked' : ':bare'))
                        : null;
                } catch (err) {}
            }, true);

            document.addEventListener('click', function (e) {
                try {
                    var now = sample(e.clientX, e.clientY);
                    if (!now.hit && !(pressed && pressed.hit)) { return; }
                    var node = pressed ? pressed.node : null;
                    var track = (pressed && pressed.track) || null;
                    post({
                        phase: 'tap',
                        pointer: pressed ? pressed.type : '?',
                        pressHit: pressed ? pressed.hit : null,
                        clickHit: now.hit,
                        drift: (pressed && typeof pressed.x === 'number')
                            ? Math.round(Math.abs(now.x - pressed.x)) : null,
                        /* The pressed node, re-interrogated. */
                        nodeAlive: node ? (node.isConnected ? 1 : 0) : null,
                        nodeHrefSame: (node && pressed.href)
                            ? (node.getAttribute('href') === pressed.href ? 1 : 0) : null,
                        nodeIdxWas: pressed ? pressed.idx : null,
                        nodeIdxNow: (node && track) ? indexOfNode(track, node) : null,
                        nodeLeftWas: pressed ? pressed.left : null,
                        nodeLeftNow: (node && node.isConnected)
                            ? Math.round(node.getBoundingClientRect().left) : null,
                        /* And the list it belongs to. */
                        trackAlive: track ? (track.isConnected ? 1 : 0) : null,
                        countWas: pressed ? pressed.count : null,
                        countNow: (track && track.isConnected)
                            ? track.querySelectorAll('a[href*="jbv="]').length : null,
                        headWas: pressed ? pressed.head : null,
                        headNow: (track && track.isConnected) ? idsOf(track) : null,
                        kidsWas: pressed ? pressed.kids : null,
                        kidsNow: (track && track.isConnected) ? track.children.length : null,
                        firstKidWas: pressed ? pressed.firstKid : null,
                        firstKidNow: (track && track.isConnected && track.children[0])
                            ? (track.children[0].tagName.toLowerCase() +
                               (track.children[0].querySelector('a[href*="jbv="]') ? ':linked' : ':bare'))
                            : null,
                        chainWas: pressed ? pressed.chain : null,
                        chainNow: (node && node.isConnected) ? chainOf(node) : null,
                        clickSlot: now.slot, slotW: now.slotW, portW: now.portW,
                        pressTX: pressed ? pressed.tx : null, clickTX: now.tx
                    });
                } catch (err) {}
            }, true);

            /* Netflix opens a title by putting ?jbv=<id> in the URL. Compare
               that against the card the layout said was under the pointer —
               a mismatch is the whole bug, measured rather than argued.  */
            var lastJbv = null;
            setInterval(function () {
                try {
                    var m = location.search.match(/jbv=(\d+)/);
                    var id = m ? m[1] : null;
                    if (id === lastJbv) { return; }
                    lastJbv = id;
                    if (id) { post({ phase: 'opened', jbv: id }); }
                } catch (e) {}
            }, 150);

            /* Anything that moves a row without a tap shows up here.      */
            var seen = [];
            setInterval(function () {
                try {
                    var scrollers = document.querySelectorAll('[data-uia="carousel-scroller"]');
                    for (var i = 0; i < scrollers.length && i < 4; i++) {
                        var port = portOf(scrollers[i]);
                        if (!port) { continue; }
                        var track = port.firstElementChild;
                        var st = Math.round(port.scrollLeft) + ':' + (track ? txOf(track) : 0);
                        if (seen[i] === undefined) { seen[i] = st; continue; }
                        if (seen[i] !== st) {
                            post({ phase: 'rowMoved', row: i, from: seen[i], to: st });
                            seen[i] = st;
                        }
                    }
                } catch (e) {}
            }, 150);

            /* Is the rotation really tap-triggered? Every fix so far has
               assumed so. This watches every row's leading card and its
               track transform on a slow tick, independent of any input, and
               reports the moment either changes together with how long it
               has been since the last press. Rotations arriving with no
               recent press would mean the correlation was never real.   */
            var lastPressAt = 0;
            window.addEventListener('pointerdown', function () {
                try { lastPressAt = Date.now(); } catch (e) {}
            }, true);

            var rowState = [];
            setInterval(function () {
                try {
                    var scrollers = document.querySelectorAll('[data-uia="carousel-scroller"]');
                    for (var i = 0; i < scrollers.length && i < 6; i++) {
                        var port = portOf(scrollers[i]);
                        if (!port) { continue; }
                        var track = port.firstElementChild;
                        if (!track) { continue; }
                        var first = track.querySelector('a[href*="jbv="]');
                        var id = first ? jbvOf(first) : null;
                        var left = first ? Math.round(first.getBoundingClientRect().left) : null;
                        var st = id + '@' + left + '/tx' + txOf(track);
                        if (rowState[i] === undefined) { rowState[i] = st; continue; }
                        if (rowState[i] !== st) {
                            var since = lastPressAt ? (Date.now() - lastPressAt) : -1;
                            post({ phase: 'rowTurn', row: i, from: rowState[i], to: st, sincePressMs: since });
                            rowState[i] = st;
                        }
                    }
                } catch (e) {}
            }, 250);

            /* What a double tap on the picture actually delivers.
               Blocking `dblclick` at document capture did not stop Netflix
               leaving fullscreen, and there are three explanations that a
               guess cannot separate: the event never fires and Netflix counts
               taps itself; it fires but Netflix registered its own capture
               listener on document before ours, so ours runs too late; or it
               is not Netflix at all and visionOS owns the gesture.

               So this listens on `window` — one hop earlier in capture than
               document, which is also where a block would have to move if the
               answer is the second one — and prints the order of everything
               against the moment fullscreen actually ends. */
            function describe(node) {
                try {
                    if (!node || !node.tagName) { return '?'; }
                    var uia = node.getAttribute && node.getAttribute('data-uia');
                    return node.tagName.toLowerCase() + (uia ? '[' + uia + ']' : '');
                } catch (e) { return '?'; }
            }

            var inputT0 = 0;
            function watchInput(e) {
                try {
                    if (location.pathname.indexOf('/watch') !== 0) { return; }
                    var now = Date.now();
                    if (!inputT0 || now - inputT0 > 3000) { inputT0 = now; }
                    post({
                        phase: 'watchInput',
                        ev: e.type,
                        ms: now - inputT0,
                        trusted: e.isTrusted ? 1 : 0,
                        detail: e.detail === undefined ? -1 : e.detail,
                        target: describe(e.target),
                        fs: document.fullscreenElement ? 1 : 0
                    });
                } catch (e2) {}
            }

            var WATCHED = ['pointerdown', 'pointerup', 'click', 'dblclick',
                           'touchstart', 'touchend'];
            for (var wi = 0; wi < WATCHED.length; wi++) {
                window.addEventListener(WATCHED[wi], watchInput, true);
            }
            document.addEventListener('fullscreenchange', function () {
                try {
                    post({
                        phase: 'watchInput',
                        ev: 'fullscreenchange',
                        ms: inputT0 ? (Date.now() - inputT0) : -1,
                        fs: document.fullscreenElement ? 1 : 0
                    });
                } catch (e) {}
            }, true);

            post({ phase: 'ready', path: location.pathname });
        } catch (e) {}
    })();
    """#
}
#endif
