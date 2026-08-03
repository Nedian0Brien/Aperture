import WebKit

/// Cosmetic, fail-open treatments for chzzk.naver.com.
///
/// Only one job so far: the app draws its own tab bar for the six browse
/// sections, and the site draws the same six down its left sidebar. Both on
/// screen at once is the duplicate-navigation tell the Netflix treatments
/// exist to remove.
///
/// ## Anchors, and why these ones
///
/// **The class names on this site are CSS-module hashes** — `_item_17fea_113`,
/// `_container_f1mef_2`, `_thumbnail_f1mef_10`. They are regenerated on every
/// build of the site, so a rule written against one is not merely fragile, it
/// is guaranteed to rot. Measured on 2026-08-02 by rendering the page and
/// listing every `[id]`, the *stable* handles are:
///
/// ```
/// root  viewport-box  header  search-input  sidebar  layout-body
/// LIVE  VIDEO  POPULAR  UNPOPULAR  LATEST  RECOMMEND
/// ```
///
/// plus `aria-label` on the landmarks (`헤더`, `사이드바`) and Naver's global
/// `.blind` screen-reader class, which is not hashed. There is no `<main>`;
/// `#layout-body` plays that part.
///
/// So the rule below is anchored on `#sidebar` and on an `href` — never on a
/// class.
///
/// ## What is deliberately *not* hidden
///
/// - **The whole sidebar.** Below its nav it carries real content the app does
///   not draw: 인기 카테고리, 다가오는 방송 일정, 파트너 스트리머. Hiding the
///   aside would take those with it.
/// - **The header.** It duplicates the app's search field, but it is also where
///   sign-in lives, and this app has no sign-in surface of its own — Naver's
///   own control is the only way in. Hiding it would strand a signed-out
///   viewer. Trimming just the search field is possible and has not been done,
///   because the header collapses oddly around a missing child and nobody has
///   measured what it does.
///
/// ## Fail open
///
/// Pure CSS, no DOM removed, no site JS patched. If the site drops `#sidebar`
/// or renames the route, the selector stops matching and the page renders
/// exactly as stock. The kill switch turns it off outright.
enum ChzzkPageTreatments {
    /// UserDefaults key for the kill switch, registered `true` at session init.
    nonisolated static let defaultsKey = "chzzk.pageTreatments"

    /// The stream page's own chat panel, moved out of sight rather than hidden.
    ///
    /// Measured: `<aside id="aside-chatting">`, 353pt wide, a sibling of the
    /// player area rather than a child of it (`#live_player_layout` does not
    /// contain it). It has to go somewhere, because the app draws chat itself
    /// now and two chats side by side would leave the video the narrower half.
    ///
    /// **`display: none` cannot be used, and this is measured, not theorised.**
    /// The panel's message list is virtualised against its own height, so a
    /// panel that is never laid out never renders more than a handful of rows —
    /// and the app's chat reads the page's DOM, so it starves. Counting
    /// nickname buttons on a live stream after eleven seconds, with the rule
    /// injected at document start exactly as it is here:
    ///
    /// | Treatment | Rows | Height |
    /// |---|---|---|
    /// | none (control) | 35 | 1140 |
    /// | `display: none` | **3** | 0 |
    /// | off-screen (this) | 37 | 1200 |
    ///
    /// Hiding it after the page had already populated *looked* fine, which is
    /// how this survived a first round of testing: the list keeps its rows once
    /// it has them. Only injecting at document start, the way the real
    /// treatment runs, reproduces it.
    ///
    /// So: full height, out of the layout flow so the player takes the width,
    /// and parked far enough left that it is never on screen.
    static let chatPanelCSS = """
    #aside-chatting {
      position: absolute !important;
      left: -10000px !important;
      top: 0 !important;
      width: 353px !important;
      height: 100vh !important;
    }
    """

