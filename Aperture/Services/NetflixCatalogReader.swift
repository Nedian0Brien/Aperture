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
    nonisolated static let defaultsKey = "netflix.nativeRows"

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
        /// How far in Netflix says this viewer got, 0…1, when it says so at
        /// all. Only its legacy rows carry a progress bar; the carousel that
        /// serves `/browse` marks a card `progress-card` and draws nothing.
        var progress: Double?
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
        /// Search has no rows — Netflix draws one flat grid of results with no
        /// headings — so it is drawn as one rather than as a row of one.
        var isGrid: Bool { id == Self.galleryID }

        static let galleryID = "gallery"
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

    /// What the browse page is showing right now — cheap, no sweep, no
    /// waiting, because this runs on a poll.
    ///
    /// It exists for one thing: **Netflix's profile chooser lives at
    /// `/browse`, the same path as the catalogue.** A read scheduled by the
    /// route lands on it, sweeps a page with no rows for twenty-five seconds
    /// and reports failure — while the viewer needs to see and press the
    /// chooser rather than a spinner. Measured: `location.pathname` is
    /// `/browse` with `[data-uia="profile-choices-page"]` in the page and zero
    /// rows of any kind.
    nonisolated static let browseStateSource: String = #"""
    return (function () {
        'use strict';
        try {
            return JSON.stringify({
                chooser: !!document.querySelector('[data-uia="profile-choices-page"]'),
                rows: document.querySelectorAll('[data-uia^="carousel-row-section"], .lolomoRow').length
                    + document.querySelectorAll('[data-uia="gallery"] a[href*="jbv="]').length
            });
        } catch (e) {
            return JSON.stringify({ chooser: false, rows: 0 });
        }
    })();
    """#

    /// How far into a title Netflix says the viewer got, shared by the first
    /// read and by paging a row so a tile means the same thing whichever
    /// brought it in. Defines `barFraction()` and `tileProgress()`.
    ///
    /// Expects `attr` to already be in scope — both enclosing sources define
    /// it.
    ///
    /// Netflix states the same fraction two ways and draws the bar in two
    /// places, and the app had been reading one of each:
    ///
    /// | | Legacy row | Carousel |
    /// |---|---|---|
    /// | Bar | `.progress > .progress-bar > .progress-completed` | same fill, no `.progress` wrapper |
    /// | Where | inside the card | **outside** it, a sibling subtree |
    /// | Fraction | `style="width: 33%"` | no style attribute — CSS sizes it |
    ///
    /// Measured with both markups open on one account, and they agree: the
    /// legacy row read `width: 33%` where the carousel's fill computed
    /// 61.70px against a 186.97px track. The same title, the same 0.33, from
    /// either side — which is what makes the computed reading trustworthy
    /// rather than merely plausible.
    ///
    /// The carousel's bar being outside the card is why a half-watched title
    /// looked untouched on `/browse`: the tile reader starts at the anchor,
    /// and no `closest` from there reaches it.
    nonisolated static let progressReaderSource: String = #"""
        function barFraction(fill) {
            try {
                if (!fill) { return null; }
                var value;
                var inline = (attr(fill, 'style') || '').match(/width:\s*([\d.]+)%/);
                if (inline) {
                    value = parseFloat(inline[1]) / 100;
                } else {
                    /* No inline width is the carousel, where the fill is sized
                       in CSS. What the browser resolved is then the only
                       statement of the fraction there is. */
                    var track = fill.parentElement;
                    if (!track) { return null; }
                    var done = parseFloat(getComputedStyle(fill).width);
                    var whole = parseFloat(getComputedStyle(track).width);
                    if (isNaN(done) || !(whole > 0)) { return null; }
                    value = done / whole;
                }
                return Math.max(0, Math.min(1, value));
            } catch (e) {}
            return null;
        }

        /* Takes a tile's anchor or its card container and climbs until it
           finds the bar. One walk serves both markups: the legacy card holds
           its own bar and answers at the first step, the carousel's sits a
           step above the anchor.

           **The guard is the whole point.** A subtree holding a second link
           is a subtree holding a second tile, and a bar found there could be
           the neighbour's — which would put someone else's position under
           this artwork, silently and plausibly. Measured on the carousel: the
           anchor is itself the card, and one step up is a wrapper with
           exactly one link and exactly one bar. Five steps is room for
           Netflix to add a wrapper, not licence to wander. */
        function tileProgress(node) {
            try {
                for (var up = 0; up < 5 && node; up++) {
                    if (node.querySelectorAll('a[href]').length > 1) { return null; }
                    var fill = node.querySelector('.progress-completed');
                    if (fill) { return barFraction(fill); }
                    node = node.parentElement;
                }
            } catch (e) {}
            return null;
        }
    """#

    struct BrowseState: Decodable, Sendable {
        let chooser: Bool
        let rows: Int
    }

    static func decodeBrowseState(json: String) -> BrowseState? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(BrowseState.self, from: data)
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
        var LOLOMO_ROW_SEL = '.lolomoRow';
        var LOLOMO_CARD_SEL = '[data-uia="title-card-container"]';
        var GALLERY_CARD_SEL = '[data-uia="gallery"] a[href*="jbv="]';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

        function attr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

    \#(progressReaderSource)

        /* Netflix runs three list markups at once, and the sweep has to be
           able to see all of them or it stops scrolling a page that is still
           producing. Measured 2026-08-01, signed in:

             /browse            7 carousel rows, 77 jbv links, 0 lolomo
             /browse/genre/83   0 carousel, 0 jbv, 7 lolomo rows, 57 cards
             /browse/genre/34399 0 / 0 / 8 / 66
             /browse/my-list    0 / 0 / 5 / 25
             /latest            0 / 0 / rows / cards
             /search            0 carousel, 48 jbv, gallery grid, no rows

           Reading only the first is why the native catalogue covered exactly
           one tab of six. */
        function rowCount() {
            try {
                var rows = document.querySelectorAll(ROW_SEL).length
                    + document.querySelectorAll(LOLOMO_ROW_SEL).length;
                /* The gallery has no rows to count, so the sweep watches its
                   cards instead — it pages them in on scroll like everything
                   else here. */
                if (rows > 0) { return rows; }
                return document.querySelectorAll(GALLERY_CARD_SEL).length;
            } catch (e) { return 0; }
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
                    kind: card ? attr(card, 'data-uia') : null,
                    progress: tileProgress(a)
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

        /* Netflix's legacy `lolomo` row, still serving Series, Films, New &
           Hot and My List. Nothing about it resembles the carousel: the title
           is a real `h2.rowTitle`, the cards are `title-card-container`, and
           the anchor is a `/watch/` link rather than a `jbv=` one.

           The id is the same id either way. Measured: "맥스" is `jbv=80013270`
           on /browse and `video_id: 80013270` here, so a tile read from
           either markup addresses the same title. */
        function lolomoTileID(container, a) {
            try {
                var nodes = container.querySelectorAll('[data-ui-tracking-context]');
                for (var i = 0; i < nodes.length; i++) {
                    var raw = decodeURIComponent(attr(nodes[i], 'data-ui-tracking-context') || '');
                    var m = raw.match(/"video_id":\s*(\d+)/);
                    if (m) { return m[1]; }
                }
                var href = (attr(a, 'href') || '').match(/\/watch\/(\d+)/);
                if (href) { return href[1]; }
            } catch (e) {}
            return '';
        }

        /* Netflix's own card kinds are reported so the Swift side keeps one
           mapping. A 7x10 boxart is its top-10 art — measured 9 of them
           against 57 at 16x9 on one page — and a card with a progress bar is
           something part-watched. */
        function lolomoTileKind(container) {
            try {
                var box = container.querySelector('[class*="boxart-size-"]');
                if (box && String(box.className).indexOf('boxart-size-7x10') >= 0) {
                    return 'ranked-card';
                }
                if (container.querySelector('.progress')) { return 'progress-card'; }
            } catch (e) {}
            return 'standard-card';
        }


        function readLolomoRow(row, index) {
            try {
                var tiles = [];
                var seen = {};
                var cards = row.querySelectorAll(LOLOMO_CARD_SEL);
                for (var i = 0; i < cards.length; i++) {
                    var container = cards[i];
                    var a = container.querySelector('a[href]');
                    if (!a) { continue; }
                    var id = lolomoTileID(container, a);
                    if (!id || seen[id]) { continue; }
                    seen[id] = 1;
                    var img = container.querySelector('img');
                    tiles.push({
                        jbv: id,
                        /* The anchor carries the name; the image alt is empty
                           here exactly as it is on the carousel. */
                        title: attr(a, 'aria-label')
                            || text(container.querySelector('.fallback-text')) || '',
                        artwork: img ? (img.currentSrc || attr(img, 'src') || '') : null,
                        kind: lolomoTileKind(container),
                        progress: tileProgress(container)
                    });
                }
                /* No data-uia anywhere on a lolomo row, so its position is the
                   only handle — which is also what paging one addresses. */
                return {
                    id: 'lolomo-row-' + index,
                    title: text(row.querySelector('h2.rowTitle')),
                    tiles: tiles
                };
            } catch (e) { return null; }
        }

        /* Search is a third markup again: one flat `gallery` grid of
           `standard-card` anchors, no rows and no headings. It is returned as
           a single row so the native side has one shape to draw, and the
           anchors carry `jbv=`, so opening a title from here needs nothing
           new. */
        function readGallery() {
            try {
                var cards = document.querySelectorAll(GALLERY_CARD_SEL);
                if (!cards.length) { return null; }
                var tiles = [];
                var seen = {};
                for (var i = 0; i < cards.length; i++) {
                    var a = cards[i];
                    var m = (attr(a, 'href') || '').match(/jbv=(\d+)/);
                    if (!m || seen[m[1]]) { continue; }
                    seen[m[1]] = 1;
                    var img = a.querySelector('img');
                    tiles.push({
                        jbv: m[1],
                        title: attr(a, 'aria-label') || (img ? attr(img, 'alt') : '') || '',
                        artwork: img ? (img.currentSrc || attr(img, 'src') || '') : null,
                        kind: attr(a, 'data-uia'),
                        /* Netflix draws no bar here, and this is its answer
                           rather than a gap in the read: measured on a search
                           whose results included two part-watched titles,
                           zero `.progress-completed` in the grid and zero on
                           the page. Both carried a bar on /browse. */
                        progress: null
                    });
                }
                if (!tiles.length) { return null; }
                return { id: 'gallery', title: '', tiles: tiles };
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

            /* A page serves one markup, so these are alternatives rather than
               additions — but they are tried in turn rather than chosen by
               path, because which route serves which is Netflix's to change. */
            if (out.rows.length === 0) {
                var lolomo = document.querySelectorAll(LOLOMO_ROW_SEL);
                for (var j = 0; j < lolomo.length; j++) {
                    var lrow = readLolomoRow(lolomo[j], j);
                    if (lrow && lrow.tiles.length && lrow.title) { out.rows.push(lrow); }
                }
            }

            if (out.rows.length === 0) {
                var gallery = readGallery();
                if (gallery) { out.rows.push(gallery); }
            }

            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({ path: location.pathname, rows: [], error: String(e) });
        }
    })();
    """#

    /// One episode of a series, as Netflix's own modal lists it.
    struct Episode: Identifiable, Sendable, Hashable, Codable {
        /// Netflix's id for the episode — the id `/watch/<id>` takes.
        ///
        /// It is not in an href: the row is a `div` with `role="button"` and a
        /// click handler, not a link. The id is in the tracking context
        /// Netflix hangs on the still, url-encoded, as `video_id`. Measured
        /// against 김부장's first episode: series 82682338, episode 82682360.
        let id: String
        /// Netflix's own numbering, which is not always the position — a
        /// season can open at something other than 1.
        let number: String
        let name: String
        /// "44분", "1시간 5분" — already formatted by Netflix.
        let duration: String
        let synopsis: String
        let still: URL?
        /// The one Netflix marks `current`: where its own play button would
        /// resume this viewer.
        let isCurrent: Bool
        /// How far into the episode Netflix says this viewer got, 0...1.
        ///
        /// Nil where Netflix drew no bar at all, which is what it draws for an
        /// episode never started — measured on 김부장, where the part-watched
        /// first episode carried `<progress max="1" value="0.2…">` and
        /// episodes two through ten carried no element at all.
        let progress: Double?
        /// Netflix lists an episode before it airs and marks it unplayable.
        /// Measured on 아파트: its last three cards carried
        /// `titleCardList--container--notplayable disabled`.
        let isPlayable: Bool

        /// What the sheet draws this row as.
        ///
        /// Netflix's own list has no marker for a finished episode — its
        /// stylesheet carries exactly one per-episode state rule,
        /// `.episode-item.current`, and no watched or seen class anywhere. So
        /// "seen" here is its progress bar having run out rather than anything
        /// Netflix says in as many words.
        enum Watched: Sendable, Hashable {
            /// No bar: never started.
            case unstarted
            case inProgress
            case finished
        }

        var watched: Watched {
            guard let progress, progress > 0 else { return .unstarted }
            return progress >= Self.finishedAt ? .finished : .inProgress
        }

        /// Where "watched it" starts. This is the app's line, not Netflix's:
        /// an episode left with the credits running is one the viewer has
        /// seen, and Netflix's bar does not have to reach the edge to mean so.
        static let finishedAt = 0.95
    }

    /// A season, as Netflix's own dropdown lists it.
    struct Season: Identifiable, Sendable, Hashable, Codable {
        /// Position in that dropdown, which is what selecting one sends back.
        /// Netflix ends the menu with a "전체 회차 표시" mode that is not a
        /// season, so the positions are not always contiguous.
        let id: Int
        /// "시즌 1".
        let name: String
        /// "9개 에피소드", unwrapped from Netflix's parentheses.
        let episodeCount: String
    }

    /// A trailer or extra from the modal's "예고편 및 다른 영상".
    ///
    /// Same `titleCard--container` markup as an episode, and like an episode
    /// it carries no link — the id is in the tracking context. It has a name
    /// and a still and nothing else: no synopsis, no metadata.
    struct Trailer: Identifiable, Sendable, Hashable, Codable {
        let id: String
        let name: String
        let still: URL?
    }

    /// One of "함께 시청된 콘텐츠".
    ///
    /// **These have no name.** Measured: the card is artwork, a synopsis, and
    /// a metadata line — year, maturity rating, quality — with no
    /// `titleCard-title_text` anywhere. Netflix draws the row artwork-led and
    /// so does the sheet; the name arrives when one is opened, which is what
    /// the modal reader's own name fallback is for.
    struct RelatedTitle: Identifiable, Sendable, Hashable, Codable {
        let id: String
        let still: URL?
        let synopsis: String
        /// "2026 · 15+ · 리미티드 시리즈", already joined.
        let facts: String
    }

    /// How this viewer rated the title, as Netflix's own button reports it.
    ///
    /// Netflix says so through the icon it draws rather than through any
    /// `aria-pressed` — measured `ThumbsUpMedium` on an unrated title, with
    /// every popover button carrying no pressed state at all.
    enum Rating: String, Sendable, Codable {
        case none
        case down
        case up
        case wayUp

        /// Netflix's icon names for the rated states have not been measured —
        /// doing so means rating something on a real account. `none` is what
        /// an unrecognised icon means, which is also what it looked like.
        init(icon: String?) {
            guard let icon, icon.contains("Fill") else { self = .none; return }
            if icon.contains("Down") { self = .down }
            else if icon.contains("Double") { self = .wayUp }
            else { self = .up }
        }

        /// What `rateSource` presses.
        var buttonName: String? {
            switch self {
            case .none: return nil
            case .down: return "thumbs-down-button"
            case .up: return "thumbs-up-button"
            case .wayUp: return "thumbs-wayup-button"
            }
        }
    }

    /// The episode half of a title's detail. Empty for a film, and for a
    /// series whose modal has not rendered its selector.
    struct EpisodeList: Sendable {
        /// What Netflix's own header reads — "시즌 2", "리미티드 시리즈".
        var label: String
        /// Empty when there is only one season: Netflix draws a plain name
        /// then rather than a dropdown, and there is nothing to choose.
        var seasons: [Season]
        var episodes: [Episode]
        /// Whether Netflix's own expander is still under the list. It renders
        /// ten and keeps the rest behind that button, so this is what the
        /// sheet's "회차 더 보기" is offering — and its absence is Netflix
        /// saying the season is all here, rather than the app deciding so.
        var canExpand: Bool
        /// How long the page took to render an episode selector, and whether
        /// it rendered one. An empty list means a film when `sawSelector` is
        /// false and means the wait was too short when it is true — which is
        /// not a distinction to be making from a screenshot.
        var waitedMs: Int = 0
        var sawSelector: Bool = false
    }

    /// What a title's detail sheet draws. Read out of Netflix's own modal,
    /// which is opened in the page but never shown.
    /// Mirrors what Netflix's own modal shows, in its order: a wide story-art
    /// hero with the title logo and controls over it, then two columns —
    /// facts and synopsis on the left, cast and genres on the right, and for a
    /// series the episode list below them.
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

    /// The episode-reading half of the modal, shared by the first read and by
    /// a season change so both see exactly the same list.
    ///
    /// Defines `apReadEpisodes()`. Expects `sleep` and `text` to already be in
    /// scope — both enclosing sources define them.
    ///
    /// Every hook below was measured against the live page rather than
    /// guessed, which this file has paid for before:
    ///
    /// | What | Hook |
    /// |---|---|
    /// | The section | `[data-uia="episode-selector"]` |
    /// | An episode | `[data-uia="titleCard--container"]` within it |
    /// | Its id | `video_id` in `data-ui-tracking-context` |
    /// | Season, one | `.episodeSelector-season-name` |
    /// | Season, many | `[data-uia="dropdown-toggle"]` + `dropdown-menu-item` |
    /// | The rest of a season | `[data-uia="section-expand"]` |
    ///
    /// Two of those are load-bearing surprises. **The selector has to be
    /// scoped**: "함께 시청된 콘텐츠" uses the same `titleCard--container`, and
    /// reading the modal whole returned 14 cards where the season had 10.
    /// **The season menu is not in the DOM until it is open** — measured at
    /// zero items closed against four open — so listing the seasons means
    /// opening Netflix's dropdown and shutting it again.
    ///
    /// Nothing here presses `section-expand`; it only reports whether it is
    /// there. Netflix renders ten episodes and keeps the rest behind that
    /// button, and reaching them is the viewer's press — the same bargain the
    /// catalogue rows make. Pressing it here instead would mean guessing how
    /// many presses are enough, and a guess that is too low truncates a season
    /// silently, which is the worst way to be wrong about a list.
    nonisolated static let episodeReaderSource: String = #"""
        var EPISODE_SELECTOR = '[data-uia="episode-selector"]';

        /* The seasons, from a menu that only exists while it is open. Netflix
           closes it itself once something is picked, so this puts it back. */
        async function apReadSeasons(section) {
            var seasons = [];
            try {
                var toggle = section.querySelector('[data-uia="dropdown-toggle"]');
                if (!toggle) { return seasons; }
                if (toggle.getAttribute('aria-expanded') !== 'true') {
                    toggle.click();
                    await sleep(400);
                }
                var items = section.querySelectorAll('[data-uia="dropdown-menu-item"]');
                for (var i = 0; i < items.length; i++) {
                    var option = items[i].querySelector('.episodeSelector--option');
                    /* The menu ends with "전체 회차 표시", which is a mode
                       rather than a season and has no option element. Its
                       position still counts, because selecting a season sends
                       back an index into this same list. */
                    if (!option) { continue; }
                    var count = option.querySelector('.episodeSelector--option-label-numEpisodes');
                    var countText = count ? text(count) : '';
                    var name = text(option);
                    if (countText && name.indexOf(countText) >= 0) {
                        name = name.replace(countText, '').trim();
                    }
                    seasons.push({
                        index: i,
                        name: name,
                        episodes: countText.replace(/^[(（]/, '').replace(/[)）]$/, '').trim()
                    });
                }
                if (toggle.getAttribute('aria-expanded') === 'true') {
                    toggle.click();
                    await sleep(200);
                }
            } catch (e) { /* a title with no seasons still has episodes */ }
            return seasons;
        }

        function apEpisodeID(card) {
            try {
                var nodes = card.querySelectorAll('[data-ui-tracking-context]');
                for (var i = 0; i < nodes.length; i++) {
                    var raw = decodeURIComponent(nodes[i].getAttribute('data-ui-tracking-context') || '');
                    var m = raw.match(/"video_id":\s*(\d+)/);
                    if (m) { return m[1]; }
                }
            } catch (e) {}
            return '';
        }

        /* How far into an episode Netflix says the viewer got.

           Its own element, and a plain fraction rather than an inline width —
           measured on a part-watched first episode as
           `<progress class="titleCard-progress" max="1" value="0.2…">`,
           sitting directly inside `.titleCard-imageWrapper`. This is not the
           `.progress-completed` bar the browse rows draw; the episode list
           uses a real `<progress>` and the two share no markup.

           An episode never started has no element at all — measured, one bar
           across ten cards — so a missing bar is an answer rather than a
           failed read. */
        function apEpisodeProgress(card) {
            try {
                var bar = card.querySelector('progress.titleCard-progress');
                if (!bar) { return null; }
                var value = parseFloat(bar.getAttribute('value'));
                if (isNaN(value)) { return null; }
                var max = parseFloat(bar.getAttribute('max'));
                if (isNaN(max) || max <= 0) { max = 1; }
                return Math.max(0, Math.min(1, value / max));
            } catch (e) {}
            return null;
        }

        function apReadEpisodeCards(section) {
            var episodes = [];
            try {
                var cards = section.querySelectorAll('[data-uia="titleCard--container"]');
                for (var i = 0; i < cards.length; i++) {
                    var card = cards[i];
                    /* An episode with no id cannot be played, so it is not
                       worth listing — it would be a row that does nothing. */
                    var id = apEpisodeID(card);
                    if (!id) { continue; }
                    var index = card.querySelector('.titleCard-title_index');
                    var name = card.querySelector('.titleCard-title_text');
                    var duration = card.querySelector('.titleCard-duration');
                    var synopsis = card.querySelector('.titleCard-synopsis');
                    var img = card.querySelector('img');
                    var cls = String(card.className) || '';
                    episodes.push({
                        id: id,
                        number: index ? text(index) : String(i + 1),
                        name: name ? text(name) : (card.getAttribute('aria-label') || ''),
                        duration: duration ? text(duration) : '',
                        synopsis: synopsis ? text(synopsis) : '',
                        still: img ? (img.currentSrc || img.getAttribute('src') || null) : null,
                        current: cls.indexOf('current') >= 0,
                        progress: apEpisodeProgress(card),
                        /* An episode Netflix lists before it airs. Pressing one
                           does nothing, so the row must not offer to play it. */
                        playable: cls.indexOf('notplayable') < 0
                    });
                }
            } catch (e) {}
            return episodes;
        }

        /* Netflix fills the modal in more than one pass, and the episode
           selector does not have to arrive with the synopsis. Reading as soon
           as the synopsis appears is how a series came back with no episodes
           at all — the sheet drew, the list was empty, and nothing said why.

           So the wait is for the selector itself, and it ends early on
           `about-container`: Netflix renders that at the bottom of the modal,
           so a modal that has one and still has no selector is a film. The
           settle is five ticks rather than one because "rendered" and
           "rendered in this order" are different claims. */
        async function apAwaitEpisodeSelector(maxMs) {
            var settled = 0;
            for (var waited = 0; waited < maxMs; waited += 150) {
                var section = document.querySelector(EPISODE_SELECTOR);
                /* A selector with no cards yet is the same as none. */
                if (section && section.querySelector('[data-uia="titleCard--container"]')) {
                    return { section: section, waited: waited };
                }
                if (document.querySelector('[data-uia="about-container"]')) {
                    if (++settled >= 5) { return { section: null, waited: waited }; }
                } else {
                    settled = 0;
                }
                await sleep(150);
            }
            return { section: document.querySelector(EPISODE_SELECTOR), waited: maxMs };
        }

        /* Seasons before episodes: listing them works Netflix's own dropdown,
           and reading the cards last means whatever that did to them is
           already done.

           `withSeasons` is false for the reads that follow one — expanding, or
           changing season. The season list cannot change within a title, and
           re-reading it costs the round trip through Netflix's dropdown for
           nothing. */
        async function apReadEpisodes(withSeasons, maxWaitMs) {
            var read = {
                seasonLabel: '', seasons: [], episodes: [], canExpand: false,
                /* Reported so a series that comes back with no episodes says
                   whether the selector was missing or merely late. */
                episodeWaitMs: 0, sawSelector: false
            };
            try {
                var found = await apAwaitEpisodeSelector(maxWaitMs || 0);
                read.episodeWaitMs = found.waited;
                var section = found.section;
                read.sawSelector = !!section;
                if (!section) { return read; }
                if (withSeasons) { read.seasons = await apReadSeasons(section); }
                var toggle = section.querySelector('[data-uia="dropdown-toggle"]');
                var name = section.querySelector('.episodeSelector-season-name');
                read.seasonLabel = toggle ? text(toggle) : (name ? text(name) : '');
                read.episodes = apReadEpisodeCards(section);
                /* Whether there is more is Netflix's own answer, not a count
                   the app keeps: its expander is either still there or it is
                   not. Measured going away for good on the first press. */
                read.canExpand = !!section.querySelector('[data-uia="section-expand"]');
            } catch (e) {}
            return read;
        }
    """#

    /// Presses Netflix's own "회차 더 보기" once and reads the season back.
    ///
    /// Netflix renders ten episodes and keeps the rest behind that button.
    /// Measured, one press revealed the whole of House's 22-episode first
    /// season and removed the button — but the app does not depend on that.
    /// It presses once, reports whether the button survived, and lets the
    /// viewer press again. Nothing here can truncate a season without saying
    /// so, because "there is more" is Netflix's answer rather than a count of
    /// its own.
    nonisolated static let expandEpisodesSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

    \#(episodeReaderSource)

        try {
            var section = document.querySelector(EPISODE_SELECTOR);
            if (!section) { return JSON.stringify({ ok: false, reason: 'modal is gone' }); }

            var more = section.querySelector('[data-uia="section-expand"]');
            if (!more) { return JSON.stringify({ ok: false, reason: 'nothing left' }); }
            more.click();
            /* One reveal, with margin. Reading sooner catches the list
               mid-render and returns the ten that were already there. */
            await sleep(700);

            var read = await apReadEpisodes(false, 1500);
            read.ok = true;
            return JSON.stringify(read);
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Reads Netflix's detail modal, wherever it is open. Defines
    /// `apReadModal()`.
    ///
    /// Expects `sleep`, `text` and the episode reader to be in scope. Shared
    /// by the two ways the modal gets opened — pressing a tile in the browse
    /// page, and loading `/title/<id>` — so both produce the same sheet from
    /// the same fields.
    nonisolated static let modalReaderSource: String = #"""
        var MODAL = '[data-uia="modal-motion-container-DETAIL_MODAL"]';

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
        function tag(modal, uia) {
            try {
                var el = modal.querySelector('[data-uia="' + uia + '"]');
                if (!el) { return ''; }
                var t = text(el);
                var colon = t.indexOf(':');
                return colon >= 0 ? t.slice(colon + 1).trim() : t;
            } catch (e) { return ''; }
        }

        /* The modal animates in and fills itself progressively; poll for the
           synopsis rather than guessing at a delay. */
        async function apAwaitModal(maxMs) {
            for (var waited = 0; waited < maxMs; waited += 200) {
                var modal = document.querySelector(MODAL);
                if (modal && modal.querySelector('[data-uia="preview-modal-synopsis"]')) {
                    return modal;
                }
                await sleep(200);
            }
            return document.querySelector(MODAL);
        }

        /* Both of these use the same `titleCard--container` as an episode —
           which is exactly why the episode reader has to be scoped to the
           selector, and why it can be reused here. Measured on 김부장: two
           trailers, two related titles, and ten episodes, against fourteen
           cards in the modal as a whole. */
        function apCardID(card) {
            try {
                var nodes = card.querySelectorAll('[data-ui-tracking-context]');
                for (var i = 0; i < nodes.length; i++) {
                    var raw = decodeURIComponent(nodes[i].getAttribute('data-ui-tracking-context') || '');
                    var m = raw.match(/"video_id":\s*(\d+)/);
                    if (m) { return m[1]; }
                }
            } catch (e) {}
            return '';
        }

        function apStill(card) {
            try {
                var img = card.querySelector('img');
                return img ? (img.currentSrc || img.getAttribute('src') || null) : null;
            } catch (e) { return null; }
        }

        function apReadTrailers(modal) {
            var out = [];
            try {
                var cards = modal.querySelectorAll(
                    '[data-uia="trailersAndMore--container"] [data-uia="titleCard--container"]'
                );
                for (var i = 0; i < cards.length; i++) {
                    var id = apCardID(cards[i]);
                    if (!id) { continue; }
                    out.push({
                        id: id,
                        name: text(cards[i].querySelector('.titleCard-title_text')),
                        still: apStill(cards[i])
                    });
                }
            } catch (e) {}
            return out;
        }

        function apReadRelated(modal) {
            var out = [];
            try {
                var cards = modal.querySelectorAll(
                    '[data-uia="titleGroup--container"] [data-uia="titleCard--container"]'
                );
                for (var i = 0; i < cards.length; i++) {
                    var card = cards[i];
                    var id = apCardID(card);
                    if (!id) { continue; }
                    /* No name anywhere on these — the pieces Netflix does
                       give are a year, a maturity rating and a kind. */
                    var parts = [];
                    var bits = card.querySelectorAll('.year, .maturity-number, .duration');
                    for (var j = 0; j < bits.length; j++) {
                        var t = text(bits[j]);
                        if (t && parts.indexOf(t) < 0) { parts.push(t); }
                    }
                    out.push({
                        id: id,
                        still: apStill(card),
                        synopsis: text(card.querySelector('.titleCard-synopsis')),
                        facts: parts.join(' · ')
                    });
                }
            } catch (e) {}
            return out;
        }

        /* Netflix reports a rating through the icon on its own button, not
           through `aria-pressed` — every popover button was measured with
           none. */
        function apReadRatingIcon(modal) {
            try {
                var button = modal.querySelector('[data-uia="thumbs-rate-button"]');
                if (!button) { return null; }
                var svg = button.querySelector('svg');
                return svg ? svg.getAttribute('data-icon') : null;
            } catch (e) { return null; }
        }

        async function apReadModal(maxMs) {
            var modal = await apAwaitModal(maxMs);
            if (!modal) { return { ok: false, reason: 'modal never appeared' }; }

            var syn = modal.querySelector('[data-uia="preview-modal-synopsis"]');
            var supp = modal.querySelector('[data-uia="dp-supplemental-message"]');
            /* The hero's two images are the only pieces here identified by
               class rather than data-uia. Both names are Netflix's own rather
               than hashed, and a miss only costs the sheet its artwork. */
            var art = modal.querySelector('img[class*="storyArt"]');
            var logo = modal.querySelector('img[class*="titleTreatment"]');
            var out = {
                ok: true,
                storyArt: art ? (art.currentSrc || art.getAttribute('src') || null) : null,
                titleLogo: logo ? (logo.currentSrc || logo.getAttribute('src') || null) : null,
                facts: facts(modal),
                supplemental: supp ? text(supp) : '',
                synopsis: syn ? text(syn) : '',
                genres: tag(modal, 'previewModal--tags-genre'),
                cast: tag(modal, 'previewModal--tags-person'),
                /* The name, for a tile that arrived without one. Netflix draws
                   it as artwork everywhere it is prominent, and there is no
                   `h1` in the modal and no `og:title` on the page — measured.
                   The one place it is plain text is the heading over the about
                   section, "<이름> 상세 정보", whose `<strong>` holds the name
                   alone. Three section headers, exactly one `<strong>`. */
                name: text(modal.querySelector('h3.previewModal--section-header strong')),
                hasPlay: !!modal.querySelector('[data-uia="play-button"]'),
                hasMyList: !!modal.querySelector('[data-uia="add-to-my-list"]')
            };
            /* A film has no episode selector and this adds nothing but four
               empty fields. A series' whole reason for a detail sheet is
               below, so it is read here rather than in a second round trip the
               viewer would watch happen. */
            var series = await apReadEpisodes(true, 4000);
            out.seasonLabel = series.seasonLabel;
            out.seasons = series.seasons;
            out.episodes = series.episodes;
            out.canExpand = series.canExpand;
            /* Carried through too. Leaving these behind is how the first
               device log reported "selector absent after 0ms" for a title
               that had just read ten episodes. */
            out.episodeWaitMs = series.episodeWaitMs;
            out.sawSelector = series.sawSelector;
            /* The bottom half of Netflix's own modal, which the sheet used to
               leave out entirely. */
            out.trailers = apReadTrailers(modal);
            out.related = apReadRelated(modal);
            out.ratingIcon = apReadRatingIcon(modal);
            out.canRate = !!modal.querySelector('[data-uia="thumbs-rate-button"]');
            return out;
        }
    """#

    /// Opens Netflix's preview modal in the browse page and reads it, without
    /// ever showing it. The modal stays open so `pressModalPlaySource` can
    /// press its play button; `closeModalSource` dismisses it.
    ///
    /// Pressing a live tile is the only way to open it **in place**, and only
    /// the surfaces whose tiles are `jbv=` links have one to press: `/browse`
    /// and `/search`. Netflix's legacy rows link straight to `/watch/`, and a
    /// tile paged out of its row is gone from the DOM either way. Both
    /// answer `tile gone`, and the caller reads the modal at `/title/<id>`
    /// instead — see `readModalSource`.
    ///
    /// Two in-place alternatives were measured and neither works: `pushState`
    /// plus a synthesised `popstate` moves the URL without Netflix reacting,
    /// and a synthesised hover never mounts the legacy row's own info button.
    nonisolated static let openTitleSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

    \#(episodeReaderSource)

    \#(modalReaderSource)

        try {
            var link = document.querySelector('a[href*="jbv=' + id + '"]');
            if (!link) { return JSON.stringify({ ok: false, reason: 'tile gone' }); }
            link.click();
            return JSON.stringify(await apReadModal(6000));
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Reads the modal on a `/title/<id>` page, which is already showing it.
    ///
    /// **`/title/<id>` renders the same DETAIL_MODAL as the browse page** —
    /// measured on a film and on a series: synopsis, story art, title
    /// treatment, metadata, genres, cast, play, My List, close, and for the
    /// series the whole episode selector with its season dropdown and
    /// expander. So a title that cannot be opened in place is not a title that
    /// has to fall back to a web page; it is one round trip away from exactly
    /// the same sheet.
    ///
    /// Longer than the in-place wait because this one includes the page load.
    nonisolated static let readModalSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

    \#(episodeReaderSource)

    \#(modalReaderSource)

        try {
            return JSON.stringify(await apReadModal(12000));
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Changes the season showing in the still-open modal and reads the
    /// episodes back.
    ///
    /// Netflix's own dropdown does the work — the app picks the entry at the
    /// index its own list came from, so the season that arrives is the one
    /// Netflix believes it is showing. Anything else would mean asking Netflix
    /// for a season by name, and the names are its to change.
    nonisolated static let selectSeasonSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

    \#(episodeReaderSource)

        try {
            var section = document.querySelector(EPISODE_SELECTOR);
            if (!section) { return JSON.stringify({ ok: false, reason: 'modal is gone' }); }

            var toggle = section.querySelector('[data-uia="dropdown-toggle"]');
            if (!toggle) { return JSON.stringify({ ok: false, reason: 'one season only' }); }
            if (toggle.getAttribute('aria-expanded') !== 'true') {
                toggle.click();
                await sleep(400);
            }

            var items = section.querySelectorAll('[data-uia="dropdown-menu-item"]');
            if (index < 0 || index >= items.length) {
                return JSON.stringify({ ok: false, reason: 'season is gone' });
            }
            items[index].click();
            /* Netflix swaps the list in place and closes its own menu. Reading
               sooner catches the season that was on screen before. */
            await sleep(900);

            var read = await apReadEpisodes(false, 1500);
            read.ok = true;
            return JSON.stringify(read);
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Decodes the bottom half of the modal — the part the sheet used to
    /// leave out entirely.
    struct ModalExtras: Sendable {
        var trailers: [Trailer] = []
        var related: [RelatedTitle] = []
        var rating: Rating = .none
        var canRate = false
    }

    static func decodeExtras(json: String) -> ModalExtras? {
        struct RawTrailer: Decodable {
            let id: String
            let name: String
            let still: String?
        }
        struct RawRelated: Decodable {
            let id: String
            let still: String?
            let synopsis: String
            let facts: String
        }
        struct Raw: Decodable {
            let trailers: [RawTrailer]?
            let related: [RawRelated]?
            let ratingIcon: String?
            let canRate: Bool?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }

        return ModalExtras(
            trailers: (raw.trailers ?? []).map {
                Trailer(id: $0.id, name: $0.name, still: $0.still.flatMap(URL.init(string:)))
            },
            related: (raw.related ?? []).map {
                RelatedTitle(
                    id: $0.id,
                    still: $0.still.flatMap(URL.init(string:)),
                    synopsis: $0.synopsis,
                    facts: $0.facts
                )
            },
            rating: Rating(icon: raw.ratingIcon),
            canRate: raw.canRate ?? false
        )
    }

    /// Decodes the episode half of `openTitleSource` and `selectSeasonSource`.
    /// Both return it in the same three fields, so one decoder serves both.
    static func decodeEpisodes(json: String) -> EpisodeList? {
        struct RawSeason: Decodable {
            let index: Int
            let name: String
            let episodes: String
        }
        struct RawEpisode: Decodable {
            let id: String
            let number: String
            let name: String
            let duration: String
            let synopsis: String
            let still: String?
            let current: Bool
            /// Both absent on an episode Netflix drew no bar for, and on the
            /// reads captured before either was being asked for.
            let progress: Double?
            let playable: Bool?
        }
        struct Raw: Decodable {
            /// Absent on the open-title read, which reports its own failure.
            let ok: Bool?
            let seasonLabel: String?
            let seasons: [RawSeason]?
            let episodes: [RawEpisode]?
            let canExpand: Bool?
            /// How long the page took to produce an episode selector, and
            /// whether it produced one at all. Reported so a series that comes
            /// back with no episodes says which of the two it was.
            let episodeWaitMs: Int?
            let sawSelector: Bool?
        }

        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok != false else { return nil }

        return EpisodeList(
            label: raw.seasonLabel ?? "",
            seasons: (raw.seasons ?? []).map {
                Season(id: $0.index, name: $0.name, episodeCount: $0.episodes)
            },
            episodes: (raw.episodes ?? []).map {
                Episode(
                    id: $0.id,
                    number: $0.number,
                    name: $0.name,
                    duration: $0.duration,
                    synopsis: $0.synopsis,
                    still: $0.still.flatMap(URL.init(string:)),
                    isCurrent: $0.current,
                    progress: $0.progress,
                    // Nothing said means playable: every episode read before
                    // Netflix's own `notplayable` was noticed was one.
                    isPlayable: $0.playable ?? true
                )
            },
            canExpand: raw.canExpand ?? false,
            waitedMs: raw.episodeWaitMs ?? 0,
            sawSelector: raw.sawSelector ?? false
        )
    }

    /// Rates the title through Netflix's own popover.
    ///
    /// The trigger opens a popover holding three buttons — measured, with
    /// their own labels: `thumbs-down-button` "맘에 안 들어요",
    /// `thumbs-up-button` "좋아요", `thumbs-wayup-button` "최고예요". None of
    /// them carries a pressed state, and the popover has its own close.
    nonisolated static let rateSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        try {
            var modal = document.querySelector('[data-uia="modal-motion-container-DETAIL_MODAL"]');
            if (!modal) { return false; }
            var trigger = modal.querySelector('[data-uia="thumbs-rate-button"]');
            if (!trigger) { return false; }
            if (trigger.getAttribute('aria-expanded') !== 'true') {
                trigger.click();
                await sleep(400);
            }
            var button = document.querySelector('[data-uia="' + which + '"]');
            if (!button) { return false; }
            button.click();
            await sleep(400);
            /* Netflix closes its own popover on a choice; this is for the
               build where it does not. */
            var close = document.querySelector('[data-uia="thumbs-menu-close"]');
            if (close) { close.click(); }
            return true;
        } catch (e) { return false; }
    })();
    """#

    /// One of Netflix's own genres.
    struct Genre: Identifiable, Sendable, Hashable, Codable {
        /// The number in `/browse/genre/<id>`.
        let id: String
        let name: String
    }

    /// Reads the genre menu Netflix puts on a genre page.
    ///
    /// The app shipped with two genres hardcoded — 83 and 34399 — because
    /// that is what its tabs needed. Netflix has the rest behind a dropdown
    /// in `.subgenres`, and it is **contextual**: measured 21 entries under
    /// 영화 and 19 different ones under 시리즈, so the list belongs to the
    /// route rather than to the app.
    ///
    /// Like the season menu, the entries are not in the DOM until the
    /// dropdown is open — zero on a fresh load with `aria-expanded="false"`.
    /// Unlike the season menu, pressing the label again does *not* close it;
    /// a click on the body does, which is what this uses.
    nonisolated static let readGenresSource: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

        try {
            var box = document.querySelector('.subgenres');
            if (!box) { return JSON.stringify({ current: '', genres: [] }); }

            var label = box.querySelector('.nfDropDown .label');
            var opened = false;
            if (label && label.getAttribute('aria-expanded') !== 'true') {
                label.click();
                opened = true;
                await sleep(600);
            }

            var genres = [];
            var seen = {};
            /* Scoped to the dropdown: the page's own nav also carries
               `/browse/genre/` links for 시리즈 and 영화, and reading the
               document whole returned those twice over. */
            var links = box.querySelectorAll('a[href*="/browse/genre/"]');
            for (var i = 0; i < links.length; i++) {
                var m = (links[i].getAttribute('href') || '').match(/genre\/(\d+)/);
                var name = text(links[i]);
                if (!m || !name || seen[m[1]]) { continue; }
                seen[m[1]] = 1;
                genres.push({ id: m[1], name: name });
            }

            if (opened) {
                /* Netflix closes this on an outside press rather than on the
                   label, which only ever opens it. */
                document.body.dispatchEvent(new MouseEvent('click', { bubbles: true }));
                await sleep(300);
            }

            return JSON.stringify({
                current: text(document.querySelector('.genreTitle')),
                genres: genres
            });
        } catch (e) {
            return JSON.stringify({ current: '', genres: [], error: String(e) });
        }
    })();
    """#

    struct GenreList: Sendable {
        /// What Netflix's own page calls the genre showing — "영화", "시리즈".
        var current: String
        var genres: [Genre]
    }

    static func decodeGenres(json: String) -> GenreList? {
        struct RawGenre: Decodable {
            let id: String
            let name: String
        }
        struct Raw: Decodable {
            let current: String
            let genres: [RawGenre]
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        return GenreList(
            current: raw.current,
            genres: raw.genres.map { Genre(id: $0.id, name: $0.name) }
        )
    }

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

        function attr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

    \#(progressReaderSource)

        /* A carousel row is addressed by its own data-uia. A legacy row has
           none, so its position is the handle — which is what the reader
           named it by. */
        function findRow(id) {
            try {
                if (id.indexOf('lolomo-row-') === 0) {
                    var i = parseInt(id.slice('lolomo-row-'.length), 10);
                    return document.querySelectorAll('.lolomoRow')[i] || null;
                }
                return document.querySelector('[data-uia="' + id + '"]');
            } catch (e) { return null; }
        }

        /* Netflix's two forward controls. The carousel's is a `button`; the
           legacy row's is a `span.handle.handleNext` labelled "콘텐츠 더 보기",
           which this file's own test list had written off as retired markup.
           They settle at different speeds, so which one was found decides how
           long to wait — measured on a legacy row: nothing new at 900ms, five
           new tiles by 2.4s. Reading at the carousel's timing is why paging a
           legacy row reported the row exhausted on the first press. */
        function findForward(section) {
            var carousel = section.querySelector('[data-uia="carousel-right-button"]');
            if (carousel) { return { button: carousel, settle: 900 }; }
            var legacy = section.querySelector('.handleNext');
            if (legacy) { return { button: legacy, settle: 1600 }; }
            return null;
        }

        function tileID(container, a) {
            try {
                var jbv = (attr(a, 'href') || '').match(/jbv=(\d+)/);
                if (jbv) { return jbv[1]; }
                var nodes = container.querySelectorAll('[data-ui-tracking-context]');
                for (var i = 0; i < nodes.length; i++) {
                    var raw = decodeURIComponent(attr(nodes[i], 'data-ui-tracking-context') || '');
                    var m = raw.match(/"video_id":\s*(\d+)/);
                    if (m) { return m[1]; }
                }
                var watch = (attr(a, 'href') || '').match(/\/watch\/(\d+)/);
                if (watch) { return watch[1]; }
            } catch (e) {}
            return '';
        }

        function readTiles(section) {
            var tiles = [];
            var seen = {};
            /* Whichever markup the row is in, a tile is an anchor inside a
               card container. */
            var containers = section.querySelectorAll(
                '[data-uia$="-card"], [data-uia="title-card-container"]'
            );
            for (var i = 0; i < containers.length; i++) {
                var container = containers[i];
                var a = container.matches('a[href]')
                    ? container
                    : container.querySelector('a[href]');
                if (!a) { continue; }
                var id = tileID(container, a);
                /* A recycling window can hold the same title twice while
                   Netflix swaps contents; the row should not. */
                if (!id || seen[id]) { continue; }
                seen[id] = 1;
                var img = container.querySelector('img');
                var box = container.querySelector('[class*="boxart-size-"]');
                var kind = attr(container, 'data-uia');
                if (kind === 'title-card-container') {
                    kind = (box && String(box.className).indexOf('boxart-size-7x10') >= 0)
                        ? 'ranked-card'
                        : (container.querySelector('.progress') ? 'progress-card' : 'standard-card');
                }
                tiles.push({
                    jbv: id,
                    title: attr(a, 'aria-label') || (img ? attr(img, 'alt') : '') || '',
                    artwork: img ? (img.currentSrc || attr(img, 'src') || null) : null,
                    kind: kind,
                    /* From the container rather than the anchor, because on
                       the carousel they are the same node and on the legacy
                       markup the container is the one holding the bar. */
                    progress: tileProgress(container)
                });
            }
            return tiles;
        }

        try {
            var section = findRow(rowId);
            if (!section) { return JSON.stringify({ ok: false, reason: 'row gone' }); }

            var forward = findForward(section);
            /* The search gallery has no pager — the sweep already took it
               whole — so there is nothing here to press. */
            if (!forward) { return JSON.stringify({ ok: false, reason: 'no arrow' }); }
            forward.button.click();
            /* One paging animation, with margin. Reading sooner catches the
               row mid-rotation and returns a mixture of both pages. */
            await sleep(forward.settle);

            return JSON.stringify({ ok: true, tiles: readTiles(section) });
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
            let progress: Double?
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
                progress: tile.progress,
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
            let progress: Double?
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
                        progress: tile.progress,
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
