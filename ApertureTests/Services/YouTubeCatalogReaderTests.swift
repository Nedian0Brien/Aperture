import Foundation
import Testing
@testable import Aperture

/// The suite cannot reach YouTube — it asserts the shape of the injected
/// scripts and the pure Swift around them. That is still worth a lot here: the
/// site is visibly mid-migration from Polymer `ytd-*` renderers to Lit view
/// models, and a selector updated in one place and left stale in another is the
/// failure that hides longest.
///
/// Every hook named below was run against the live signed-in page rather than
/// guessed, and the counts in the comments are what it returned.
@Suite("YouTube feed reader")
struct YouTubeCatalogReaderTests {
    /// The hooks the grid is built on. Measured across 267 tiles on one home
    /// read: id, title and duration on 267; metadata rows on 261; the channel
    /// link on 260.
    @Test("the tile reader uses every measured hook", arguments: [
        "div.ytLockupViewModelHost",
        "content-id-",
        "a.ytLockupMetadataViewModelTitle",
        "a.ytLockupViewModelContentImage",
        "div.ytContentMetadataViewModelMetadataRow",
        "div.ytLockupMetadataViewModelAvatar",
        "a.ytAttributedStringLink",
        "yt-thumbnail-badge-view-model",
        "ytm-shorts-lockup-view-model-v2",
        "ytd-playlist-video-renderer"
    ])
    func tileReaderUsesHook(selector: String) {
        #expect(YouTubeCatalogReader.tileReaderSource.contains(selector))
    }

    /// **`content-id-` is not always a video id.** A mix shelf puts a
    /// 13-character playlist id there — measured on 6 of 267 home tiles, each
    /// with a `list=` in its link. Trusting it blind sends one tile in
    /// forty-five to a video that does not exist.
    @Test("the tile id is checked before it is believed")
    func tileIDIsValidated() {
        let source = YouTubeCatalogReader.tileReaderSource
        #expect(source.contains("function apIsVideoID"))
        #expect(source.contains("/^[A-Za-z0-9_-]{11}$/"))
        // The link is what decides when the class disagrees with it.
        #expect(source.contains("apIsVideoID(declared) ? declared : fromHref"))
        #expect(source.contains("list="))
    }

