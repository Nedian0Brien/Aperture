#if DEBUG
import Foundation
import WebKit

/// A one-shot survey of what a browse page actually holds, dumped as JSON.
///
/// This is the viability probe for native rows. Before any SwiftUI gets
/// built, the question is whether the DOM Netflix has already rendered
/// carries enough to draw a row natively: a row title, a stable id per tile,
/// and an artwork URL that will survive being handed to `AsyncImage`. The
/// answer decides whether the native browse UI is worth starting at all, and
/// it is cheaper to read it out of a real signed-in page than to guess.
///
/// It surveys rather than assumes. Row titles have no known hook yet, so
/// every plausible candidate inside a row section is reported — heading tags,
/// `data-uia` attributes, `aria-label` — and the dump is what names the hook.
/// Same for artwork: both the authored `src` and the `currentSrc` WebKit
/// actually resolved are recorded, because a `srcset` that picks by viewport
/// is a different proposition for a native image loader.
///
/// Boundary is unchanged: this reads the page the viewer is already looking
/// at, the same way the treatments do. No private API, no auth, no DRM.
///
/// Driven from Swift on demand (Settings ▸ Troubleshooting ▸ Dump Catalog)
/// rather than on a timer, because a survey wants a page someone has actually
/// navigated to and let settle. The result comes back as the value of
/// `evaluateJavaScript`, so there is no message channel to register.
enum NetflixCatalogHarvest {
    /// Where `NetflixWebSession.dumpCatalog()` writes the survey. Pull it with
    ///
    /// ```
    /// xcrun devicectl device copy from --device <DEVICE> \
    ///   --domain-type appDataContainer --domain-identifier com.nedian.aperture \
    ///   --source Documents --destination ./docs
    /// ```
    static let fileName = "apharvest.json"

