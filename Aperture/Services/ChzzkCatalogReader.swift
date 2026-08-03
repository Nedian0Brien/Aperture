import Foundation

/// Reads chzzk.naver.com's grids out of the rendered page so the app can draw
/// them itself.
///
/// ## Everything here was run against the live page
///
/// Measured 2026-08-02 by rendering the site in a WKWebView and executing this
/// exact source. Counts quoted below are what came back.
///
/// ## The rule that shapes all of it: no class names
///
/// Every class the site emits is a CSS-module hash — `_item_17fea_113`,
/// `_thumbnail_qe8rh_2`, `_title_qe8rh_91`. They are regenerated on each of the
/// site's builds. A reader written against them would pass review, ship, and go
/// silently blank. So this reads by:
///
/// * `href` shape — `/live/<id>`, `/video/<id>`, `/clips/<id>`, and a bare
///   32-hex path for a channel
/// * `.blind`, Naver's global screen-reader class, which is **not** hashed
/// * the stable ids `#layout-body`, `#sidebar`, `#header`
/// * `data-nlog-area`, the site's own tracking attribute, for the hero
///
/// ## Three card shapes, not one
///
/// The same trap Netflix set with three list markups across six tabs.
///
/// 1. **Grid card** (`/lives`, `/`, `/following`). Two anchors point at the same
///    stream: the thumbnail one holds an `<img>`, the LIVE badge and the viewer
///    count; the *other* one holds the title. Reading "first anchor with text"
///    returned `86,034명` as every title — the count, not the name.
/// 2. **Clip card** (`/clips`). One anchor for the whole card, no `<img>` at
///    all: **the thumbnail is a CSS `background-image`**, exactly like Netflix's
///    profile avatar, which this repo has been caught by before. Title is a
///    `<strong>`, the channel is plain text with no link, and the count is a
///    play count (`재생 수`) rather than viewers.
/// 3. **Hero** (`/`). A carousel of four autoplaying previews that is not a list
///    at all, so list-based grouping misses it entirely. Its only stable handle
///    is `data-nlog-area="chzzk_main_top_live"`.
///
/// ## Grouping
///
/// Sections come from the `<ul>` that holds the cards — every grid and carousel
/// on the site is one — plus the hero. **Scoped to `#layout-body` with
/// `#sidebar` excluded**: the sidebar carries its own `/live/` anchors
/// (팔로잉 채널, 파트너 스트리머), and a naive "container with the most stream
/// links" search finds the sidebar rather than the grid. That is not
/// hypothetical; it is what the first version of this did.
///
/// ## Fail open
///
/// Reads nothing, changes nothing, patches no site JS. A shape that stops
/// matching yields fewer tiles or an unusable catalogue, and the surface falls
/// back to showing the page — never a half-drawn grid.
enum ChzzkCatalogReader {
    /// UserDefaults key for the kill switch, registered `true` at session init.
    nonisolated static let defaultsKey = "chzzk.nativeGrid"

    enum TileKind: String, Sendable, Codable {
        case live
        case video
        case clip
        /// A category, not a stream. `/category` serves 42 of these and no
        /// streams at all, so the grid needs a fourth shape rather than a
        /// fourth route pointed at the stream reader.
        case category

        /// Clips are portrait — measured `o720x1280` in their thumbnail URL.
        /// Everything else is 16:9.
        var aspectRatio: Double {
            switch self {
            case .live, .video:
                16.0 / 9.0
            case .clip:
                9.0 / 16.0
            // Measured: category art is served from a 600×800 source.
            case .category:
                3.0 / 4.0
            }
        }
    }

    struct Tile: Identifiable, Sendable, Hashable, Codable {
        /// The site-relative path this tile opens — `/live/<id>` and friends.
        let href: String
        let title: String
        let artwork: URL?
        let channel: String
        /// A bare 32-hex channel path, or empty on clip cards, which name the
        /// channel without linking it.
        let channelHref: String
        let avatar: URL?
        let category: String
        let categoryHref: String
        /// Korean-formatted and unit-bearing as the site writes it — `53,043명`
        /// for a live audience, a bare count for a clip's plays. Kept as text
        /// rather than parsed to a number: the unit is part of the meaning, and
        /// a number would have to be re-formatted back into Korean to display.
        let viewers: String
        let kind: TileKind
        let isLive: Bool
        let isVerified: Bool
        let tags: [String]

