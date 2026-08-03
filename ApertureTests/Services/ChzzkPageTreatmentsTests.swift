import Foundation
import Testing
@testable import Aperture

struct ChzzkPageTreatmentsTests {
    /// The whole point of this file. Every class name the site renders is a
    /// CSS-module hash regenerated on each of its builds, so a rule containing
    /// one is dead on arrival — it would pass review, ship, and quietly stop
    /// matching. Measured examples: `_item_17fea_113`, `_container_f1mef_2`.
    @Test
    func containsNoHashedClassSelectors() {
        let css = ChzzkPageTreatments.css
        #expect(css.contains("._") == false, "a hashed CSS-module class would rot on the site's next build")
    }

    /// Anchored on the stable id and on hrefs, which is what survives.
    @Test
    func hidesTheDuplicatedSidebarItemsByHref() {
        let css = ChzzkPageTreatments.css
        #expect(css.contains("#sidebar"))
        #expect(css.contains("display: none"))
    }

    /// Every section the app draws a tab for must be hidden in the sidebar, or
    /// the viewer sees the same six destinations twice. `.home` is absent by
    /// design: the sidebar has no home row — the site's logo is its home link.
    ///
    /// Measured against the live page: this selector matched 5 elements, and
    /// they were exactly these five.
    @Test(arguments: ChzzkDestination.allCases.filter { $0 != .home })
    func coversEveryDestinationTheAppAlsoDraws(_ destination: ChzzkDestination) {
        #expect(ChzzkPageTreatments.css.contains(#"a[href="\#(destination.path)"]"#))
    }

    /// The same nav also holds `/cheezefarm`, which the app draws no tab for.
    /// Hiding the container would take it with the rest and leave that page
    /// unreachable, which is why the rules are per-item.
    @Test
    func leavesTheOneItemTheAppDoesNotDraw() {
        #expect(ChzzkPageTreatments.css.contains("cheezefarm") == false)
        // Per-item: hiding the nav or the list wholesale would take it too.
        #expect(ChzzkPageTreatments.css.contains("nav {") == false)
        #expect(ChzzkPageTreatments.css.contains("nav ul {") == false)
    }

    /// On a browse route the sidebar keeps 인기 카테고리 / 다가오는 방송 일정 /
    /// 파트너 스트리머, which the app does not draw, and the header keeps the
    /// sign-in control, which the app has no equivalent for. Only the watch
    /// route takes them away, and there the picture wants the whole window and
    /// signing in can wait until the viewer leaves the stream.
    ///
    /// Asserted against the rules that carry no route scope, since those are the
    /// ones that apply everywhere.
    @Test
    func browseRoutesKeepTheSidebarAndTheHeader() {
        let unscoped = ChzzkPageTreatments.css
            .replacingOccurrences(of: ChzzkPageTreatments.playerCSS, with: "")
        #expect(unscoped.contains("#sidebar {") == false)
        #expect(unscoped.contains("#sidebar,") == false)
        #expect(unscoped.contains("header {") == false)
        #expect(unscoped.contains("header,") == false)
        // And the watch-scoped rules are the ones that do hide them.
        #expect(ChzzkPageTreatments.playerCSS.contains("#sidebar"))
        #expect(ChzzkPageTreatments.playerCSS.contains("header"))
    }

    // MARK: - The player

    /// The page's chrome is stripped only on a watch route. Unscoped, these
    /// rules would flatten the browse pages the native grid is read from.
    @Test
    func thePlayerRulesAreScopedToWatchRoutes() {
        let css = ChzzkPageTreatments.playerCSS
        #expect(css.contains(#"[data-ap-route="watch"]"#))
        // Every rule, not just the first.
        let selectors = css.split(separator: "{").dropLast()
        #expect(selectors.allSatisfy { $0.contains(#"[data-ap-route="watch"]"#) })
    }

    /// The route has to be re-marked on a tick: this is a client-rendered SPA,
    /// so moving from a grid into a stream is not a document load and nothing
    /// else would ever update the attribute.
    @Test
    func theRouteIsKeptInSyncWithoutADocumentLoad() {
        let source = ChzzkPageTreatments.userScript.source
        #expect(source.contains("apRoute"))
        #expect(source.contains("setInterval"))
        // The same three routes the URL policy calls playback.
        #expect(source.contains("live|video|clips"))
    }

    /// Giving the player `height: 100%` leaves it zero tall — none of the
    /// wrappers between `<main>` and the player have a height to inherit, and
    /// all of them are hashed. Measured: 1599×0 with `100%`, 1600×1200 with
    /// `100vh` on the `:has()` chain.
    @Test
    func theHeightChainUsesViewportUnits() {
        let css = ChzzkPageTreatments.playerCSS
        #expect(css.contains("#layout-body *:has(:is(#live_player_layout, #player_layout))"))
        #expect(css.contains("height: 100vh"))
    }