    @Test("a mix tile decodes as a playlist rather than as a video")
    func mixTileIsAPlaylist() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"visible","sweptTiles":267,
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"1zboL0cmp1c","title":"노영희 가면 벗었다","artwork":null,
            "channel":"정치 읽어주는 여자","channelHref":"/@x","avatar":null,
            "metadata":"조회수 1.7만회 • 1시간 전","duration":"26:55","kind":"video",
            "progress":null,"scopedID":"main:1zboL0cmp1c"},
           {"videoID":"kPsMpODW_00","title":"믹스","artwork":null,
            "channel":"","channelHref":"","avatar":null,
            "metadata":"","duration":"","kind":"playlist",
            "progress":null,"scopedID":"main:kPsMpODW_00"}
         ]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        let tiles = try #require(feed.sections.first?.tiles)
        #expect(tiles.first?.kind == .video)
        #expect(tiles.last?.kind == .playlist)
    }

    /// **The first thing to look at when a feed comes back with three tiles.**
    /// YouTube mounts nothing into a hidden document — measured twice, both
    /// times costing a wrong conclusion before it was noticed — so a read taken
    /// there says nothing about the feed and must be retried rather than drawn.
    @Test("a read taken against a hidden page says so")
    func hiddenReadIsReported() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"hidden","sweptTiles":3,
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"x","artwork":null,"channel":"","channelHref":"",
            "avatar":null,"metadata":"","duration":"","kind":"video","progress":null,
            "scopedID":"main:kPsMpODW_00"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        #expect(feed.wasHidden)
        #expect(feed.visibility == "hidden")
        // Usable and wrong at the same time, which is the whole problem.
        #expect(feed.isUsable)
    }

    @Test("the reader reports what it saw")
    func readerReportsItsOwnState() {
        let source = YouTubeCatalogReader.source
        #expect(source.contains("document.visibilityState"))
        #expect(source.contains("sweptTiles: swept"))
        #expect(source.contains("markup"))
    }

    /// Three shapes across four routes, and reading only the first is what left
    /// the Netflix catalogue covering one tab of six. They are tried in turn
    /// rather than chosen by path, because which route serves which is
    /// YouTube's to change.
    @Test("all three markups are tried", arguments: [
        "LOCKUP", "PLAYLIST_ROW", "SHORTS_LOCKUP"
    ])
    func everyMarkupIsTried(name: String) {
        #expect(YouTubeCatalogReader.source.contains(name))
    }

    /// Only the images are lazy — text arrives for every tile at once, `src` is
    /// filled as a tile nears the viewport. Measured 78 thumbnails and 59
    /// avatars against 267 titles on an unswept page. A placeholder must not be
    /// reported as artwork.
    @Test("a not-yet-loaded image is nothing, not a data URI")
    func placeholderImagesAreDropped() {
        let source = YouTubeCatalogReader.tileReaderSource
        #expect(source.contains("indexOf('data:') === 0"))
        #expect(source.contains("function apImage"))
    }

    /// **The sweep has to reach the bottom, not just wait for the tile count to
    /// settle.** Measured on one home feed: with the plateau check alone the
    /// sweep exited after 2,500px of a 5,472px page and the read came back with
    /// 31 tiles and 19 thumbnails; requiring the bottom as well took the same
    /// feed to 105 tiles and 84 thumbnails. The count going quiet says the page
    /// has stopped producing *here*, not that there is nothing below.
    @Test("the sweep stops only when it is both quiet and at the bottom")
    func sweepMustReachTheBottom() {
        let source = YouTubeCatalogReader.source
        #expect(source.contains("function apAtBottom"))
        #expect(source.contains("quiet >= 2 && wasAtBottom"))
        // The condition this replaced. Coming back would silently cap the feed
        // at whatever had mounted before the first scroll.
        #expect(source.contains("else if (++quiet >= 2) {") == false)
    }

    /// A tile read again on a later pass is upgraded, never replaced — YouTube
    /// recycles a card's element while swapping its contents, and overwriting a
    /// good title with an empty one is how a grid ends up with blank rows.
    @Test("a second sighting fills gaps rather than overwriting")
    func tilesAreUpgradedNotReplaced() {
        let source = YouTubeCatalogReader.source
        #expect(source.contains("if (!held.artwork && tile.artwork)"))
        #expect(source.contains("if (!held.title && tile.title)"))
        #expect(source.contains("function apHarvest"))
        // Harvesting only after the sweep is the shape that loses the artwork,
        // so the sweep has to call it more than once: before the first step,
        // inside the loop, and again once the page is back where it started.
        // Counted rather than matched against surrounding text — an assertion
        // that pins indentation breaks on a reformat and says nothing useful
        // when it does.
        #expect(
            source.components(separatedBy: "apHarvest(store)").count - 1 >= 3,
            "the sweep is not harvesting as it goes"
        )
    }

    /// A tile can appear on more than one shelf. Measured on one home read: 267
    /// tiles, 256 distinct ids — eleven duplicates, which `ForEach` would
    /// collide on.
    @Test("tile identity is scoped to its section")
    func tileIdentityIsScoped() {
        let a = YouTubeCatalogReader.Tile(
            videoID: "kPsMpODW_00", title: "", artwork: nil, channel: "", channelHref: "",
            avatar: nil, metadata: "", duration: "", kind: .video, progress: nil,
            scopedID: "main:kPsMpODW_00"
        )
        let b = YouTubeCatalogReader.Tile(
            videoID: "kPsMpODW_00", title: "", artwork: nil, channel: "", channelHref: "",
            avatar: nil, metadata: "", duration: "", kind: .video, progress: nil,
            scopedID: "shelf-0:kPsMpODW_00"
        )
        #expect(a.id != b.id)
        // The key the store dedupes on, which is also what `scopedID` becomes.
        // Scoping it to the section is what lets the same video appear in a
        // Shorts shelf and in the grid without `ForEach` collapsing the two.
        let source = YouTubeCatalogReader.source
        #expect(source.contains("var key = sectionID + ':' + tile.videoID"))
        #expect(source.contains("store.tiles[key]"))
    }

    /// A channel page serves the same lockups the home feed does — measured 69
    /// of them on `/@kradventurer` — so a channel is the ordinary feed with a
    /// header on top rather than a fourth markup.
    @Test("a channel header decodes on top of an ordinary feed")
    func channelHeaderDecodes() throws {
        let json = #"""
        {"path":"/@kradventurer","markup":"lockup","visibility":"visible",
         "channel":{"name":"모험러의 어드벤처","handle":"@kradventurer",
                    "facts":"구독자 8.66만명•동영상 4천개","avatar":null,"banner":null,
                    "isSubscribed":false},
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"x","kind":"video"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        let channel = try #require(feed.channel)
        #expect(channel.isUsable)
        #expect(channel.handle == "@kradventurer")
        #expect(feed.tileCount == 1)
    }

    /// Every other route has none, and a header that decoded to something
    /// unusable would draw an empty banner over the home feed.
    @Test("an ordinary feed has no channel header")
    func homeHasNoChannelHeader() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"visible",
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"x","kind":"video"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        #expect(feed.channel == nil)
    }

    /// The queue a tile was sitting in travels with it — dropping it is what
    /// made a mix play one video.
    @Test("a tile carries the playlist it came from")
    func tileCarriesPlaylist() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"visible",
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"믹스","kind":"playlist",
            "playlistID":"RDEKMwznANX5A"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        let tile = try #require(feed.sections.first?.tiles.first)
        #expect(tile.playlistID == "RDEKMwznANX5A")
        #expect(YouTubeCatalogReader.tileReaderSource.contains("[?&]list=([A-Za-z0-9_-]+)"))
    }

    /// Shorts are portrait and everything else is not. Measured 720×1280
    /// against 720×404, which one tile shape cannot serve.
    @Test("a Short does not get a landscape tile")
    func shortsAreportrait() {
        #expect(YouTubeCatalogReader.TileKind.short.aspectRatio < 1)
        #expect(YouTubeCatalogReader.TileKind.video.aspectRatio > 1)
        #expect(YouTubeCatalogReader.TileKind.playlist.aspectRatio > 1)
    }

    /// Read off the history route, where YouTube does draw a bar. It states the
    /// fraction two ways depending on the markup — `startPercent` on a lockup,
    /// `percentDurationWatched` on a playlist row — and both are 0–100
    /// integers, so the reader normalises rather than passing either through.
    @Test("a part-watched tile decodes its position")
    func partWatchedTileDecodes() throws {
        let json = #"""
        {"path":"/feed/history","markup":"lockup","visibility":"visible","sweptTiles":98,
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"x","artwork":null,"channel":"c","channelHref":"/@c",
            "avatar":null,"metadata":"조회수 1만회","duration":"14:44","kind":"video",
            "progress":0.41,"scopedID":"main:kPsMpODW_00"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        #expect(feed.sections.first?.tiles.first?.progress == 0.41)
    }

    /// The home and subscriptions feeds draw no bar at all — measured 0 of 22
    /// and 0 of 100 — so a tile without one has to decode rather than fail the
    /// whole read.
    @Test("a tile with no bar still decodes")
    func tileWithoutProgressDecodes() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"visible",
         "sections":[{"id":"main","title":"","tiles":[
           {"videoID":"kPsMpODW_00","title":"x","kind":"video"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        let tile = try #require(feed.sections.first?.tiles.first)
        #expect(tile.progress == nil)
        #expect(tile.channel.isEmpty)
    }

    /// A Shorts shelf is its own section so its heading survives and so the
    /// grid can draw it as a row of portrait tiles rather than folding it in.
    @Test("a shelf of Shorts is a section, not loose tiles")
    func shortsShelfIsItsOwnSection() throws {
        let json = #"""
        {"path":"/","markup":"lockup","visibility":"visible",
         "sections":[
           {"id":"shelf-0","title":"Shorts","tiles":[
             {"videoID":"-ttlO-VtpGQ","title":"x","kind":"short","metadata":"조회수 329만회"}]},
           {"id":"main","title":"","tiles":[
             {"videoID":"kPsMpODW_00","title":"y","kind":"video"}]}]}
        """#
        let feed = try #require(YouTubeCatalogReader.decode(json: json))
        #expect(feed.sections.first?.isShorts == true)
        #expect(feed.sections.last?.isShorts == false)
        #expect(feed.tileCount == 2)
    }

    /// The reader is a fragment interpolated into two raw string literals. A
    /// broken interpolation leaves `apReadLockup` undefined and both scripts
    /// fall into their own catch, returning an empty feed — which looks exactly
    /// like a page that had not rendered.
    @Test("every source inlines the tile reader", arguments: [
        YouTubeCatalogReader.source,
        YouTubeWatchReader.source
    ])
    func sourceInlinesTheReader(source: String) {
        #expect(source.contains("function apReadLockup"))
        #expect(source.contains("\\#(") == false, "the fragment was not interpolated")
    }

    /// A read must not leave the page somewhere the viewer did not put it, and
    /// must not press anything. The sweep scrolls and puts the page back; that
    /// is the whole of what it is allowed to do.
    @Test("a read scrolls and presses nothing")
    func readPressesNothing() {
        let source = YouTubeCatalogReader.source
        #expect(source.contains("window.scrollTo(0, startY)"))
        #expect(source.contains(".click()") == false, "a read presses something")
    }
}