        /// The same stream appears in more than one section on the home page, so
        /// the href alone is not unique within a catalogue.
        var scopedID: String = ""
        var id: String { scopedID.isEmpty ? href : scopedID }
    }

    struct Section: Identifiable, Sendable, Codable {
        let id: String
        let title: String
        var tiles: [Tile]
    }

    struct Catalogue: Sendable, Codable {
        let path: String
        var sections: [Section]

        var isUsable: Bool { sections.contains { $0.tiles.isEmpty == false } }
        var tileCount: Int { sections.reduce(0) { $0 + $1.tiles.count } }

        /// Folds a later read of the same page into this one.
        ///
        /// `/clips` and `/category` grow as the page is scrolled, and each read
        /// returns **everything currently in the DOM** — the tiles already shown
        /// as well as the new ones. Replacing the catalogue outright would work
        /// for the tiles but not for the viewer: every row would get a fresh
        /// identity, and a grid that renumbers itself under a scroll jumps.
        ///
        /// So new tiles are appended and existing ones are left exactly as they
        /// were, matched on `href`. Matching on `id` would not do: that carries
        /// the tile's index within its section, and a live list reorders itself
        /// by audience between reads — the same stream would come back as a new
        /// tile and be appended twice.
        func merging(_ later: Catalogue) -> Catalogue {
            var merged = self
            for incoming in later.sections {
                guard let at = merged.sections.firstIndex(where: { $0.id == incoming.id }) else {
                    merged.sections.append(incoming)
                    continue
                }
                let known = Set(merged.sections[at].tiles.map(\.href))
                merged.sections[at].tiles += incoming.tiles.filter { known.contains($0.href) == false }
            }
            return merged
        }
    }