    /// Everything the page puts around the video, taken away on a watch route so
    /// the picture has the window.
    ///
    /// Without this the "player" is a 1006×566 rectangle in the middle of a web
    /// page — header, sidebar, title block, follow buttons, a drops promo and a
    /// footer all still on screen. That is a web page in a window, not a player.
    ///
    /// **The height chain is the whole difficulty.** Hiding the chrome and
    /// giving the player `width: 100%` leaves it 0 tall: none of the wrappers
    /// between the layout and the player have a height to inherit, and they are
    /// all hashed so none can be named. `#layout-body *:has(<player>)` names
    /// them by what they contain instead, and `100vh` rather than `100%` is what
    /// stops the last 90px leaking away. Measured, on a 1600×1200 viewport:
    ///
    /// | Rules | Player |
    /// |---|---|
    /// | none | 1006 × 566, inset at (240, 60) |
    /// | chrome hidden, `height: 100%` | 1599 × **0** |
    /// | + `:has()` chain at `100%` | 1600 × 1110 |
    /// | + chain at `100vh` | **1600 × 1200** |
    ///
    /// **Rooted at `#layout-body`, not `<main>`.** A live page has a `<main>`;
    /// **a VOD page does not**, so an earlier version of these rules matched
    /// nothing at all on `/video/…` and left the whole page — title, follow
    /// buttons, related-videos rail — sitting around the picture. `#layout-body`
    /// is the outermost thing both pages share. The player's own id differs too:
    /// `#live_player_layout` live, `#player_layout` on a VOD.
    ///
    /// Measured after the change, on both: player 1600 × 1200, zero visible
    /// elements left outside it, and the live page's chat still populating.
    ///
    /// Scoped to `[data-ap-route="watch"]`, which the script below keeps on
    /// `<html>`. Unscoped, these rules would flatten the browse pages too.
    static let playerCSS = """
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #sidebar,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) header { display: none !important; }
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)),
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) body,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #root,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #viewport-box,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #layout-body { height: 100% !important; }
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #layout-body {
      margin: 0 !important;
      padding: 0 !important;
      width: 100vw !important;
    }
    /* Title, follow buttons, drops promo, footer, the VOD page's related-videos
       rail — everything in the layout that is not the player. Named by what they
       are not, since what they are is a hash.

       Two rules because the leftovers are not all at one depth: the first takes
       the layout's own children, the second the siblings of every ancestor of
       the player further down. With only the first, the title and metadata strip
       survived — it hangs off a wrapper further in.

       The chat panel id is excluded from both. Hiding it would starve the app's
       own chat, which reads that panel's DOM. */
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #layout-body > *:not(:has(:is(#live_player_layout, #player_layout))):not(#aside-chatting) {
      display: none !important;
    }
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #layout-body *:has(:is(#live_player_layout, #player_layout)) > *:not(:has(:is(#live_player_layout, #player_layout))):not(:is(#live_player_layout, #player_layout)):not(#aside-chatting) {
      display: none !important;
    }
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) #layout-body *:has(:is(#live_player_layout, #player_layout)) {
      width: 100% !important;
      height: 100vh !important;
    }
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) :is(#live_player_layout, #player_layout) { width: 100% !important; height: 100% !important; }
    """

    /// One rule per duplicated sidebar item, rather than hiding the `nav` that
    /// holds them.
    ///
    /// Measured: that `nav` contains six links, and only five are the app's
    /// tabs — the sixth is `/cheezefarm`, a rewards page the app does not draw
    /// and could not otherwise be reached from. Hiding the container would take
    /// it with them. Per-item rules leave it exactly where the site put it.
    ///
    /// `:has()` on the `li` keeps the anchor as the thing being identified while
    /// hiding its row, so the list closes up instead of leaving a gap. WebKit
    /// has shipped `:has()` since Safari 15.4 — not a guess.
    /// Chzzk's own player controls, so the app's transport is the only one.
    ///
    /// This is the Netflix treatment's job done for this site: hide the site
    /// player's UI, keep its picture, and put the app's own controls around it.
    /// Without it the viewer gets two transports — one that appears on gaze
    /// inside the picture and one hanging off the window — which is the
    /// clearest possible tell that this is a web page.
    ///
    /// **These class names are safe to use.** The site's own markup is CSS
    /// modules and hashes on every build, but the player is Naver's `pzp`
    /// component with plain BEM names — `pzp-pc__bottom`, `pzp-pc__settings`.
    /// Measured: 251 distinct `pzp` classes on a live page, none of them hashed.
    ///
    /// ## Kept on purpose
    ///
    /// `pzp-pc__video` (the picture), `pzp-pc__space-creator` (its layout box),
    /// `pzp-pc__subtitle-text` (**subtitles — the app draws none, so hiding
    /// these would silently remove them**), `pzp-pc__poster`,
    /// `pzp-pc__loading-indicator`, `pzp-pc__error-dialog`, and the ad layers.
    /// An advert the viewer cannot see or dismiss is worse than one they can.
    ///
    /// Verified against a live page that the rules leave the picture at its full
    /// size and the subtitle layer in place. The controls themselves only render
    /// on real pointer activity, which a script cannot fake — so that half is
    /// checked in the app by reading the computed style of `.pzp-pc__bottom`.
    static let playerControlsCSS = """
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__bottom,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__bottom-shadow,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-ui-bottom-shadow,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__center-playback-switch,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__playback-switch,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__brand-playback-button,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__settings,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__setting-button,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__help-panel,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__timestamp,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__seeking-preview,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__highlight-graph,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__command-icon,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__playback-rate-feedback,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__volume-feedback,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__contextmenu-pane,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__recommend-endscreen,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__upnext-endscreen,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__viewmode-button,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__fullscreen-button,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__volume-button,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__volume-control,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__volume-slider,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-pc__progress-slider,
    [data-ap-route="watch"]:has(:is(#live_player_layout, #player_layout)) .pzp-mute-indicator { display: none !important; }
    """

