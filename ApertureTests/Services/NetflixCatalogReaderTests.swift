import Foundation
import Testing
@testable import Aperture

/// These guard the episode reader the way `NetflixPageTreatmentsTests` guards
/// the treatments: they cannot tell you whether Netflix still renders a hook —
/// that needs a signed-in page — but they do catch the failures that compile
/// and fail open.
///
/// Every selector named here was measured against the live modal rather than
/// guessed, which this file's neighbours have paid for before. The payloads
/// below are real: House's first season, read out of the page by the shipped
/// script.
@Suite("Episode reader")
struct NetflixCatalogReaderTests {
    /// The hooks the episode list is built on. A stale one here costs a series
    /// its episodes and reports nothing.
    @Test("the reader uses every measured hook", arguments: [
        "[data-uia=\"episode-selector\"]",
        "[data-uia=\"titleCard--container\"]",
        "[data-uia=\"dropdown-toggle\"]",
        "[data-uia=\"dropdown-menu-item\"]",
        "[data-uia=\"section-expand\"]",
        ".episodeSelector-season-name",
        ".episodeSelector--option",
        ".titleCard-title_index",
        ".titleCard-title_text",
        "progress.titleCard-progress",
        "data-ui-tracking-context"
    ])
    func readerUsesHook(selector: String) {
        #expect(NetflixCatalogReader.episodeReaderSource.contains(selector))
    }

    /// The episode list's progress bar is **not** the browse rows' bar. The
    /// rows draw `.progress-completed` and state the fraction as an inline
    /// width; an episode card draws a real `<progress max="1" value="…">`
    /// inside `.titleCard-imageWrapper`, measured on a part-watched episode of
    /// 김부장. Reading either one with the other's code returns nothing,
    /// silently, and every episode looks untouched.
    @Test("an episode's progress is read as a fraction, not as a width")
    func episodeProgressIsAFraction() {
        let source = NetflixCatalogReader.episodeReaderSource
        #expect(source.contains("progress.titleCard-progress"))
        #expect(source.contains("bar.getAttribute('value')"))
        #expect(source.contains("bar.getAttribute('max')"))
        // The browse rows' hook and the browse rows' way of stating a
        // fraction, neither of which an episode card has. Written as the
        // query rather than as the class name, because the reader's own
        // comment names the class in order to warn about exactly this.
        #expect(source.contains("querySelector('.progress-completed')") == false)
        #expect(source.contains("width:") == false)
    }