    /// Returns the catalogue as JSON, or `{"ok":false}` if anything throws.
    static let source = """
    (() => {
      try {
        var HEX32 = /^\\/[0-9a-f]{32}$/;
        var WATCH = /^\\/(live|video|clips)\\/[^/?#]+/;

        // Naver's .blind spans are screen-reader text ("라이브 엔드로 이동") and
        // they sit *inside* the anchors whose visible text is the title. Every
        // read subtracts them or every title ends in a navigation instruction.
        function visibleText(el) {
          if (!el) return '';
          var clone = el.cloneNode(true);
          var blind = clone.querySelectorAll('.blind');
          for (var i = 0; i < blind.length; i++) blind[i].remove();
          return (clone.textContent || '').replace(/\\s+/g, ' ').trim();
        }
        function attr(el, n) { return (el && el.getAttribute) ? (el.getAttribute(n) || '') : ''; }
        function blinds(el) {
          return [].slice.call(el.querySelectorAll('.blind')).map(function (b) {
            return (b.textContent || '').trim();
          });
        }
        // The name anchor wraps a container that also holds the verified mark
        // and a hover badge, so its whole text reads
        // "울프인증 마크2025 치지직컵 우승:도개걸운모". The name is the first leaf.
        function firstLeafText(root) {
          if (!root) return '';
          var all = root.querySelectorAll('*');
          for (var i = 0; i < all.length; i++) {
            var el = all[i];
            if (el.children.length) continue;
            if (el.classList && el.classList.contains('blind')) continue;
            var t = (el.textContent || '').replace(/\\s+/g, ' ').trim();
            if (t) return t;
          }
          return visibleText(root);
        }
        // Clip thumbnails are CSS backgrounds, not <img>. Netflix's profile
        // avatar was the same and cost this repo a device round trip.
        function backgroundURL(root) {
          if (!root) return '';
          var nodes = [root].concat([].slice.call(root.querySelectorAll('[style]')));
          for (var i = 0; i < nodes.length; i++) {
            var style = attr(nodes[i], 'style');
            var m = style.match(/background-image:\\s*url\\((['"]?)([^'")]+)\\1\\)/);
            if (m) return m[2];
          }
          return '';
        }
        function countLike(root, pattern) {
          if (!root) return '';
          var els = root.querySelectorAll('span, em, strong');
          for (var i = 0; i < els.length; i++) {
            var t = visibleText(els[i]);
            if (pattern.test(t)) return t;
          }
          return '';
        }

        function readCard(card) {
          var anchors = [].slice.call(card.querySelectorAll('a[href]'));
          var watch = anchors.filter(function (a) { return WATCH.test(attr(a, 'href')); });
          if (!watch.length) return null;
          var href = attr(watch[0], 'href');
          var kind = href.indexOf('/live/') === 0 ? 'live'
                   : (href.indexOf('/video/') === 0 ? 'video' : 'clip');

          // Grid card: two anchors point at the same stream. One is the
          // thumbnail — its visible text is the LIVE badge and the viewer count
          // — and the other holds the title.
          //
          // **Told apart by their text, not by which one holds the `<img>`.**
          // The image is loaded asynchronously, so on an early read *neither*
          // anchor has one yet, and an image-based rule then picks the thumbnail
          // as the title: every tile in the grid came back titled "39명". The
          // catalogue is read once and kept, so a single early read poisoned the
          // whole surface. Badge-and-count text is recognisable on its own.
          function isBadgeOnly(text) {
            var rest = text.replace(/LIVE/gi, '').replace(/[\\d,]+명/g, '').trim();
            return rest.length === 0;
          }
          var thumbAnchor = watch.filter(function (a) {
            return a.querySelector('img') || isBadgeOnly(visibleText(a));
          })[0] || null;
          var titleAnchor = watch.filter(function (a) {
            var text = visibleText(a);
            return text.length > 0 && !isBadgeOnly(text);
          })[0] || null;

          var title = '';
          var artwork = '';
          if (thumbAnchor) {
            artwork = attr(thumbAnchor.querySelector('img'), 'src');
          }
          if (kind === 'clip' || !thumbAnchor) {
            // Clip: <strong> is the title, and the picture is a background.
            var strong = card.querySelector('strong');
            title = strong ? visibleText(strong) : '';
            if (!artwork) artwork = backgroundURL(card);
          }
          if (!title && titleAnchor) title = visibleText(titleAnchor);

          var channelAnchor = anchors.filter(function (a) { return HEX32.test(attr(a, 'href')); })[0] || null;
          var nameAnchor = anchors.filter(function (a) {
            return HEX32.test(attr(a, 'href')) && visibleText(a).length > 0;
          })[0] || null;
          var avatarAnchor = (channelAnchor && channelAnchor.querySelector('img')) ? channelAnchor : null;

          var channel = firstLeafText(nameAnchor);
          if (!channel && kind === 'clip') {
            // Clips name the channel in plain text beside the title. The play
            // count sits in a sibling span that carries a .blind label, which
            // is what tells them apart.
            var spans = [].slice.call(card.querySelectorAll('span'));
            for (var i = 0; i < spans.length; i++) {
              var s = spans[i];
              if (s.classList.contains('blind')) continue;
              if (s.querySelector('.blind')) continue;
              var t = visibleText(s);
              if (t && !/^[\\d,]+$/.test(t)) { channel = t; break; }
            }
          }

          var categoryAnchor = card.querySelector('a[href^="/category/"]');
          var tags = [].slice.call(card.querySelectorAll('a[href^="/lives?tags="]'))
            .map(visibleText).filter(Boolean);
          var marks = blinds(card);

          // Live audiences are "53,043명"; a clip reports plays as a bare number
          // behind a "재생 수" label.
          var viewers = countLike(thumbAnchor || card, /^[\\d,]+명$/);
          if (!viewers && kind === 'clip') viewers = countLike(card, /^[\\d,]+$/);

          return {
            href: href,
            kind: kind,
            title: title,
            artwork: artwork,
            channel: channel,
            channelHref: channelAnchor ? attr(channelAnchor, 'href') : '',
            avatar: avatarAnchor ? attr(avatarAnchor.querySelector('img'), 'src') : '',
            category: categoryAnchor ? visibleText(categoryAnchor) : '',
            categoryHref: categoryAnchor ? attr(categoryAnchor, 'href') : '',
            viewers: viewers,
            isLive: marks.indexOf('LIVE') !== -1,
            isVerified: marks.indexOf('인증 마크') !== -1,
            tags: tags
          };
        }

        // A category card is not a stream card and shares none of its parts:
        // one anchor to `/category/<group>/<name>/lives`, a real <img>, a
        // viewer total behind a "시청자 수" label, and a live count. Measured on
        // /category, which redirects to /category/ALL and serves 42 of them and
        // no streams at all.
        function readCategoryCard(card) {
          var link = card.querySelector('a[href^="/category/"]');
          if (!link) { return null; }
          var img = card.querySelector('img');
          var text = visibleText(card);
          // "2.5만명드롭스오버워치라이브 125개" — the counts are the only parts
          // with a shape, so they are pulled out and the remainder is the name.
          var viewers = (text.match(/[\\d.,]+[만천]?명/) || [''])[0];
          var lives = (text.match(/라이브\\s*[\\d,]+개/) || [''])[0];
          var name = text.replace(viewers, '').replace(lives, '').replace('드롭스', '').trim();
          return {
            href: attr(link, 'href'),
            kind: 'category',
            title: name,
            artwork: img ? attr(img, 'src') : '',
            channel: lives,
            channelHref: '',
            avatar: '',
            category: '',
            categoryHref: '',
            viewers: viewers,
            isLive: false,
            isVerified: false,
            tags: []
          };
        }

        var body = document.querySelector('#layout-body') || document.body;
        var sidebar = document.querySelector('#sidebar');
        var header = document.querySelector('header');
        function outsideChrome(node) {
          return !(sidebar && sidebar.contains(node)) && !(header && header.contains(node));
        }

        var sections = [];

        // **The home hero is deliberately not read.** It is a carousel of four
        // autoplaying previews at `[data-nlog-area="chzzk_main_top_live"]`, and
        // its shape does not survive one sample: on the card measured, its
        // `<strong>` elements were "33%", "67%" and only then the title —
        // percentages belonging to an esports win-rate overlay that a different
        // hero would not have. Its stream anchor carries no text and no image,
        // so the ordinary card read returns "33%" as the title and nothing as
        // the artwork, which is what an earlier version of this shipped into
        // the JSON.
        //
        // Reading it properly needs the other hero variants measured — a plain
        // stream, a promotion — and the carousel rotates, so that is a separate
        // sitting. Until then the home surface shows its four real sections and
        // no hero, which is a gap rather than a wrong answer.

        var isCategoryIndex = /^\\/category(\\/[A-Z]+)?\\/?$/.test(location.pathname);
        var lists = [].slice.call(body.querySelectorAll('ul')).filter(function (ul) {
          if (!outsideChrome(ul)) { return false; }
          if (isCategoryIndex) { return !!ul.querySelector('a[href^="/category/"]'); }
          return !!ul.querySelector('a[href^="/live/"], a[href^="/video/"], a[href^="/clips/"]');
        });
        lists.forEach(function (ul, index) {
          // A nested list would have its cards counted twice.
          var nested = lists.some(function (other) { return other !== ul && other.contains(ul); });
          if (nested) return;
          var read = isCategoryIndex ? readCategoryCard : readCard;
          var tiles = [].slice.call(ul.children).map(read).filter(Boolean);
          if (!tiles.length) return;
          // The section's name is the nearest heading above its list.
          var title = '';
          var probe = ul.parentElement;
          for (var up = 0; up < 4 && probe && !title; up++) {
            var h = probe.querySelector('h2, h3, strong');
            if (h && outsideChrome(h) && !ul.contains(h)) title = visibleText(h);
            probe = probe.parentElement;
          }
          sections.push({ id: 'list-' + index, title: title, tiles: tiles });
        });

        return JSON.stringify({ ok: true, path: location.pathname, sections: sections });
      } catch (error) {
        return JSON.stringify({ ok: false, reason: String(error) });
      }
    })()
    """

