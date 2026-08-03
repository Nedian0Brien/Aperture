import WebKit

/// Opens a title in the app's own surface instead of Netflix's in-page modal.
///
/// Tapping a tile used to leave the row a page away from where it started.
/// The cause was measured on device: Netflix answers the tap by rotating the
/// row's virtualised window to the page it believes the tile lives on, and
/// never moves the track transform to match. The trigger could not be closed
/// off — the synthetic hover cascade and the focus notification were both
/// stopped, and the click still reaches it inside Netflix's bundle, which an
/// isolated content world cannot patch.
///
/// So Netflix's tile handler is never allowed to run. The tap is taken at the
/// window's capture phase, before anything else sees it, and the title id is
/// handed to the app, which presents `/title/<id>` itself. No handler, no
/// rotation — and the detail surface becomes a real visionOS sheet rather
/// than a web modal, which is the reason to do it beyond the bug.
///
/// Playback stays in the main window. The sheet is for deciding; pressing
/// play there hands the id back so the one web view that owns the session,
/// the native player handoff and cinema dimming is the only thing that ever
/// plays.
enum NetflixTitlePresentation {
    static let channel = "apTitle"

    /// What the page asked the app to do.
    enum Request: Sendable, Equatable {
        case open(String)
        case play(String)

        init?(body: Any) {
            guard let payload = body as? [String: Any],
                  let id = payload["id"] as? String,
                  id.isEmpty == false else { return nil }
            switch payload["kind"] as? String {
            case "open": self = .open(id)
            case "play": self = .play(id)
            default: return nil
            }
        }
    }

