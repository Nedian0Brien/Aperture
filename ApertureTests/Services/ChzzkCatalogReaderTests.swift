import Foundation
import Testing
@testable import Aperture

struct ChzzkCatalogReaderTests {
    // MARK: - The rule the whole reader hangs on

    /// Every class the site emits is a CSS-module hash (`_item_17fea_113`,
    /// `_title_qe8rh_91`), regenerated on each of its builds. A selector
    /// containing one would pass review, ship, and go silently blank on the
    /// site's next deploy — the worst failure mode there is.
    ///
    /// Matched on the hash *shape* (`_item_17fea_113`). A plain `._` check is
    /// too blunt: it also matches ordinary `window.__` globals, which is how
    /// the chat script's version of this test failed on its own guard variable.
    @Test
    func readsNoHashedClassNames() throws {
        let hashed = try Regex(#"\._[a-zA-Z]+_[a-z0-9]{4,}_?[0-9]*"#)
        #expect(ChzzkCatalogReader.source.firstMatch(of: hashed) == nil)
    }

    /// The handles that were measured as stable.
    @Test
    func anchorsOnIDsHrefsAndTheBlindClass() {
        let source = ChzzkCatalogReader.source
        #expect(source.contains("#layout-body"))
        #expect(source.contains("#sidebar"))
        #expect(source.contains(".blind"))
        #expect(source.contains(#"a[href^="/category/"]"#))
    }

    /// **Titles must not depend on the thumbnail having loaded.**
    ///
    /// Two anchors point at the same stream; one is the thumbnail, whose visible
    /// text is the LIVE badge and the viewer count. Telling them apart by which
    /// holds the `<img>` works only once images have arrived — on an early read
    /// neither has one, the thumbnail wins, and every tile comes back titled
    /// "39명". The catalogue is read once and kept, so one early read poisons
    /// the whole surface; it shipped that way and was caught on screen.
    ///
    /// Verified by stripping every `<img>` from the live page before reading:
    /// titles still came back as titles.
    @Test
    func tellsTheThumbnailFromTheTitleWithoutRelyingOnImages() {
        let source = ChzzkCatalogReader.source
        #expect(source.contains("isBadgeOnly"))
        // The badge text is what identifies the thumbnail anchor.
        #expect(source.contains("LIVE"))
        #expect(source.contains("명"))
    }

    /// The sidebar carries its own `/live/` anchors (팔로잉 채널, 파트너
    /// 스트리머). A read that does not exclude it finds the aside instead of the
    /// grid — measured, not hypothetical.
    @Test
    func excludesTheChromeThatAlsoHoldsStreamLinks() {
        let source = ChzzkCatalogReader.source
        #expect(source.contains("outsideChrome"))
        #expect(source.contains("sidebar.contains"))
        #expect(source.contains("header.contains"))
    }

    /// The read must never throw into the app; a bad page is an unusable
    /// catalogue, not a crash.
    @Test
    func failsOpen() {
        let source = ChzzkCatalogReader.source
        #expect(source.contains("try"))
        #expect(source.contains("catch"))
        #expect(source.contains(#""ok": false"#) || source.contains("ok: false"))
    }

    /// The home hero returned "33%" as its title — an esports win-rate overlay
    /// — so it is not read at all. If someone wires it back up without
    /// measuring the other hero variants, this fails and says why.
    @Test
    func doesNotReadTheUnmeasuredHero() {
        #expect(ChzzkCatalogReader.source.contains("chzzk_main_top_live") == false
            || ChzzkCatalogReader.source.contains("deliberately not read"))
    }

    // MARK: - Decoding

    private func json(_ tiles: String, path: String = "/lives") -> String {
        #"{"ok":true,"path":"\#(path)","sections":[{"id":"list-0","title":"전체 방송","tiles":[\#(tiles)]}]}"#
    }