    /// Drives the page's own lazy load, then says whether anything came of it.
    ///
    /// **The page is never scrolled by the viewer, which is the whole problem.**
    /// The native grid is a `ScrollView` drawn over the web view, so what the
    /// viewer scrolls is the app's list; the page underneath sits at offset zero
    /// for its whole life and its lazy list is never asked for a second screen.
    /// Measured against the live site, that is the difference between
    /// **30 clips and 610**, and between **42 categories and 272**.
    ///
    /// Because the page is not on screen, its scroll position is the app's to
    /// use — jumping it to the bottom costs the viewer nothing and is invisible.
    ///
    /// Waits for the document to actually grow rather than for a fixed delay: a
    /// fetch that has not landed leaves the DOM exactly as it was, and reading
    /// it again would just re-read the same tiles and look like exhaustion.
    ///
    /// **A screenful at a time, not a jump to the end.** Written first as a
    /// single `scrollTo(0, scrollHeight)` — the obvious way to reach a lazy
    /// list's trigger — and measured against `/clips` it returned `flat` five
    /// times running while the tile count sat at 30. Stepping down by a
    /// viewport instead grew the same page from 40 links to 160. Whatever the
    /// site keys its loading on, a jump straight to the bottom does not satisfy
    /// it, and the version that reads better is the one that does not work.
    nonisolated static let loadMoreSource = """
    var startHeight = document.documentElement.scrollHeight;
    for (var step = 0; step < 3; step++) {
      window.scrollBy(0, window.innerHeight * 0.9);
      for (var i = 0; i < 8; i++) {
        await new Promise(function (done) { setTimeout(done, 250); });
        if (document.documentElement.scrollHeight > startHeight) { return 'grew'; }
      }
    }
    return 'flat';
    """

