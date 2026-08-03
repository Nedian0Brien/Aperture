import Foundation
import Testing
@testable import Aperture

struct YouTubePageTreatmentsTests {
    private let css = YouTubePageTreatments.css

    // MARK: - The regression this file exists for

    /// **The stylesheet must never take the page out of the layout.**
    ///
    /// The first version hid the watch page with `display: none` on `#columns`,
    /// `#below`, `#secondary` and `#comments` — which are exactly where
    /// `YouTubeWatchReader` looks. Measured on a live watch page with that rule
    /// applied: `document.documentElement.scrollHeight` collapsed from 3,259px
    /// to 1,096px, the viewport, so `window.scrollTo` could not move at all.
    /// Six sweep steps all reported `scrollY` 0 and the comment panel came back
    /// empty. It would have looked like a video nobody had commented on.
    @Test(arguments: ["#comments", "#secondary", "#below", "#columns"])
    func theRegionsTheReadersWalkAreNeverRemovedFromTheLayout(_ anchor: String) {
        for rule in Self.rules(of: css) where rule.declarations.contains("display: none") {
            #expect(
                rule.selector.contains(anchor) == false,
                "\(anchor) is where the watch reader looks; display:none takes its layout away"
            )
        }
    }

    /// One thing is removed rather than covered, and it is inside the player.
    @Test
    func theOnlyThingRemovedIsThePlayersOwnChrome() {
        let removals = Self.rules(of: css).filter { $0.declarations.contains("display: none") }
        #expect(removals.count == 1)
        #expect(removals.first?.selector.contains("#movie_player > *") == true)
    }

    /// `height: 100%` is the other half of what broke the sweep: it leaves the
    /// document exactly as tall as the viewport, so there is no scrollable
    /// overflow left for `window.scrollTo` to move through. `overflow: hidden`
    /// on its own stops a drag and leaves programmatic scrolling working, which
    /// is the whole bargain.
    ///
    /// Asserted against the rule that scopes the document rather than against
    /// the whole sheet: the picture's own rules do say `height: 100%`, and they
    /// are supposed to — it is only the document that must not.
    @Test
    func theDocumentKeepsItsScrollableOverflow() {
        let documentRules = Self.rules(of: css).filter {
            $0.selector.contains("html.ap-watch body")
                || $0.selector.trimmed.hasSuffix("html.ap-watch")
        }
        #expect(documentRules.isEmpty == false)
        for rule in documentRules {
            #expect(
                rule.declarations.contains("height: 100%") == false,
                "a document as tall as the viewport has no scrollable overflow left"
            )
        }
        #expect(css.contains("overflow: hidden"))
    }

    /// What replaced the removals: hide the body, paint the player back.
    @Test
    func thePageIsCoveredRatherThanDismantled() {
        #expect(css.contains("html.ap-watch body"))
        #expect(css.contains("visibility: hidden"))
        // `visibility` is the one property a descendant wins back from a hidden
        // ancestor, which is what makes the rule an allow-list.
        #expect(css.contains("#movie_player *"))
        #expect(css.contains("visibility: visible"))
    }

    /// **The player has two homes and the rules must not name either.**
    ///
    /// `#full-bleed-container` holds it in theatre mode only. Measured on a
    /// wide window with theatre off: the player moves to
    /// `#player-container-inner` under `#primary-inner` and
    /// `#full-bleed-container` is left 1650×0 with nothing in it — so rules
    /// anchored there revealed an empty box and promoted it to fill the pane.
    /// A black window, with the audio playing.
    ///
    /// Anchoring on `#movie_player` makes the containers irrelevant: measured
    /// 1650×807 with theatre on and off, and 1100×907 after a resize.
    ///
    /// Asserted against selectors rather than the whole sheet, because the
    /// comments name both containers in order to explain why neither is used.
    @Test
    func thePlayerIsFoundWhicheverLayoutYouTubeChose() {
        for rule in Self.rules(of: css) {
            #expect(
                rule.selector.contains("full-bleed") == false,
                "theatre mode is not a promise YouTube makes"
            )
            #expect(rule.selector.contains("player-container-inner") == false)
        }
        // The reveal and the promotion both hang off the player itself.
        for rule in Self.rules(of: css)
        where rule.declarations.contains("visibility: visible")
            || rule.declarations.contains("position: fixed") {
            #expect(rule.selector.contains("#movie_player"))
        }
    }

    // MARK: - Scope

    /// Unscoped, these rules would flatten the feed pages the native grid is
    /// read from — and hide the body of every one of them.
    @Test
    func everyRuleIsScopedToAWatchRoute() {
        let rules = Self.rules(of: css)
        #expect(rules.isEmpty == false)
        for rule in rules {
            #expect(
                rule.selector.contains("html.ap-watch"),
                "unscoped rule would apply to the feed: \(rule.selector.trimmed)"
            )
        }
    }

    /// The stylesheet and the script have to agree about the class names, since
    /// nothing else connects them.
    @Test(arguments: ["ap-watch", "ap-hide-chrome"])
    func theScriptSetsTheClassesTheStylesheetUses(_ name: String) {
        #expect(css.contains(name))
        #expect(YouTubePageTreatments.userScript.source.contains("'\(name)'"))
    }

    // MARK: - Ads

    /// An ad's skip control, its countdown and its "why this ad" all live in
    /// the chrome this otherwise removes. Covering them would be interfering
    /// with the ad rather than reskinning the page around it.
    @Test
    func theChromeSweepStandsDownForAnAd() {
        #expect(css.contains(":not(.ytp-ad-module)"))
        let source = YouTubePageTreatments.userScript.source
        #expect(source.contains("ad-showing"))
        #expect(source.contains("ad-interrupting"))
    }

    // MARK: - Injection

    /// **Document start, not document end.** At document end the page has
    /// already painted, and that beat is the raw site — which is the whole
    /// thing the viewer was not to see.
    @Test
    func injectsAtDocumentStartInTheMainFrameOnly() {
        let script = YouTubePageTreatments.userScript
        #expect(script.injectionTime == .atDocumentStart)
        #expect(script.isForMainFrameOnly)
        // No `<head>` exists yet at that point, so the style cannot wait for one.
        #expect(script.source.contains("document.head || document.documentElement"))
    }

    /// YouTube routes client-side, so there is no navigation event to hang this
    /// on — the same reason every reader in this app polls.
    @Test
    func theRouteIsRecheckedWithoutADocumentLoad() {
        let source = YouTubePageTreatments.userScript.source
        #expect(source.contains("setInterval"))
        #expect(source.contains("location.pathname === '/watch'"))
    }

    /// A page that refuses the style renders as stock YouTube rather than
    /// breaking, which is the rule every injection in this repo follows.
    @Test
    func injectionFailsOpen() {
        let source = YouTubePageTreatments.userScript.source
        #expect(source.contains("try"))
        #expect(source.contains("catch"))
        // Injected once: a re-entrant load must not stack duplicate styles.
        #expect(source.contains("getElementById"))
        #expect(source.filter { $0 == "{" }.count == source.filter { $0 == "}" }.count)
    }

    /// The stylesheet is embedded in JavaScript as a JSON string, so a stray
    /// backtick is a sign someone is writing prose where selectors go.
    @Test
    func theStylesheetSurvivesBeingEmbedded() {
        #expect(css.contains("`") == false)
    }

    // MARK: - Parsing

    private struct Rule {
        let selector: String
        let declarations: String
    }

    /// Splits the sheet into rules with its comments removed. The comments here
    /// carry measurements and selectors in prose, and a naive split on `{`
    /// reads those as CSS.
    private static func rules(of css: String) -> [Rule] {
        var stripped = ""
        var index = css.startIndex
        while index < css.endIndex {
            if css[index] == "/",
               css.index(after: index) < css.endIndex,
               css[css.index(after: index)] == "*",
               let close = css.range(of: "*/", range: index..<css.endIndex) {
                index = close.upperBound
                continue
            }
            stripped.append(css[index])
            index = css.index(after: index)
        }
        return stripped.components(separatedBy: "}").compactMap { block in
            let halves = block.components(separatedBy: "{")
            guard halves.count == 2 else { return nil }
            return Rule(selector: halves[0], declarations: halves[1])
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