    private let liveTile = #"""
    {"href":"/live/9381e7d6816e6d915a44a13c0195b202","kind":"live",
     "title":"DNS vs BRO - KT vs HLE | 2026 LCK",
     "artwork":"https://livecloud-thumb.akamaized.net/a.jpg","channel":"LCK",
     "channelHref":"/9381e7d6816e6d915a44a13c0195b202",
     "avatar":"https://nng-phinf.pstatic.net/b.png","category":"리그 오브 레전드",
     "categoryHref":"/category/GAME/League_of_Legends/lives","viewers":"79,437명",
     "isLive":true,"isVerified":true,"tags":["lck","lol"]}
    """#

    @Test
    func decodesAMeasuredLiveTile() throws {
        let catalogue = try #require(ChzzkCatalogReader.decode(json: json(liveTile)))
        #expect(catalogue.path == "/lives")
        #expect(catalogue.isUsable)
        let tile = try #require(catalogue.sections.first?.tiles.first)
        #expect(tile.kind == .live)
        #expect(tile.title == "DNS vs BRO - KT vs HLE | 2026 LCK")
        #expect(tile.channel == "LCK")
        // Kept as the site writes it: the unit carries the meaning, and a bare
        // number would have to be formatted back into Korean to display.
        #expect(tile.viewers == "79,437명")
        #expect(tile.isLive)
        #expect(tile.isVerified)
        #expect(tile.tags == ["lck", "lol"])
        #expect(tile.artwork?.host == "livecloud-thumb.akamaized.net")
    }

    /// Clips are portrait — their thumbnail URL asks for `o720x1280`.
    @Test
    func clipsKeepTheirOwnAspect() {
        #expect(ChzzkCatalogReader.TileKind.clip.aspectRatio < 1)
        #expect(ChzzkCatalogReader.TileKind.live.aspectRatio > 1)
        #expect(ChzzkCatalogReader.TileKind.video.aspectRatio > 1)
    }

    /// The same stream appears in more than one home section, so the href alone
    /// collides inside a single catalogue and `ForEach` would drop rows.
    @Test
    func tileIdentityIsUniqueWithinACatalogue() throws {
        let twice = #"""
        {"ok":true,"path":"/","sections":[
          {"id":"list-0","title":"A","tiles":[\#(liveTile)]},
          {"id":"list-1","title":"B","tiles":[\#(liveTile)]}]}
        """#
        let catalogue = try #require(ChzzkCatalogReader.decode(json: twice))
        let ids = catalogue.sections.flatMap { $0.tiles.map(\.id) }
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
    }

    @Test(arguments: [
        #"{"ok":false,"reason":"boom"}"#,
        "not json at all",
        ""
    ])
    func refusedReadsDecodeToNothing(_ raw: String) {
        #expect(ChzzkCatalogReader.decode(json: raw) == nil)
    }

    /// A tile nobody can press is worse than a missing one.
    @Test
    func dropsTilesWithNoDestinationOrAnUnknownKind() throws {
        let bad = #"""
        {"href":"","kind":"live","title":"x","artwork":"","channel":"","channelHref":"",
         "avatar":"","category":"","categoryHref":"","viewers":"","isLive":true,
         "isVerified":false,"tags":[]}
        """#
        let unknown = #"""
        {"href":"/live/a","kind":"podcast","title":"x","artwork":"","channel":"","channelHref":"",
         "avatar":"","category":"","categoryHref":"","viewers":"","isLive":true,
         "isVerified":false,"tags":[]}
        """#
        let catalogue = try #require(ChzzkCatalogReader.decode(json: json("\(bad),\(unknown)")))
        #expect(catalogue.sections.first?.tiles.isEmpty == true)
        #expect(catalogue.isUsable == false)
    }

    // MARK: - Categories

    /// **A category is not a stream and shares none of a stream card's parts.**
    /// `/category` redirects to `/category/ALL` and serves 42 cards with one
    /// anchor to `/category/<group>/<name>/lives`, a real `<img>`, a viewer
    /// total and a live count — and no streams at all. Pointing the stream
    /// reader at it returned nothing, which is why it was excluded before.
    @Test
    func readsCategoryCardsAsTheirOwnShape() {
        let source = ChzzkCatalogReader.source
        #expect(source.contains("readCategoryCard"))
        #expect(source.contains("isCategoryIndex"))
        #expect(source.contains(#"a[href^="/category/"]"#))
    }

    /// Measured: `2.5만명` and `라이브 125개` are the only parts of the card's
    /// text with a shape, so the name is what is left once they are removed.
    @Test
    func decodesAMeasuredCategoryTile() throws {
        let tile = #"""
        {"href":"/category/GAME/OVERWATCH/lives","kind":"category","title":"오버워치",
         "artwork":"https://nng-phinf.pstatic.net/a.png","channel":"라이브 122개",
         "channelHref":"","avatar":"","category":"","categoryHref":"",
         "viewers":"2.6만명","isLive":false,"isVerified":false,"tags":[]}
        """#
        let catalogue = try #require(ChzzkCatalogReader.decode(json: json(tile, path: "/category/ALL")))
        let read = try #require(catalogue.sections.first?.tiles.first)
        #expect(read.kind == .category)
        #expect(read.title == "오버워치")
        #expect(read.viewers == "2.6만명")
        #expect(read.isLive == false)
        // Category art is portrait; a stream thumbnail is not.
        #expect(ChzzkCatalogReader.TileKind.category.aspectRatio < 1)
    }

    /// The index is native; a category *detail* is a stream list and is read by
    /// the ordinary path, so it must not be treated as the index.
    @Test
    func theCategoryIndexIsBrowsableButItsDetailPagesAreNot() {
        #expect(ChzzkWebSession.isBrowsablePath("/category"))
        #expect(ChzzkWebSession.isBrowsablePath("/category/ALL"))
        #expect(ChzzkWebSession.isBrowsablePath("/category/GAME/OVERWATCH/lives") == false)
    }

    // MARK: - Which routes the reader is pointed at

    /// Only the routes whose grids were actually read. `/category` is a list of
    /// categories and `/schedule` is a timetable; neither was measured, and
    /// aiming a stream reader at them would put an empty native surface over a
    /// page that works.
    @Test(arguments: ["/", "/lives", "/clips", "/following"])
    func browsableRoutesAreTheMeasuredOnes(_ path: String) {
        #expect(ChzzkWebSession.isBrowsablePath(path))
    }

    @Test(arguments: ["/schedule", "/live/abc", "/video/1", "/cheezefarm"])
    func unmeasuredRoutesAreLeftToThePage(_ path: String) {
        #expect(ChzzkWebSession.isBrowsablePath(path) == false)
    }

    // MARK: - A read has to be of the page that was asked for

    /// **The bug this closes.** `webView.url` flips at the start of a
    /// navigation while the previous document is still rendered, so a read that
    /// lands in that gap describes the page being left. It is a usable grid, so
    /// it was kept and never re-read: tapping 전체 방송 selected that tab and
    /// left 인기 클립 underneath it. The reader reports its own
    /// `location.pathname`, so the mismatch was always visible in the payload.
    @Test
    func aReadOfThePreviousPageIsRefused() {
        #expect(ChzzkWebSession.read("/clips", answers: "/lives") == false)
        #expect(ChzzkWebSession.read("/lives", answers: "/clips") == false)
        #expect(ChzzkWebSession.read("/following", answers: "/") == false)
    }

    @Test(arguments: ["/", "/lives", "/clips", "/following", "/search"])
    func aReadOfTheRequestedPageIsKept(_ path: String) {
        #expect(ChzzkWebSession.read(path, answers: path))
    }

    /// Trailing slashes and case come from two different sources — one from
    /// `URL.path`, one from `location.pathname` — and neither difference means
    /// a different page.
    @Test
    func spellingDifferencesAreNotMismatches() {
        #expect(ChzzkWebSession.read("/lives/", answers: "/lives"))
        #expect(ChzzkWebSession.read("/Category/ALL", answers: "/category/all"))
    }

    /// `/category` redirects to `/category/ALL`, so a read one segment deeper
    /// than the request is the same page after its redirect.
    @Test
    func aRedirectDeeperThanTheRequestStillAnswersIt() {
        #expect(ChzzkWebSession.read("/category/ALL", answers: "/category"))
    }

    /// Home has no segments at all. Without this it would prefix-match every
    /// page on the site, which is the one case where the check would have let
    /// the original bug straight back through.
    @Test(arguments: ["/lives", "/clips", "/category/ALL", "/live/abc"])
    func homeOnlyAnswersForItself(_ elsewhere: String) {
        #expect(ChzzkWebSession.read(elsewhere, answers: "/") == false)
    }

    /// A section name that merely starts with another's is not a match: the
    /// comparison is by path segment, not by string prefix.
    @Test
    func matchingIsBySegmentNotByPrefix() {
        #expect(ChzzkWebSession.read("/live/abc", answers: "/lives") == false)
        #expect(ChzzkWebSession.read("/clipsomething", answers: "/clips") == false)
    }

    // MARK: - Folding in what the page loads next

    private func catalogue(
        _ path: String,
        _ sections: [(id: String, hrefs: [String])]
    ) -> ChzzkCatalogReader.Catalogue {
        ChzzkCatalogReader.Catalogue(
            path: path,
            sections: sections.map { section in
                ChzzkCatalogReader.Section(
                    id: section.id,
                    title: section.id,
                    tiles: section.hrefs.enumerated().map { index, href in
                        var tile = ChzzkCatalogReader.Tile(
                            href: href, title: href, artwork: nil, channel: "", channelHref: "",
                            avatar: nil, category: "", categoryHref: "", viewers: "",
                            kind: .clip, isLive: false, isVerified: false, tags: []
                        )
                        tile.scopedID = "\(section.id)#\(index)#\(href)"
                        return tile
                    }
                )
            }
        )
    }

    private func hrefs(_ catalogue: ChzzkCatalogReader.Catalogue) -> [[String]] {
        catalogue.sections.map { $0.tiles.map(\.href) }
    }

    /// **Every read returns the whole DOM, not the delta.** `/clips` measured
    /// 30 tiles, then 60, then 90 — each read includes everything before it. So
    /// the merge has to add only what is new, or the grid would triple.
    @Test
    func aLaterReadContributesOnlyItsNewTiles() {
        let first = catalogue("/clips", [(id: "s", hrefs: ["/clips/a", "/clips/b"])])
        let second = catalogue("/clips", [(id: "s", hrefs: ["/clips/a", "/clips/b", "/clips/c"])])

        #expect(hrefs(first.merging(second)) == [["/clips/a", "/clips/b", "/clips/c"]])
    }

    /// Tiles already on screen keep their place. A grid that reordered under a
    /// scroll would jump under the viewer's hand.
    @Test
    func existingTilesKeepTheirOrder() {
        let first = catalogue("/clips", [(id: "s", hrefs: ["/clips/a", "/clips/b"])])
        // The site reorders live lists by audience between reads.
        let second = catalogue("/clips", [(id: "s", hrefs: ["/clips/b", "/clips/c", "/clips/a"])])

        #expect(hrefs(first.merging(second)) == [["/clips/a", "/clips/b", "/clips/c"]])
    }

    /// **Matched on `href`, never on `id`.** The id carries the tile's index
    /// within its section, so a reorder gives the same stream a new id — and
    /// matching on it would append a card the viewer is already looking at.
    @Test
    func aReorderedTileIsNotAddedTwice() {
        let first = catalogue("/lives", [(id: "s", hrefs: ["/live/a", "/live/b"])])
        let second = catalogue("/lives", [(id: "s", hrefs: ["/live/b", "/live/a"])])
        let merged = first.merging(second)

        #expect(merged.tileCount == 2)
        // The ids genuinely differ between the two reads, which is the trap.
        #expect(first.sections[0].tiles[0].id != second.sections[0].tiles[0].id)
    }

    /// A read that brings nothing changes nothing — which is what the session
    /// counts as a dry round before it stops asking.
    @Test
    func anEmptyGainLeavesTheCatalogueAlone() {
        let first = catalogue("/lives", [(id: "s", hrefs: ["/live/a"])])
        let merged = first.merging(first)

        #expect(merged.tileCount == first.tileCount)
    }

    /// The home page is several sections; each merges into its own.
    @Test
    func sectionsMergeIndependentlyAndNewOnesAreAppended() {
        let first = catalogue("/", [(id: "top", hrefs: ["/live/a"])])
        let second = catalogue("/", [
            (id: "top", hrefs: ["/live/a", "/live/b"]),
            (id: "next", hrefs: ["/live/c"])
        ])
        let merged = first.merging(second)

        #expect(hrefs(merged) == [["/live/a", "/live/b"], ["/live/c"]])
    }

    // MARK: - Asking the page for more

    /// **Steps down a screen at a time.** Written first as one jump to
    /// `scrollHeight`, which measured `flat` on `/clips` five rounds running
    /// while the tile count sat at 30; stepping by a viewport took the same page
    /// to 210. A regression here is silent — the grid simply stops early — so
    /// the shape is asserted.
    @Test
    func theLoadMoreScriptStepsRatherThanJumps() {
        let source = ChzzkCatalogReader.loadMoreSource
        #expect(source.contains("scrollBy"))
        #expect(source.contains("window.innerHeight"))
        #expect(source.contains("scrollTo(0, startHeight)") == false)
    }

    /// Reports growth rather than a fixed wait: a fetch that has not landed
    /// leaves the DOM as it was, and re-reading it would look like exhaustion.
    @Test
    func theLoadMoreScriptWaitsForTheDocumentToGrow() {
        let source = ChzzkCatalogReader.loadMoreSource
        #expect(source.contains("scrollHeight > startHeight"))
        #expect(source.contains("'grew'"))
        #expect(source.contains("'flat'"))
    }
}