    /// **A VOD page has no `<main>`**, and its player carries a different id.
    /// Rules rooted at `main` and naming only `#live_player_layout` matched
    /// nothing there and left the entire page around the picture.
    @Test
    func theRulesReachVODPagesAndNotJustLiveOnes() {
        let css = ChzzkPageTreatments.playerCSS
        #expect(css.contains("#player_layout"))
        #expect(css.contains("#layout-body"))
        // Rooted at the layout, since only one of the two pages has a <main>.
        #expect(css.contains("] main ") == false)
        #expect(css.contains("] main>") == false)
    }

    /// The chat panel is deliberately spared: the app's own chat reads its DOM,
    /// so hiding it here would starve the panel the viewer is looking at.
    @Test
    func theChromeSweepSparesTheChatPanel() {
        let css = ChzzkPageTreatments.playerCSS
        let hideRules = css.split(separator: "}").filter { $0.contains("display: none") }
        #expect(hideRules.isEmpty == false)
        for rule in hideRules where rule.contains("#layout-body") {
            #expect(rule.contains(":not(#aside-chatting)"))
        }
    }

    /// The leftovers are not all at one depth: the layout's own children, and
    /// the siblings of every ancestor further down. With only the first rule the
    /// title and metadata strip survived — it hangs off a wrapper further in.
    @Test
    func hidesChromeAtEveryDepth() {
        let css = ChzzkPageTreatments.playerCSS
        #expect(css.contains("#layout-body > *:not(:has(:is(#live_player_layout, #player_layout)))"))
        #expect(css.contains("#layout-body *:has(:is(#live_player_layout, #player_layout)) > *:not("))
    }

    /// **Every watch rule requires a player to actually be on the page.**
    ///
    /// `/clips/<id>` is a watch route by URL but serves no player element at all
    /// — measured: zero `<video>`, no player layout id, even after 33 seconds.
    /// Without this guard the sweep found nothing to keep and hid *everything*:
    /// the clip page rendered completely blank, 0 visible elements. Blank is
    /// worse than the stock page.
    ///
    /// With the guard the rules simply do not apply there, which is what fail
    /// open means.
    @Test
    func everyWatchRuleRequiresAPlayerToExist() {
        // Counted rather than parsed: splitting selectors on commas cuts
        // `:is(#live_player_layout, #player_layout)` in half, which is how the
        // first version of this test failed on correct CSS.
        let scope = #"[data-ap-route="watch"]"#
        let guarded = scope + #":has(:is(#live_player_layout, #player_layout))"#
        for css in [ChzzkPageTreatments.playerCSS, ChzzkPageTreatments.playerControlsCSS] {
            let scoped = css.components(separatedBy: scope).count - 1
            let withGuard = css.components(separatedBy: guarded).count - 1
            #expect(scoped > 0)
            #expect(
                scoped == withGuard,
                "an unguarded watch rule blanks the clips page, which serves no player at all"
            )
        }
    }

    /// Belt and braces: even with JSON encoding, a stray backtick in the
    /// stylesheet is a sign someone is writing prose where selectors go.
    @Test
    func theStylesheetSurvivesBeingEmbedded() {
        // The composed sheet must not be able to terminate any JS string form.
        #expect(ChzzkPageTreatments.css.contains("`") == false)
        // And the script as a whole must at least be balanced.
        let source = ChzzkPageTreatments.userScript.source
        #expect(source.filter { $0 == "{" }.count == source.filter { $0 == "}" }.count)
    }

    /// The script records that it ran at all. Without it, "the treatments did
    /// nothing" and "there are no treatments to do" look identical from Swift —
    /// which is precisely how the syntax error above went unnoticed.
    @Test
    func theScriptAnnouncesThatItRan() {
        #expect(ChzzkPageTreatments.userScript.source.contains("__apChzzkTreatmentsRan"))
    }

    /// A page that refuses the style must render as stock Chzzk rather than
    /// break, which is the rule every injection in this repo follows.
    @Test
    func injectionFailsOpen() {
        let source = ChzzkPageTreatments.userScript.source
        #expect(source.contains("try"))
        #expect(source.contains("catch"))
        // Injected once: a re-entrant load must not stack duplicate styles.
        #expect(source.contains("getElementById"))
    }

    @Test
    func injectsAtDocumentEndInTheMainFrameOnly() {
        let script = ChzzkPageTreatments.userScript
        #expect(script.injectionTime == .atDocumentEnd)
        #expect(script.isForMainFrameOnly)
    }
}
