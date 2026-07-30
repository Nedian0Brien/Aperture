import WebKit

/// Reads the browse catalogue out of the page Netflix has already rendered,
/// so the app can draw the rows itself.
///
/// Netflix's own carousel re-indexes a row between the press and the click
/// (see `NetflixTitlePresentation`), pages one screen at a time for a mouse,
/// and cannot be gaze-scrolled. None of that is fixable from outside its
/// bundle — three attempts are recorded in HANDOFF. Drawing the rows natively
/// removes the carousel from the interaction path entirely: real momentum
/// scrolling, Look to Scroll, and a tap that opens what it is pointed at.
///
/// The boundary is unchanged and this is the important part: no private API,
/// no auth impersonation, no DRM. Every field below is read off the DOM the
/// viewer is already looking at, exactly the way the CSS treatments read it.
/// Playback still goes to `/watch/<id>` in the web view, so Netflix's own
/// client keeps handling the licence.
///
/// Hooks and their provenance are recorded in `requiredHooks`-style detail in
/// HANDOFF; the load-bearing surprise is the row title, which has no
/// `data-uia`, no heading tag and only hashed class names. Its position is the
/// one stable thing: a row section holds exactly two children, a header and
/// the scroller.
enum NetflixCatalogReader {
    /// UserDefaults key for the switch. Registered `true`.
    nonisolated static let defaultsKey = "web.nativeRows"

    enum CardKind: String, Sendable, Codable {
        case standard
        case ranked
        case progress

        init(uia: String?) {
            switch uia {
            case "ranked-card": self = .ranked
            case "progress-card": self = .progress
            default: self = .standard
            }
        }

        /// Ranked cards carry portrait artwork where the others are landscape,
        /// measured at 426×597 against 341×192. One tile size will not do.
        var aspectRatio: Double {
            switch self {
            case .ranked: return 426.0 / 597.0
            case .standard, .progress: return 341.0 / 192.0
            }
        }
    }

    struct Tile: Identifiable, Sendable, Hashable, Codable {
        /// Netflix's title id, from `jbv=` — the same id the title sheet and
        /// `/watch/<id>` take.
        let jbv: String
        let title: String
        let artwork: URL?
        let kind: CardKind
        /// A title can appear in more than one row, so identity has to be
        /// scoped to the row or `ForEach` will collide.
        var rowScopedID: String = ""
        var id: String { rowScopedID.isEmpty ? jbv : rowScopedID }
    }

    struct Row: Identifiable, Sendable, Codable {
        let id: String
        let title: String
        var tiles: [Tile]
        /// Uniform within a row on every page measured, so the row draws one
        /// tile shape rather than deciding per tile.
        var kind: CardKind { tiles.first?.kind ?? .standard }
    }

    struct Catalogue: Sendable, Codable {
        let path: String
        var rows: [Row]

        var isUsable: Bool { rows.contains { $0.tiles.isEmpty == false } }
    }