    /// Netflix lists an episode before it airs and its own row does nothing
    /// when pressed. Measured on 아파트, where the last three cards carried
    /// `titleCardList--container--notplayable disabled`.
    @Test("an unaired episode is read as unplayable")
    func unairedEpisodeIsNotPlayable() throws {
        #expect(NetflixCatalogReader.episodeReaderSource.contains("notplayable"))

        let json = #"""
        {"ok":true,"episodes":[
          {"id":"1","number":"7","name":"7화","duration":"","synopsis":"","still":null,
           "current":false,"progress":null,"playable":true},
          {"id":"2","number":"8","name":"8화","duration":"","synopsis":"","still":null,
           "current":false,"progress":null,"playable":false}
        ]}
        """#
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: json))
        #expect(list.episodes.first?.isPlayable == true)
        #expect(list.episodes.last?.isPlayable == false)
    }

    /// Netflix says where the viewer got to and nothing else — its stylesheet
    /// carries one per-episode state rule, `.episode-item.current`, and no
    /// watched or seen class anywhere. So "seen" is the app's reading of a bar
    /// that has run out, and where that line sits is the app's own choice.
    @Test("an episode's state comes off its bar", arguments: [
        (nil as Double?, NetflixCatalogReader.Episode.Watched.unstarted),
        (0.0, .unstarted),
        (0.2, .inProgress),
        (0.94, .inProgress),
        (0.95, .finished),
        (1.0, .finished)
    ])
    func watchedStateFromProgress(
        progress: Double?,
        expected: NetflixCatalogReader.Episode.Watched
    ) {
        let episode = NetflixCatalogReader.Episode(
            id: "1", number: "1", name: "", duration: "", synopsis: "",
            still: nil, isCurrent: false, progress: progress, isPlayable: true
        )
        #expect(episode.watched == expected)
    }

    /// A read captured before either field existed still has to decode — and
    /// an episode Netflix drew no bar for is one never started, not a failure.
    @Test("an episode with no bar and no playable flag still decodes")
    func episodeWithoutProgressDecodes() throws {
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: Self.houseSeasonOne))
        let second = try #require(list.episodes.last)
        #expect(second.progress == nil)
        #expect(second.watched == .unstarted)
        // Nothing said means playable. Reading it as unplayable would disable
        // every row of every season read before this field was added.
        #expect(second.isPlayable)
    }

    /// The reader is a fragment interpolated into three raw string literals. A
    /// broken interpolation leaves `apReadEpisodes` undefined and the scripts
    /// fall into their own catch, returning a title with no episodes — which
    /// looks exactly like a film.
    @Test("every source inlines the reader", arguments: [
        NetflixCatalogReader.openTitleSource,
        NetflixCatalogReader.readModalSource,
        NetflixCatalogReader.selectSeasonSource,
        NetflixCatalogReader.expandEpisodesSource
    ])
    func sourceInlinesTheReader(source: String) {
        #expect(source.contains("function apReadEpisodes"))
        #expect(source.contains("await apReadEpisodes("))
        #expect(source.contains("\\#(") == false, "the fragment was not interpolated")
    }

    /// A title is opened two ways and both have to produce the same sheet, so
    /// the fields are read once and shared rather than written twice.
    @Test("both ways in read the modal with the same code", arguments: [
        NetflixCatalogReader.openTitleSource,
        NetflixCatalogReader.readModalSource
    ])
    func bothEntriesShareTheModalReader(source: String) {
        #expect(source.contains("function apReadModal"))
        #expect(source.contains("await apReadModal("))
    }

    /// Pressing a tile is what opens the modal in the browse page. There is
    /// nothing to press on a `/title/<id>` page — the modal is the page — and
    /// a read that clicked something there would be pressing whatever Netflix
    /// happened to put under that selector.
    @Test("only the in-page route presses a tile")
    func onlyTheInPageRoutePresses() {
        #expect(NetflixCatalogReader.openTitleSource.contains("link.click()"))
        // Not "clicks nothing": the shared episode reader still opens and
        // shuts Netflix's season dropdown, which is a read of its own.
        #expect(NetflixCatalogReader.readModalSource.contains("link.click()") == false)
        #expect(NetflixCatalogReader.readModalSource.contains("jbv=") == false)
    }

    /// The offscreen read covers a page load as well as the modal's own
    /// animation, so it waits twice as long before giving up.
    @Test("the offscreen read waits for the load too")
    func offscreenReadWaitsLonger() {
        #expect(NetflixCatalogReader.openTitleSource.contains("apReadModal(6000)"))
        #expect(NetflixCatalogReader.readModalSource.contains("apReadModal(12000)"))
    }

    /// Netflix draws a title's name as artwork wherever it is prominent.
    /// Measured on `/title/<id>`: no `h1` inside the modal, no title metadata
    /// on the page, and `document.title` is just "넷플릭스". The one place it
    /// is plain text is the `<strong>` in the about section's heading — three
    /// section headers, exactly one `<strong>`, holding "하우스" alone.
    @Test("the name is read from the one place it is text")
    func nameComesFromTheAboutHeading() {
        let source = NetflixCatalogReader.modalReaderSource
        #expect(source.contains("h3.previewModal--section-header strong"))
        // The two that look right and are not.
        #expect(source.contains("document.title") == false)
        #expect(source.contains("modal.querySelector('h1')") == false)
    }

    /// Netflix renders ten episodes and keeps the rest behind its own
    /// expander. Pressing it on the viewer's behalf would mean guessing how
    /// many presses are enough, and a guess that is too low truncates a season
    /// with nothing on screen to say so. The reader only reports the button;
    /// `expandEpisodesSource` is the only thing that presses it, once.
    @Test("the reader reports the expander rather than pressing it")
    func readerDoesNotExpandOnItsOwn() {
        let source = NetflixCatalogReader.episodeReaderSource
        // The season dropdown is the only thing a read is allowed to touch,
        // and it opens and closes it again. Anything else means a read is
        // changing what the page shows.
        #expect(
            source.components(separatedBy: ".click()").count
                == source.components(separatedBy: "toggle.click()").count,
            "a read presses something other than Netflix's season dropdown"
        )
        #expect(source
            .contains("read.canExpand = !!section.querySelector('[data-uia=\"section-expand\"]')"))
    }

    /// One press per press. A loop here would be the same guess about how many
    /// presses are enough, in another shape.
    @Test("expanding presses Netflix's button once")
    func expandingPressesOnce() {
        let source = NetflixCatalogReader.expandEpisodesSource
        #expect(source.components(separatedBy: "more.click()").count == 2)
    }

    /// "함께 시청된 콘텐츠" uses the same card markup as an episode. Reading the
    /// modal whole returned 14 cards where the season had 10, so every card
    /// query has to be scoped to the episode selector.
    @Test("cards are only ever read inside the episode selector")
    func cardsAreScopedToTheSelector() {
        #expect(
            NetflixCatalogReader.episodeReaderSource
                .contains("document.querySelectorAll('[data-uia=\"titleCard--container\"]')") == false,
            "an unscoped card query also picks up the trailers and the related row"
        )
        #expect(NetflixCatalogReader.episodeReaderSource
            .contains("section.querySelectorAll('[data-uia=\"titleCard--container\"]')"))
    }

    /// Netflix's season menu is not in the DOM until it is open — measured at
    /// zero items closed against four open — so the reader has to open it, and
    /// having opened it, put it back.
    @Test("listing the seasons opens and closes Netflix's own menu")
    func seasonsAreReadThroughTheDropdown() {
        let source = NetflixCatalogReader.episodeReaderSource
        #expect(source.contains("aria-expanded"))
        #expect(source.contains("toggle.click()"))
    }

    /// A season's episodes are read straight off the page Netflix rendered.
    @Test("a real read decodes")
    func decodesAMeasuredRead() throws {
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: Self.houseSeasonOne))

        #expect(list.label == "시즌 1")
        #expect(list.seasons.count == 3)
        #expect(list.seasons.first?.name == "시즌 1")
        #expect(list.seasons.first?.episodeCount == "22개 에피소드")

        #expect(list.episodes.count == 2)
        let first = try #require(list.episodes.first)
        // Netflix's id for the episode, not for the series — the id
        // `/watch/<id>` takes.
        #expect(first.id == "70274490")
        #expect(first.number == "1")
        #expect(first.name == "파일럿")
        #expect(first.duration == "44분")
        #expect(first.still?.host == "occ-0-3683-993.1.nflxso.net")
        #expect(first.isCurrent)
        #expect(list.episodes.last?.isCurrent == false)

        // Netflix's expander was still under the list, so the sheet offers
        // "회차 더 보기" rather than presenting ten as the whole season.
        #expect(list.canExpand)
    }

    /// A page that never mentions the expander is a season that is all there,
    /// not one whose end is unknown.
    @Test("a read with no expander offers nothing more")
    func missingExpanderMeansNoMore() throws {
        let json = #"{"ok":true,"seasonLabel":"시즌 1","seasons":[],"episodes":[]}"#
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: json))
        #expect(list.canExpand == false)
    }

    /// A season's own index in Netflix's menu is what selecting it sends back,
    /// and the menu ends with a "전체 회차 표시" mode that is not a season. The
    /// indices therefore have to survive decoding as Netflix gave them.
    @Test("season indices are Netflix's menu positions")
    func seasonIndicesAreMenuPositions() throws {
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: Self.houseSeasonOne))
        #expect(list.seasons.map(\.id) == [0, 1, 2])
    }

    /// `openTitle` runs this over every title it reads, film or series.
    @Test("a film decodes to no episodes rather than to nothing")
    func filmDecodesEmpty() throws {
        let json = #"{"ok":true,"synopsis":"…","seasonLabel":"","seasons":[],"episodes":[]}"#
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: json))
        #expect(list.episodes.isEmpty)
        #expect(list.seasons.isEmpty)
        #expect(list.label.isEmpty)
    }

    /// A season change that could not be made must not empty the list that is
    /// on screen.
    @Test("a refused season change decodes to nothing at all", arguments: [
        #"{"ok":false,"reason":"season is gone"}"#,
        "not json at all"
    ])
    func refusedSeasonChangeIsNil(json: String) {
        #expect(NetflixCatalogReader.decodeEpisodes(json: json) == nil)
    }

    /// Netflix serves three list markups at once and the reader takes all
    /// three. Reading only the carousel is what left the native catalogue
    /// covering `/browse` and nothing else.
    @Test("the catalogue reader knows all three of Netflix's list markups", arguments: [
        // The /browse carousel.
        "[data-uia^=\"carousel-row-section\"]",
        // The legacy lolomo rows still serving Series, Films, New & Hot and
        // My List.
        ".lolomoRow",
        "[data-uia=\"title-card-container\"]",
        "h2.rowTitle",
        // Search, which has no rows at all.
        "[data-uia=\"gallery\"] a[href*=\"jbv=\"]"
    ])
    func readerKnowsMarkup(selector: String) {
        #expect(NetflixCatalogReader.source.contains(selector))
    }

    /// A legacy row's pager is `.handleNext` and it settles slower than the
    /// carousel's — measured at nothing new after 900ms and five new tiles by
    /// 2.4s. Reading at the carousel's timing reported the row exhausted on
    /// its first press.
    @Test("paging waits for whichever pager it found")
    func pagingWaitsPerMarkup() {
        let source = NetflixCatalogReader.extendRowSource
        #expect(source.contains("carousel-right-button"))
        #expect(source.contains(".handleNext"))
        #expect(source.contains("settle: 900"))
        #expect(source.contains("settle: 1600"))
        #expect(source.contains("await sleep(forward.settle)"))
    }

    /// A legacy row has no `data-uia` anywhere on it, so the reader names it
    /// by position and paging one has to resolve that name the same way.
    @Test("a legacy row is addressed by position")
    func legacyRowIsAddressedByPosition() {
        #expect(NetflixCatalogReader.source.contains("'lolomo-row-' + index"))
        #expect(NetflixCatalogReader.extendRowSource.contains("id.indexOf('lolomo-row-') === 0"))
    }

    /// Netflix fills the modal in more than one pass, and on device the
    /// episode selector arrived after the synopsis — so a read timed to the
    /// synopsis returned a series with no episodes at all. What it saw has to
    /// come back with the read, or an empty list cannot be told apart from a
    /// film.
    @Test("what the episode read saw comes back with it")
    func theReadReportsWhatItSaw() throws {
        let reader = NetflixCatalogReader.episodeReaderSource
        #expect(reader.contains("function apAwaitEpisodeSelector"))
        #expect(reader.contains("read.sawSelector"))
        // The first device log said "selector absent after 0ms" for a title
        // that had just read ten episodes, because the modal read dropped
        // these two on the way out.
        #expect(NetflixCatalogReader.modalReaderSource.contains("out.sawSelector = series.sawSelector"))
        #expect(NetflixCatalogReader.modalReaderSource.contains("out.episodeWaitMs = series.episodeWaitMs"))

        let list = try #require(NetflixCatalogReader.decodeEpisodes(
            json: #"{"ok":true,"episodes":[],"seasons":[],"episodeWaitMs":900,"sawSelector":true}"#
        ))
        #expect(list.waitedMs == 900)
        #expect(list.sawSelector)
    }

    /// A film must not pay the whole wait. Netflix renders `about-container`
    /// at the bottom of the modal, so a modal that has one and still has no
    /// selector has finished rendering without one.
    @Test("the wait ends early on a film")
    func waitEndsEarlyOnAFilm() {
        let reader = NetflixCatalogReader.episodeReaderSource
        #expect(reader.contains("[data-uia=\"about-container\"]"))
        #expect(reader.contains("settled >= 5"))
    }

    /// The chooser and the catalogue share the `/browse` path, so telling them
    /// apart is the page's job rather than the route's.
    @Test("the browse probe reports the profile chooser")
    func browseProbeReportsTheChooser() throws {
        #expect(NetflixCatalogReader.browseStateSource.contains("profile-choices-page"))
        let state = try #require(
            NetflixCatalogReader.decodeBrowseState(json: #"{"chooser":true,"rows":0}"#)
        )
        #expect(state.chooser)
        #expect(state.rows == 0)
    }

    /// Read off a legacy Continue Watching row. The carousel marks a card
    /// `progress-card` and draws no bar, which is why a half-watched title
    /// used to look untouched.
    @Test("a part-watched tile decodes its position")
    func partWatchedTileDecodes() throws {
        let json = #"""
        {"path":"/browse/genre/34399","rows":[{"id":"lolomo-row-2","title":"시청 중인 콘텐츠",
          "tiles":[{"jbv":"81055822","title":"스파이더맨: 파 프롬 홈","artwork":null,
                    "kind":"progress-card","progress":0.31},
                   {"jbv":"82769328","title":"넘버원","artwork":null,
                    "kind":"progress-card","progress":0.24}]}]}
        """#
        let catalogue = try #require(NetflixCatalogReader.decode(json: json))
        let tiles = try #require(catalogue.rows.first?.tiles)
        #expect(tiles.first?.progress == 0.31)
        #expect(tiles.first?.kind == .progress)
        #expect(tiles.last?.progress == 0.24)
    }

    /// Netflix draws no bar on a title never started, and a tile without one
    /// must decode rather than fail the whole read.
    @Test("a tile with no progress still decodes")
    func tileWithoutProgressDecodes() throws {
        let json = #"""
        {"path":"/browse","rows":[{"id":"carousel-row-section-0","title":"오늘의 콘텐츠",
          "tiles":[{"jbv":"80013270","title":"맥스","artwork":null,"kind":"standard-card"}]}]}
        """#
        let catalogue = try #require(NetflixCatalogReader.decode(json: json))
        #expect(catalogue.rows.first?.tiles.first?.progress == nil)
    }

    /// A tile read on the first pass and the same tile paged in later have to
    /// report the same position, so both take it from one fragment. A copy in
    /// each source is exactly the stale-in-one-place failure these tests are
    /// for — and the old copy in `extendRowSource` read only inline widths,
    /// so a carousel tile lost its bar the moment its row was paged.
    @Test("both readers share one progress reader", arguments: [
        NetflixCatalogReader.source,
        NetflixCatalogReader.extendRowSource
    ])
    func sourcesShareTheProgressReader(source: String) {
        #expect(source.contains("function barFraction"))
        #expect(source.contains("function tileProgress"))
        #expect(source.contains("tileProgress("))
        #expect(source.contains("\\#(") == false, "the fragment was not interpolated")
        // The hand-rolled copies these replaced. Either one coming back means
        // one markup is being read and the other quietly is not.
        #expect(source.contains("function lolomoProgress") == false)
        #expect(source.contains("function carouselProgress") == false)
    }

    /// Netflix states the same fraction two ways, and the app had been reading
    /// only one of them. The legacy rows write `style="width: 33%"` on
    /// `.progress-completed`; the carousel draws the same fill and sizes it
    /// from CSS with no style attribute at all. Measured with both markups
    /// open on one account, and they agree — `width: 33%` on the legacy row
    /// against 61.70px of a 186.97px track on the carousel, the same title.
    @Test("the fraction is read both ways Netflix states it")
    func progressReadBothWays() {
        let source = NetflixCatalogReader.progressReaderSource
        #expect(source.contains("width:\\s*([\\d.]+)%"))
        #expect(source.contains("getComputedStyle(fill).width"))
        #expect(source.contains("getComputedStyle(track).width"))
    }

    /// The carousel's bar is outside the tile's card, so reaching it means
    /// climbing — and climbing one step too far reaches the scroller, where
    /// the next bar along belongs to a different title. A neighbour's position
    /// under this artwork would be wrong in the most plausible-looking way
    /// there is, so the walk stops at the first subtree holding a second link.
    @Test("the climb to the bar cannot reach a neighbour's")
    func progressWalkIsGuarded() {
        let source = NetflixCatalogReader.progressReaderSource
        #expect(source.contains("node.querySelectorAll('a[href]').length > 1"))
        #expect(source.contains("return null"))
        // Bounded as well as guarded: a page that nests differently must run
        // out of steps rather than climb to the document.
        #expect(source.contains("up < 5"))
    }

    /// Search is one flat grid, so it is drawn as one rather than as a row of
    /// forty-eight nobody reaches the end of.
    @Test("the search gallery is a grid, and a row is not")
    func galleryIsAGrid() throws {
        let gallery = NetflixCatalogReader.Row(
            id: NetflixCatalogReader.Row.galleryID, title: "", tiles: []
        )
        let row = NetflixCatalogReader.Row(id: "lolomo-row-0", title: "SF", tiles: [])
        #expect(gallery.isGrid)
        #expect(row.isGrid == false)
    }

    /// "함께 시청된 콘텐츠" and "예고편 및 다른 영상" use the same
    /// `titleCard--container` an episode does — which is why the episode
    /// reader has to be scoped to the selector, and why these can reuse it.
    @Test("the modal's other two card sections are read", arguments: [
        "[data-uia=\"trailersAndMore--container\"] [data-uia=\"titleCard--container\"]",
        "[data-uia=\"titleGroup--container\"] [data-uia=\"titleCard--container\"]",
        "[data-uia=\"thumbs-rate-button\"]"
    ])
    func modalReaderReadsSection(selector: String) {
        #expect(NetflixCatalogReader.modalReaderSource.contains(selector))
    }

    /// Read off 김부장's modal. A related title has **no name** — measured,
    /// there is no `titleCard-title_text` on one at all — where a trailer has
    /// one and nothing else.
    @Test("a measured read of the modal's bottom half decodes")
    func decodesMeasuredExtras() throws {
        let extras = try #require(NetflixCatalogReader.decodeExtras(json: Self.kimExtras))

        #expect(extras.trailers.count == 2)
        #expect(extras.trailers.first?.id == "82842579")
        #expect(extras.trailers.first?.name == "티저 예고편: 김부장")

        #expect(extras.related.count == 2)
        let first = try #require(extras.related.first)
        #expect(first.id == "83103066")
        // Document order, which puts the kind before the year.
        #expect(first.facts == "에피소드 1개 · 2026 · 15+")
        #expect(first.synopsis.isEmpty == false)
        #expect(extras.canRate)
    }

    /// Netflix reports a rating through the icon it draws, not through
    /// `aria-pressed` — every popover button was measured without one. Only
    /// the unrated icon has been seen on a real account; anything
    /// unrecognised has to mean unrated rather than crash the read.
    @Test("a rating is read from Netflix's icon", arguments: [
        ("ThumbsUpMedium", NetflixCatalogReader.Rating.none),
        ("ThumbsUpFillMedium", .up),
        ("ThumbsDownFillMedium", .down),
        ("ThumbsUpDoubleFillMedium", .wayUp),
        ("SomethingElseEntirely", .none)
    ])
    func ratingFromIcon(icon: String, expected: NetflixCatalogReader.Rating) {
        #expect(NetflixCatalogReader.Rating(icon: icon) == expected)
    }

    @Test("an absent rating button reads as unrated")
    func absentRatingButtonIsUnrated() {
        #expect(NetflixCatalogReader.Rating(icon: nil) == .none)
        #expect(NetflixCatalogReader.Rating.none.buttonName == nil)
    }

    /// Netflix's own three, by its own names.
    @Test("rating presses Netflix's own buttons", arguments: [
        NetflixCatalogReader.Rating.down,
        .up,
        .wayUp
    ])
    func ratingPressesNetflixButtons(rating: NetflixCatalogReader.Rating) throws {
        let name = try #require(rating.buttonName)
        #expect(NetflixCatalogReader.rateSource.contains("thumbs-rate-button"))
        #expect(["thumbs-down-button", "thumbs-up-button", "thumbs-wayup-button"].contains(name))
    }

    /// The genre menu is not in the DOM until it is open — measured at zero on
    /// a fresh load with `aria-expanded="false"` — and pressing the label
    /// again does *not* close it, which is where it differs from the season
    /// dropdown. A body click does.
    @Test("genres are read through Netflix's own dropdown")
    func genresComeFromTheDropdown() {
        let source = NetflixCatalogReader.readGenresSource
        #expect(source.contains(".subgenres"))
        #expect(source.contains("aria-expanded"))
        #expect(source.contains("document.body.dispatchEvent"))
        // Scoped: the page's own nav also carries /browse/genre/ links for
        // 시리즈 and 영화, and reading the document whole returned those too.
        #expect(source.contains("box.querySelectorAll('a[href*=\"/browse/genre/\"]')"))
        #expect(source.contains("document.querySelectorAll('a[href*=\"/browse/genre/\"]')") == false)
    }

    /// Measured under 영화: 21 entries, none of them the two the app had
    /// hardcoded.
    @Test("a measured genre read decodes")
    func decodesMeasuredGenres() throws {
        let json = #"""
        {"current":"영화","genres":[
          {"id":"5685","name":"한국"},
          {"id":"1159493","name":"미국 영화"},
          {"id":"8883","name":"로맨스"}
        ]}
        """#
        let list = try #require(NetflixCatalogReader.decodeGenres(json: json))
        #expect(list.current == "영화")
        #expect(list.genres.count == 3)
        #expect(list.genres.first?.id == "5685")
        #expect(list.genres.map(\.id).contains("34399") == false)
    }

    /// The three states the sheet has to tell apart, in one read. Netflix
    /// marks the episode it would resume `current` and hangs a bar on it; the
    /// ones never started carry no bar at all.
    @Test("a part-watched season decodes its three states")
    func partWatchedSeasonDecodes() throws {
        let list = try #require(NetflixCatalogReader.decodeEpisodes(json: Self.kimSeason))

        let first = try #require(list.episodes.first)
        #expect(first.id == "82682360")
        #expect(first.isCurrent)
        #expect(first.watched == .inProgress)

        let second = try #require(list.episodes.last)
        #expect(second.isCurrent == false)
        // No bar rather than a bar at zero, which is the distinction the
        // sheet draws "아직 안 본 회차" from.
        #expect(second.progress == nil)
        #expect(second.watched == .unstarted)
    }

    /// 김부장's first two episodes, as the shipped reader returned them from
    /// the live page. The position is rounded — it is a real viewer's, and
    /// this file is committed.
    private static let kimSeason = #"""
    {
      "ok": true,
      "canExpand": true,
      "seasonLabel": "리미티드 시리즈",
      "seasons": [],
      "episodes": [
        {
          "id": "82682360",
          "number": "1",
          "name": "1화",
          "duration": "1시간 7분",
          "synopsis": "평범한 회사원이자 가장으로 살아가는 김부장.",
          "still": "https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/x.webp",
          "current": true,
          "progress": 0.2,
          "playable": true
        },
        {
          "id": "82682361",
          "number": "2",
          "name": "2화",
          "duration": "1시간 1분",
          "synopsis": "민지의 행방을 찾으려 미친 듯이 돌진하는 김부장.",
          "still": null,
          "current": false,
          "progress": null,
          "playable": true
        }
      ]
    }
    """#

    private static let kimExtras = #"""
    {
      "ok": true,
      "canRate": true,
      "ratingIcon": "ThumbsUpMedium",
      "trailers": [
        { "id": "82842579", "name": "티저 예고편: 김부장",
          "still": "https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/x.webp" },
        { "id": "82842580", "name": "예고편: 김부장", "still": null }
      ],
      "related": [
        { "id": "83103066", "still": null,
          "synopsis": "《김부장》의 비하인드 스토리. 주요 캐릭터와 제작 과정을 들여다본다.",
          "facts": "에피소드 1개 · 2026 · 15+" },
        { "id": "82682338", "still": null,
          "synopsis": "전직 특수 요원이라는 과거를 지우고 평범하게 살아간다.",
          "facts": "리미티드 시리즈 · 2026 · 15+" }
      ]
    }
    """#

    /// Trimmed to two episodes and three seasons; otherwise exactly what the
    /// page returned for House.
    private static let houseSeasonOne = #"""
    {
      "ok": true,
      "canExpand": true,
      "seasonLabel": "시즌 1",
      "seasons": [
        { "index": 0, "name": "시즌 1", "episodes": "22개 에피소드" },
        { "index": 1, "name": "시즌 2", "episodes": "24개 에피소드" },
        { "index": 2, "name": "시즌 3", "episodes": "24개 에피소드" }
      ],
      "episodes": [
        {
          "id": "70274490",
          "number": "1",
          "name": "파일럿",
          "duration": "44분",
          "synopsis": "그레고리 하우스 박사와 그의 엘리트 진단팀이 유치원 교사의 병을 파헤친다.",
          "still": "https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/9pS1daC2n6UGc3dUogvWIPMR_OU/AAAABag.webp?r=378",
          "current": true
        },
        {
          "id": "70274491",
          "number": "2",
          "name": "부성",
          "duration": "43분",
          "synopsis": "환각에 시달리는 10대 운동선수의 사례를 맡는다.",
          "still": null,
          "current": false
        }
      ]
    }
    """#
}