    static var browseScript: WKUserScript {
        WKUserScript(
            source: browseSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    static var detailScript: WKUserScript {
        WKUserScript(
            source: detailSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    /// Runs in the browse web view. Listens on `window`, whose capture phase
    /// precedes `document` — Netflix's own bundle loads first, so a document
    /// listener could not be relied on to get there first.
    ///
    /// The target is taken at the press, not the click: instrumentation
    /// showed the card under an unmoving pointer changing identity between
    /// the two, so the press is the only honest statement of what the viewer
    /// was looking at.
    nonisolated static let browseSource: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apTitleBrowse) { return; }
            window.__apTitleBrowse = true;

            var pressedId = null;

            function titleIdAt(x, y) {
                try {
                    var el = document.elementFromPoint(x, y);
                    var link = (el && el.closest) ? el.closest('a[href*="jbv="]') : null;
                    if (!link) { return null; }
                    var m = (link.getAttribute('href') || '').match(/jbv=(\d+)/);
                    return m ? m[1] : null;
                } catch (e) { return null; }
            }

            function onBrowseSurface() {
                var p = location.pathname;
                return p === '/browse' || p.indexOf('/browse/') === 0
                    || p === '/latest' || p.indexOf('/latest/') === 0
                    || p === '/search' || p.indexOf('/search/') === 0;
            }

            /* Only present in debug builds; self-disabling elsewhere. */
            function diag(o) {
                try {
                    var h = window.webkit.messageHandlers.apDiag;
                    if (h) { h.postMessage(o); }
                } catch (e) {}
            }

            function describeAt(x, y) {
                try {
                    var el = document.elementFromPoint(x, y);
                    if (!el) { return 'none'; }
                    var uia = el.getAttribute && el.getAttribute('data-uia');
                    var link = el.closest ? el.closest('a[href]') : null;
                    return (uia || el.tagName) +
                        '/link:' + (link ? (/jbv=/.test(link.getAttribute('href') || '') ? 'jbv' : 'other') : 'none') +
                        '/card:' + (el.closest && el.closest('[data-uia$="-card"]') ? 'y' : 'n') +
                        '/ph:' + (el.closest && el.closest('[data-uia^="carousel-placeholder"]') ? 'y' : 'n');
                } catch (e) { return 'err'; }
            }

            window.addEventListener('pointerdown', function (e) {
                try {
                    pressedId = onBrowseSurface() ? titleIdAt(e.clientX, e.clientY) : null;
                    diag({ phase: 'press', id: pressedId, under: describeAt(e.clientX, e.clientY) });
                } catch (err) { pressedId = null; }
            }, true);

            /* The rotation survived blocking the click, so the pointer pair
               is the only path left into Netflix's tile handling. Nothing is
               preventDefault'ed — the browser still synthesises the click
               this script listens for; Netflix simply never hears the press. */
            function swallowInRow(e) {
                try {
                    if (!onBrowseSurface()) { return; }
                    var t = e.target;
                    if (t && t.nodeType !== 1) { t = t.parentElement; }
                    if (!t || typeof t.closest !== 'function') { return; }
                    if (!t.closest('[data-uia^="carousel-row-section"]')) { return; }
                    e.stopPropagation();
                    if (e.stopImmediatePropagation) { e.stopImmediatePropagation(); }
                } catch (err) {}
            }
            window.addEventListener('pointerdown', swallowInRow, true);
            window.addEventListener('pointerup', swallowInRow, true);
            window.addEventListener('mousedown', swallowInRow, true);
            window.addEventListener('mouseup', swallowInRow, true);

            window.addEventListener('click', function (e) {
                try {
                    var id = pressedId;
                    pressedId = null;
                    if (!id || !onBrowseSurface()) {
                        diag({ phase: 'tapIgnored', id: id, under: describeAt(e.clientX, e.clientY) });
                        return;
                    }
                    /* Netflix must not see this at all — stopImmediate as
                       well, so nothing further down our own chain runs and
                       tries to help.                                     */
                    e.preventDefault();
                    e.stopPropagation();
                    if (e.stopImmediatePropagation) { e.stopImmediatePropagation(); }
                    diag({ phase: 'openTitle', id: id });
                    window.webkit.messageHandlers.apTitle.postMessage({ kind: 'open', id: id });
                } catch (err) { /* fail open: Netflix's modal opens as before */ }
            }, true);
        } catch (e) { /* fail open */ }
    })();
    """#

    /// Runs in the sheet's web view. Playback never happens here, so both the
    /// play buttons and any `/watch/` link are taken and handed back to the
    /// main window. An episode link carries the id that should actually play,
    /// so it wins over the title's own id when present.
    nonisolated static let detailSource: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apTitleDetail) { return; }
            window.__apTitleDetail = true;

            function playableIdFrom(node) {
                try {
                    if (!node || !node.closest) { return null; }
                    var link = node.closest('a[href*="/watch/"]');
                    if (link) {
                        var m = (link.getAttribute('href') || '').match(/\/watch\/(\d+)/);
                        if (m) { return m[1]; }
                    }
                    var button = node.closest('[data-uia="play-video-button"], [data-uia="play-button"]');
                    if (button) {
                        var t = location.pathname.match(/\/title\/(\d+)/);
                        return t ? t[1] : null;
                    }
                } catch (e) { /* fail open */ }
                return null;
            }

            window.addEventListener('click', function (e) {
                try {
                    var id = playableIdFrom(e.target);
                    if (!id) { return; }
                    e.preventDefault();
                    e.stopPropagation();
                    if (e.stopImmediatePropagation) { e.stopImmediatePropagation(); }
                    window.webkit.messageHandlers.apTitle.postMessage({ kind: 'play', id: id });
                } catch (err) { /* fail open */ }
            }, true);
        } catch (e) { /* fail open */ }
    })();
    """#
}

/// Carries `postMessage` payloads from either web view to a Swift closure.
@MainActor
final class NetflixTitleBridge: NSObject, WKScriptMessageHandler {
    private let onRequest: (NetflixTitlePresentation.Request) -> Void

    init(onRequest: @escaping (NetflixTitlePresentation.Request) -> Void) {
        self.onRequest = onRequest
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let request = NetflixTitlePresentation.Request(body: message.body) else { return }
        onRequest(request)
    }
}