    /// A **function body** for `callAsyncJavaScript`, not a script for
    /// `evaluateJavaScript`. The difference cost a device round trip:
    /// `evaluateJavaScript` handed back `()` — undefined — because it does not
    /// surface a script's completion value here, so the IIFE's return went
    /// nowhere. `callAsyncJavaScript` treats the source as a function body,
    /// where an explicit `return` is the documented way to get a value out.
    ///
    /// Runs in `.defaultClient`, which sees the same DOM Netflix mutates.
    nonisolated static let source: String = #"""
    return (function () {
        'use strict';

        function text(el) {
            try { return (el.textContent || '').trim().slice(0, 120); }
            catch (e) { return null; }
        }

        function attr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

        /* The row title has no data-uia and its class names are hashed, but
           its position is stable: a row section holds exactly two children,
           a header div and the scroller. Read the one that is not the
           scroller. Measured against a signed-in /browse: 23 of 23 rows.
           The aria-label and heading lookups below never matched there and
           are kept only as fallbacks for a locale or page that differs. */
        function rowTitle(section) {
            try {
                for (var i = 0; i < section.children.length; i++) {
                    var c = section.children[i];
                    if (attr(c, 'data-uia') === 'carousel-scroller') { continue; }
                    var t = text(c);
                    if (t) { return { text: t, via: 'headerChild' }; }
                }
                var aria = attr(section, 'aria-label');
                if (aria) { return { text: aria, via: 'ariaLabel' }; }
                var h = section.querySelector('h1, h2, h3, h4');
                if (h && text(h)) { return { text: text(h), via: 'heading' }; }
            } catch (e) {}
            return { text: null, via: null };
        }

        function surveyTile(a, slot) {
            var out = { slot: slot };
            try {
                var m = (attr(a, 'href') || '').match(/jbv=(\d+)/);
                out.jbv = m ? m[1] : null;
                out.href = (attr(a, 'href') || '').slice(0, 120);
                /* The title lives here, not in the image: alt is empty on
                   every tile measured. */
                out.ariaLabel = attr(a, 'aria-label');

                /* Which card variant this is — standard, ranked (top 10) and
                   progress (continue watching) lay out differently, so a
                   native row has to know which it is drawing. */
                var card = a.closest('[data-uia$="-card"]') ||
                           a.querySelector('[data-uia$="-card"]');
                out.cardUia = card ? attr(card, 'data-uia') : null;

                var box = a.getBoundingClientRect();
                out.w = Math.round(box.width);
                out.h = Math.round(box.height);

                var img = a.querySelector('img');
                if (img) {
                    /* src is what Netflix authored; currentSrc is what WebKit
                       actually resolved out of any srcset. A native loader
                       gets handed one URL, so it matters which. */
                    out.imgSrc = (attr(img, 'src') || '').slice(0, 200) || null;
                    out.imgCurrentSrc = (img.currentSrc || '').slice(0, 200) || null;
                    out.imgSrcsetCount = (attr(img, 'srcset') || '').split(',').filter(Boolean).length;
                    out.imgAlt = attr(img, 'alt');
                    out.imgNatural = img.naturalWidth + 'x' + img.naturalHeight;
                } else {
                    /* No <img> means the artwork is a CSS background, which a
                       native row cannot read the same way. Worth knowing. */
                    out.imgSrc = null;
                    var bg = '';
                    try { bg = getComputedStyle(a).backgroundImage; } catch (e) {}
                    out.bgImage = (bg && bg !== 'none') ? bg.slice(0, 200) : null;
                }
            } catch (e) {
                out.error = String(e);
            }
            return out;
        }

        function surveyRow(section, index) {
            var row = { index: index };
            try {
                row.uia = attr(section, 'data-uia');

                var title = rowTitle(section);
                row.title = title.text;
                /* Which rule produced it, so a drift away from the structural
                   hook shows up in the dump rather than as a blank row. */
                row.titleVia = title.via;
                row.childCount = section.children.length;

                var scroller = section.querySelector('[data-uia="carousel-scroller"]');
                row.hasScroller = scroller ? 1 : 0;

                /* Placeholders are tiles Netflix has not hydrated yet; they
                   carry no jbv link, so a harvest has to expect holes. */
                row.placeholders = section.querySelectorAll('[data-uia^="carousel-placeholder"]').length;

                var cards = section.querySelectorAll('a[href*="jbv="]');
                row.tileCount = cards.length;

                /* The recycling window: how many children the track holds
                   regardless of how long the row claims to be. */
                var track = null;
                try {
                    var port = scroller ? scroller.querySelector('div') : null;
                    track = port ? port.firstElementChild : null;
                } catch (e) {}
                row.trackChildren = track ? track.children.length : null;

                row.tiles = [];
                for (var c = 0; c < cards.length; c++) {
                    row.tiles.push(surveyTile(cards[c], c));
                }
            } catch (e) {
                row.error = String(e);
            }
            return row;
        }

        try {
            var out = {
                path: location.pathname,
                search: location.search.slice(0, 80),
                docTitle: (document.title || '').slice(0, 80),
                viewport: window.innerWidth + 'x' + window.innerHeight,
                hasMainView: document.querySelector('.mainView') ? 1 : 0,
                hasNav: document.querySelector('nav[data-uia="navigation"]') ? 1 : 0,
                /* The container the rows sit in, and therefore the hook a
                   native browse UI would read ordering from. */
                hasSectionsContainer: document.querySelector('[data-uia="browse-page-sections"]') ? 1 : 0,
                rows: []
            };

            var sections = document.querySelectorAll('[data-uia^="carousel-row-section"]');
            out.rowCount = sections.length;
            for (var i = 0; i < sections.length; i++) {
                out.rows.push(surveyRow(sections[i], i));
            }

            /* Totals, so the summary does not have to re-derive them and a
               glance at the head of the file answers "is this viable". */
            var tiles = 0, withId = 0, withArt = 0, withName = 0;
            for (var r = 0; r < out.rows.length; r++) {
                var ts = out.rows[r].tiles || [];
                for (var t = 0; t < ts.length; t++) {
                    tiles++;
                    if (ts[t].jbv) { withId++; }
                    if (ts[t].imgCurrentSrc || ts[t].imgSrc || ts[t].bgImage) { withArt++; }
                    if (ts[t].ariaLabel || ts[t].imgAlt) { withName++; }
                }
            }
            out.totals = {
                tiles: tiles,
                withId: withId,
                withArtwork: withArt,
                withName: withName,
                titledRows: out.rows.filter(function (r) { return !!r.title; }).length
            };

            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({ error: String(e), path: location.pathname });
        }
    })();
    """#

    /// What the caller shows without opening the file.
    struct Summary: Sendable {
        let rows: Int
        let tiles: Int
        let withID: Int
        let withArtwork: Int
        let withName: Int
        let titledRows: Int
        let path: String
        let fileURL: URL?

        /// Deliberately blunt: the probe exists to answer one question, and
        /// the answer should not need interpreting.
        var verdict: String {
            guard rows > 0 else {
                return "No rows found. Run this on a signed-in browse page."
            }
            guard tiles > 0 else { return "\(rows) rows, but no tiles carried a jbv link." }
            if withID == tiles, withArtwork == tiles, withName == tiles, titledRows == rows {
                return "Viable: every row has a title and every tile an id, artwork and a name."
            }
            return "Partial: \(titledRows)/\(rows) row titles, \(withID)/\(tiles) ids, "
                + "\(withArtwork)/\(tiles) artwork, \(withName)/\(tiles) names."
        }
    }

    /// Parses only the totals — the detail stays in the file, which is where
    /// a survey belongs.
    static func summarize(json: String, fileURL: URL?) -> Summary? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let totals = root["totals"] as? [String: Any] ?? [:]
        return Summary(
            rows: root["rowCount"] as? Int ?? 0,
            tiles: totals["tiles"] as? Int ?? 0,
            withID: totals["withId"] as? Int ?? 0,
            withArtwork: totals["withArtwork"] as? Int ?? 0,
            withName: totals["withName"] as? Int ?? 0,
            titledRows: totals["titledRows"] as? Int ?? 0,
            path: root["path"] as? String ?? "?",
            fileURL: fileURL
        )
    }
}
#endif