    static func decode(json: String) -> Catalogue? {
        struct Read: Decodable {
            let ok: Bool
            let path: String?
            let sections: [RawSection]?
        }
        struct RawSection: Decodable {
            let id: String
            let title: String
            let tiles: [RawTile]
        }
        struct RawTile: Decodable {
            let href: String
            let kind: String
            let title: String
            let artwork: String
            let channel: String
            let channelHref: String
            let avatar: String
            let category: String
            let categoryHref: String
            let viewers: String
            let isLive: Bool
            let isVerified: Bool
            let tags: [String]
        }

        guard let data = json.data(using: .utf8),
              let read = try? JSONDecoder().decode(Read.self, from: data),
              read.ok,
              let rawSections = read.sections else {
            return nil
        }

        let sections = rawSections.map { raw in
            Section(
                id: raw.id,
                title: raw.title,
                tiles: raw.tiles.enumerated().compactMap { index, tile in
                    // A tile with no destination is not something a viewer can
                    // press, so it is dropped rather than drawn dead.
                    guard tile.href.isEmpty == false,
                          let kind = TileKind(rawValue: tile.kind) else {
                        return nil
                    }
                    return Tile(
                        href: tile.href,
                        title: tile.title,
                        artwork: URL(string: tile.artwork),
                        channel: tile.channel,
                        channelHref: tile.channelHref,
                        avatar: URL(string: tile.avatar),
                        category: tile.category,
                        categoryHref: tile.categoryHref,
                        viewers: tile.viewers,
                        kind: kind,
                        isLive: tile.isLive,
                        isVerified: tile.isVerified,
                        tags: tile.tags,
                        // The same stream shows up in several home sections, so
                        // the href alone collides inside one catalogue.
                        scopedID: "\(raw.id)#\(index)#\(tile.href)"
                    )
                }
            )
        }

        return Catalogue(path: read.path ?? "", sections: sections)
    }
}
