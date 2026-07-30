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

    /// The hero at the top of the page. Netflix gives it no id — its play and
    /// info controls are `<button>`s, not links — so the app cannot address
    /// its title directly. Instead the native buttons drive Netflix's own,
    /// the same way `navigate` drives its nav links.
    struct Billboard: Sendable, Codable {
        let logo: URL?
        let background: URL?
        let metadata: String
        let synopsis: String
        let hasPlay: Bool
        let hasMoreInfo: Bool

        var isUsable: Bool { background != nil || logo != nil }
    }

    struct Catalogue: Sendable, Codable {
        let path: String
        var billboard: Billboard?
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

        /* The hero. Its own `billboard-title` element contains the metadata
           line and the synopsis both, so the pieces are read individually
           rather than from it. There is no title text anywhere — the name is
           artwork, in `billboard-logo`. */
        function readBillboard() {
            try {
                var bb = document.querySelector('[data-uia="billboard"]');
                if (!bb) { return null; }
                var logo = bb.querySelector('[data-uia="billboard-logo"]');
                var bg = bb.querySelector('[data-uia="billboard-background-media+image"]');
                var syn = bb.querySelector('[data-uia="billboard-synopsis"]');
                var synText = syn ? text(syn) : '';
                /* The metadata line — kind, year, runtime, rating — is not in
                   `billboard-metadata`, which nests the synopsis. It is the
                   remainder of `billboard-title` once the synopsis is taken
                   out. Measured: "영화•애니•2025•2시간 34분•" + the synopsis. */
                var titleEl = bb.querySelector('[data-uia="billboard-title"]');
                var metaText = titleEl ? text(titleEl) : '';
                if (synText && metaText.indexOf(synText) >= 0) {
                    metaText = metaText.replace(synText, '').trim();
                }
                /* Netflix separates the parts with bullets and leaves a
                   trailing one where the synopsis was. */
                metaText = metaText.replace(/[•·]\s*$/, '').trim();
                return {
                    logo: logo ? (logo.currentSrc || attr(logo, 'src') || null) : null,
                    background: bg ? (bg.currentSrc || attr(bg, 'src') || null) : null,
                    metadata: metaText,
                    synopsis: synText,
                    hasPlay: !!bb.querySelector('[data-uia="play-video-button"]'),
                    hasMoreInfo: !!bb.querySelector('[data-uia="billboard-more-info"]')
                };
            } catch (e) { return null; }
        }

        try {
            await waitForFirstRow(6000);
            await sweep(14);
            var out = { path: location.pathname, billboard: readBillboard(), rows: [] };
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

    /// What a title's detail sheet draws. Read out of Netflix's own modal,
    /// which is opened in the page but never shown.
    /// Mirrors what Netflix's own modal shows, in its order: a wide story-art
    /// hero with the title logo and controls over it, then two columns —
    /// facts and synopsis on the left, cast and genres on the right.
    struct TitleDetail: Identifiable, Sendable, Codable {
        let id: String
        let name: String
        /// The modal's wide hero art, falling back to the tile's artwork.
        let storyArt: URL?
        /// Netflix renders the title as artwork rather than text.
        let titleLogo: URL?
        /// Year, kind, quality, maturity rating — whatever Netflix listed,
        /// already joined, because the pieces vary by title.
        let facts: String
        /// "오늘 시리즈 순위 1위" and the like. Often absent.
        let supplemental: String
        let synopsis: String
        let genres: String
        let cast: String
        let hasPlay: Bool
        let hasMyList: Bool
    }

    /// Opens Netflix's preview modal in the page and reads it, without ever
    /// showing it. The modal stays open so `pressModalPlaySource` can press
    /// its play button; `closeModalSource` dismisses it.
    ///
    /// Clicking a live tile is the *only* way to open it. Both alternatives
    /// were measured and neither works: loading `/browse?jbv=<id>` strips the
    /// query and lands on a plain `/browse`, and `pushState` plus a
    /// synthesised `popstate` moves the URL without Netflix reacting. A title
    /// whose tile has been paged out of the row cannot be opened this way, and
    /// the caller falls back to the web sheet.
    nonisolated static let openTitleSource: String = #"""
    return (async function () {
        'use strict';

        var MODAL = '[data-uia="modal-motion-container-DETAIL_MODAL"]';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

        /* Netflix concatenates its metadata with no separators — the raw
           string reads "2026리미티드 시리즈HD15+". Joining the children keeps
           the pieces apart, and which pieces exist varies by title. */
        function facts(modal) {
            try {
                var box = modal.querySelector('[data-uia="videoMetadata--container"]');
                if (!box) { return ''; }
                var parts = [];
                var kids = box.querySelectorAll('*');
                for (var i = 0; i < kids.length && parts.length < 6; i++) {
                    if (kids[i].children.length) { continue; }
                    var t = text(kids[i]);
                    if (t && parts.indexOf(t) < 0) { parts.push(t); }
                }
                return parts.join(' · ');
            } catch (e) { return ''; }
        }

        /* Strips Netflix's own label so the sheet can use its own. */
        function tag(modal, uia, label) {
            try {
                var el = modal.querySelector('[data-uia="' + uia + '"]');
                if (!el) { return ''; }
                var t = text(el);
                var colon = t.indexOf(':');
                return colon >= 0 ? t.slice(colon + 1).trim() : t;
            } catch (e) { return ''; }
        }

        try {
            var link = document.querySelector('a[href*="jbv=' + id + '"]');
            if (!link) { return JSON.stringify({ ok: false, reason: 'tile gone' }); }
            link.click();

            /* The modal animates in and fills itself progressively; poll for
               the synopsis rather than guessing at a delay. */
            var modal = null;
            for (var waited = 0; waited < 6000; waited += 200) {
                modal = document.querySelector(MODAL);
                if (modal && modal.querySelector('[data-uia="preview-modal-synopsis"]')) { break; }
                await sleep(200);
            }
            if (!modal) { return JSON.stringify({ ok: false, reason: 'modal never appeared' }); }

            var syn = modal.querySelector('[data-uia="preview-modal-synopsis"]');
            var supp = modal.querySelector('[data-uia="dp-supplemental-message"]');
            /* The hero's two images are the only pieces here identified by
               class rather than data-uia. Both names are Netflix's own rather
               than hashed, and a miss only costs the sheet its artwork. */
            var art = modal.querySelector('img[class*="storyArt"]');
            var logo = modal.querySelector('img[class*="titleTreatment"]');
            return JSON.stringify({
                ok: true,
                storyArt: art ? (art.currentSrc || art.getAttribute('src') || null) : null,
                titleLogo: logo ? (logo.currentSrc || logo.getAttribute('src') || null) : null,
                facts: facts(modal),
                supplemental: supp ? text(supp) : '',
                synopsis: syn ? text(syn) : '',
                genres: tag(modal, 'previewModal--tags-genre'),
                cast: tag(modal, 'previewModal--tags-person'),
                hasPlay: !!modal.querySelector('[data-uia="play-button"]'),
                hasMyList: !!modal.querySelector('[data-uia="add-to-my-list"]')
            });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Presses play inside the open modal. Netflix then navigates to
    /// `/watch/<id>` itself, which is what the app already handles.
    nonisolated static let pressModalPlaySource: String = #"""
    return (function () {
        'use strict';
        try {
            var modal = document.querySelector('[data-uia="modal-motion-container-DETAIL_MODAL"]');
            if (!modal) { return false; }
            var sel = which === 'play' ? '[data-uia="play-button"]' : '[data-uia="add-to-my-list"]';
            var button = modal.querySelector(sel);
            if (!button) { return false; }
            button.click();
            return true;
        } catch (e) { return false; }
    })();
    """#

    /// Closes the modal through Netflix's own close button, so its router and
    /// the URL agree — the `?jbv=` comes back out on its own.
    nonisolated static let closeModalSource: String = #"""
    return (function () {
        'use strict';
        try {
            var close = document.querySelector('[data-uia="previewModal-closebtn"]');
            if (!close) { return false; }
            close.click();
            return true;
        } catch (e) { return false; }
    })();
    """#

    /// Presses one of the billboard's own controls. Netflix gives the hero no
    /// addressable id, so the native buttons drive its buttons rather than
    /// navigating anywhere themselves.
    nonisolated static let pressBillboardSource: String = #"""
    return (function () {
        'use strict';
        try {
            var sel = which === 'play'
                ? '[data-uia="play-video-button"]'
                : '[data-uia="billboard-more-info"]';
            var bb = document.querySelector('[data-uia="billboard"]');
            var button = bb ? bb.querySelector(sel) : null;
            if (!button) { return false; }
            button.click();
            return true;
        } catch (e) { return false; }
    })();
    """#

    /// Pages a single row forward through Netflix's own arrow and returns the
    /// tiles it holds afterwards.
    ///
    /// A row only ever keeps a recycling window in the DOM — nine to fourteen
    /// tiles regardless of how long it claims to be — so this is the only way
    /// to see past the first screenful. The caller appends whatever is new.
    nonisolated static let extendRowSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        try {
            var section = document.querySelector('[data-uia="' + rowId + '"]');
            if (!section) { return JSON.stringify({ ok: false, reason: 'row gone' }); }

            var forward = section.querySelector('[data-uia="carousel-right-button"]');
            if (!forward) { return JSON.stringify({ ok: false, reason: 'no arrow' }); }
            forward.click();
            /* One paging animation, with margin. Reading sooner catches the
               row mid-rotation and returns a mixture of both pages. */
            await sleep(900);

            var tiles = [];
            var seen = {};
            var cards = section.querySelectorAll('a[href*="jbv="]');
            for (var i = 0; i < cards.length; i++) {
                var a = cards[i];
                var m = (a.getAttribute('href') || '').match(/jbv=(\d+)/);
                if (!m || seen[m[1]]) { continue; }
                seen[m[1]] = 1;
                var card = a.closest('[data-uia$="-card"]') || a.querySelector('[data-uia$="-card"]');
                var img = a.querySelector('img');
                tiles.push({
                    jbv: m[1],
                    title: a.getAttribute('aria-label') || (img ? img.getAttribute('alt') : '') || '',
                    artwork: img ? (img.currentSrc || img.getAttribute('src') || null) : null,
                    kind: card ? card.getAttribute('data-uia') : null
                });
            }
            return JSON.stringify({ ok: true, tiles: tiles });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Decodes the tiles returned by `extendRowSource`.
    static func decodeTiles(json: String, rowID: String) -> [Tile]? {
        struct RawTile: Decodable {
            let jbv: String
            let title: String
            let artwork: String?
            let kind: String?
        }
        struct Result: Decodable {
            let ok: Bool
            let tiles: [RawTile]?
        }
        guard let data = json.data(using: .utf8),
              let result = try? JSONDecoder().decode(Result.self, from: data),
              result.ok, let raw = result.tiles else { return nil }

        return raw.map { tile in
            Tile(
                jbv: tile.jbv,
                title: tile.title,
                artwork: tile.artwork.flatMap(URL.init(string:)),
                kind: CardKind(uia: tile.kind),
                rowScopedID: "\(rowID)/\(tile.jbv)"
            )
        }
    }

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
        struct RawBillboard: Decodable {
            let logo: String?
            let background: String?
            let metadata: String
            let synopsis: String
            let hasPlay: Bool
            let hasMoreInfo: Bool
        }
        struct RawCatalogue: Decodable {
            let path: String
            let billboard: RawBillboard?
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
        let billboard = raw.billboard.map {
            Billboard(
                logo: $0.logo.flatMap(URL.init(string:)),
                background: $0.background.flatMap(URL.init(string:)),
                metadata: $0.metadata,
                synopsis: $0.synopsis,
                hasPlay: $0.hasPlay,
                hasMoreInfo: $0.hasMoreInfo
            )
        }
        return Catalogue(
            path: raw.path,
            billboard: billboard?.isUsable == true ? billboard : nil,
            rows: rows
        )
    }
}