    /// A `callAsyncJavaScript` function body — an explicit `return`, not a
    /// script's completion value, which `evaluateJavaScript` does not surface.
    ///
    /// The sweep is why this is async. Netflix renders rows lazily: a settled
    /// page held 7 rows where the same account showed 23 once scrolled. So the
    /// page is stepped down a viewport at a time until it stops producing new
    /// rows, then put back where it was. That is invisible to the viewer
    /// because the web view sits behind the native UI while this runs.
    nonisolated static let source: String = #"""
    return (async function () {
        'use strict';

        var ROW_SEL = '[data-uia^="carousel-row-section"]';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

        function attr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

        function rowCount() {
            try { return document.querySelectorAll(ROW_SEL).length; } catch (e) { return 0; }
        }

        /* A read can arrive before Netflix has rendered anything at all, and
           sweeping an empty page just scrolls past nothing. Wait for the
           first row before deciding the page is worth sweeping. */
        async function waitForFirstRow(maxMs) {
            var waited = 0;
            while (waited < maxMs) {
                if (rowCount() > 0) { return true; }
                await sleep(250);
                waited += 250;
            }
            return rowCount() > 0;
        }

        /* Step down the page until it stops yielding new rows. Two quiet
           rounds rather than one: Netflix's lazy render lags the scroll, so a
           single no-change round is normal mid-page and stopping there loses
           everything below it. Bounded, because a page that always claims
           more would otherwise spin here. */
        async function sweep(maxSteps) {
            var startY = window.scrollY;
            var seen = rowCount();
            var quiet = 0;
            try {
                for (var i = 0; i < maxSteps; i++) {
                    window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                    await sleep(500);
                    var now = rowCount();
                    if (now > seen) {
                        seen = now;
                        quiet = 0;
                    } else if (++quiet >= 2) {
                        break;
                    }
                }
            } catch (e) { /* fail open — whatever rendered so far still counts */ }
            try {
                window.scrollTo(0, startY);
                await sleep(150);
            } catch (e) {}
            return seen;
        }

        /* No data-uia, no heading, hashed classes. A row section holds two
           children — a header and the scroller — so the title is the one that
           is not the scroller. Confirmed on every row measured; the fallbacks
           have never been needed and exist for a page that differs. */
        function rowTitle(section) {
            try {
                for (var i = 0; i < section.children.length; i++) {
                    var c = section.children[i];
                    if (attr(c, 'data-uia') === 'carousel-scroller') { continue; }
                    var t = text(c);
                    if (t) { return t; }
                }
                var aria = attr(section, 'aria-label');
                if (aria) { return aria; }
                var h = section.querySelector('h1, h2, h3, h4');
                if (h) { return text(h); }
            } catch (e) {}
            return '';
        }

        function readTile(a) {
            try {
                var m = (attr(a, 'href') || '').match(/jbv=(\d+)/);
                if (!m) { return null; }
                var card = a.closest('[data-uia$="-card"]') || a.querySelector('[data-uia$="-card"]');
                var img = a.querySelector('img');
                /* The title is on the anchor. The image alt is empty on every
                   tile measured, which is where you would look first. */
                var title = attr(a, 'aria-label') || (img ? attr(img, 'alt') : '') || '';
                /* currentSrc is what WebKit resolved; there is no srcset on
                   these, so it equals src, but prefer the resolved one. */
                var art = img ? (img.currentSrc || attr(img, 'src') || '') : '';
                return {
                    jbv: m[1],
                    title: title,
                    artwork: art || null,
                    kind: card ? attr(card, 'data-uia') : null
                };
            } catch (e) { return null; }
        }

        function readRow(section) {
            try {
                var tiles = [];
                var cards = section.querySelectorAll('a[href*="jbv="]');
                var seen = {};
                for (var i = 0; i < cards.length; i++) {
                    var t = readTile(cards[i]);
                    /* A recycling window can hold the same title twice while
                       Netflix swaps contents; the row should not. */
                    if (!t || seen[t.jbv]) { continue; }
                    seen[t.jbv] = 1;
                    tiles.push(t);
                }
                return { id: attr(section, 'data-uia') || '', title: rowTitle(section), tiles: tiles };
            } catch (e) { return null; }
        }

        try {
            await waitForFirstRow(6000);
            await sweep(14);
            var out = { path: location.pathname, rows: [] };
            var sections = document.querySelectorAll(ROW_SEL);
            for (var i = 0; i < sections.length; i++) {
                var row = readRow(sections[i]);
                /* A row with no title or no tiles is one Netflix has not
                   hydrated. Dropping it is better than drawing a blank. */
                if (row && row.tiles.length && row.title) { out.rows.push(row); }
            }
            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({ path: location.pathname, rows: [], error: String(e) });
        }
    })();
    """#

    /// Decodes what the page returned. The JS reports `kind` as Netflix's raw
    /// `data-uia`, so the mapping to `CardKind` lives here rather than in the
    /// page, and an unknown card kind degrades to `.standard` instead of
    /// failing the whole decode.
    static func decode(json: String) -> Catalogue? {
        struct RawTile: Decodable {
            let jbv: String
            let title: String
            let artwork: String?
            let kind: String?
        }
        struct RawRow: Decodable {
            let id: String
            let title: String
            let tiles: [RawTile]
        }
        struct RawCatalogue: Decodable {
            let path: String
            let rows: [RawRow]
        }

        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(RawCatalogue.self, from: data) else {
            return nil
        }

        let rows = raw.rows.map { row in
            Row(
                id: row.id,
                title: row.title,
                tiles: row.tiles.map { tile in
                    Tile(
                        jbv: tile.jbv,
                        title: tile.title,
                        artwork: tile.artwork.flatMap(URL.init(string:)),
                        kind: CardKind(uia: tile.kind),
                        rowScopedID: "\(row.id)/\(tile.jbv)"
                    )
                }
            )
        }
        return Catalogue(path: raw.path, rows: rows)
    }
}