    static let css = """
    #sidebar nav li:has(> a[href="/lives"]),
    #sidebar nav li:has(> a[href="/clips"]),
    #sidebar nav li:has(> a[href="/category"]),
    #sidebar nav li:has(> a[href="/schedule"]),
    #sidebar nav li:has(> a[href="/following"]) { display: none !important; }
    \(chatPanelCSS)
    \(playerCSS)
    \(playerControlsCSS)
    """

    /// The stylesheet as a JavaScript string *literal*, escaping and all.
    ///
    /// **Not a template literal.** An earlier version interpolated the CSS
    /// between backticks, and a CSS comment that happened to quote a selector in
    /// backticks — prose, in a comment — closed the literal early and made the
    /// whole script a syntax error. WebKit then compiled nothing, so the script
    /// never ran: no route attribute, no chrome stripped, no controls hidden,
    /// and *no error anywhere*, because the try/catch that would have caught it
    /// was inside the script that failed to parse. It cost a round trip to find.
    ///
    /// JSON encoding is exactly the escaping JavaScript string literals want, so
    /// this cannot be broken by anything the CSS or its comments contain.
    private static var cssJSLiteral: String {
        let encoded = try? JSONEncoder().encode(css)
        return encoded.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    static var userScript: WKUserScript {
        WKUserScript(
            source: """
            (() => {
              // Set before anything that can fail, and read back by the debug
              // probe. This script fails open, so a throw is silent — and a
              // silent throw here means no treatments at all, which is exactly
              // what happened once and took a round trip to notice.
              window.__apChzzkTreatmentsRan = true;
              try {
                const ID = '__apChzzkTreatments';
                if (document.getElementById(ID) === null) {
                  const style = document.createElement('style');
                  style.id = ID;
                  style.textContent = \(cssJSLiteral);
                  (document.head || document.documentElement).appendChild(style);
                }

                // The route, kept on <html> so the rules above can be scoped to
                // it. Written on a tick rather than once: this is a
                // client-rendered SPA, and moving from a grid into a stream is
                // not a document load, so nothing else would ever update it.
                const WATCH = /^\\/(live|video|clips)\\/[^/?#]+/;
                const markRoute = () => {
                  const route = WATCH.test(location.pathname) ? 'watch' : 'browse';
                  if (document.documentElement.dataset.apRoute !== route) {
                    document.documentElement.dataset.apRoute = route;
                  }
                };
                markRoute();
                if (!window.__apChzzkRouteTick) {
                  window.__apChzzkRouteTick = setInterval(markRoute, 400);
                }
              } catch (e) {
                // Fail open: a page that refuses the style is stock Chzzk,
                // which is a working page. Recorded so the failure is at least
                // findable rather than merely silent.
                window.__apChzzkTreatmentsError = String(e);
              }
            })();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            // `.defaultClient`, like every other injection here. It also has to
            // be a world the debug probe can read the markers above from.
            in: .defaultClient
        )
    }
}
