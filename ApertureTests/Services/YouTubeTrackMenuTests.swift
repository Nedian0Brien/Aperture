import Foundation
import Testing
@testable import Aperture

@Suite("YouTube track menus")
struct YouTubeTrackMenuTests {
    /// **The captions module is not in the page until something asks for it.**
    /// Measured on a fresh watch page: `getOptions()` answered `['ad', 'remote']`
    /// and `getOption('captions', 'tracklist')` was `undefined`. After
    /// `loadModule('captions')` the same call returned the tracks. Dropping the
    /// load leaves the menu permanently empty and nothing says why.
    @Test("the captions module is loaded before it is read", arguments: [
        YouTubePlayerAPI.trackMenuSource,
        YouTubePlayerAPI.selectCaptionSource(index: 0)
    ])
    func captionsModuleIsLoaded(source: String) {
        #expect(source.contains("loadModule('captions')"))
    }

    /// Off is an empty object. Measured: the caption segments leave the page
    /// and YouTube's own subtitles button drops to `aria-pressed="false"`.
    @Test("subtitles are turned off with an empty track")
    func captionsOffIsAnEmptyObject() {
        #expect(YouTubePlayerAPI.disableCaptionsSource.contains("setOption('captions', 'track', {})"))
    }

    /// Setting a track means handing back one of the objects YouTube gave. A
    /// synthesised `{languageCode: 'ko'}` is not that object, so the source
    /// re-reads the list and indexes into it.
    @Test("a caption track is chosen by position in YouTube's own list")
    func captionSelectedByIndex() {
        let source = YouTubePlayerAPI.selectCaptionSource(index: 2)
        #expect(source.contains("getOption('captions', 'tracklist')"))
        #expect(source.contains("list[2]"))
        #expect(source.contains("languageCode") == false, "a track object is being synthesised")
    }

    /// Quality comes from `getAvailableQualityData()`, which carries the label
    /// a viewer recognises and `isPlayable`. `getAvailableQualityLevels()` has
    /// neither.
    @Test("quality is read with its labels and playability")
    func qualityUsesTheRicherCall() {
        let source = YouTubePlayerAPI.trackMenuSource
        #expect(source.contains("getAvailableQualityData"))
        #expect(source.contains("isPlayable"))
    }

    /// **Measured false on "1080p Premium"** for a non-Premium account, listed
    /// beside a playable "1080p" at the same `hd1080` level. Offering it would
    /// be a menu row that does nothing and an upsell this app has no business
    /// drawing.
    @Test("an unplayable level never reaches the menu")
    func unplayableQualityIsDropped() throws {
        let json = #"""
        {"ok":true,"captions":[],"audio":[],"rates":[1],
         "qualities":[
           {"level":"hd1080","label":"1080p Premium","isPlayable":false},
           {"level":"hd1080","label":"1080p","isPlayable":true},
           {"level":"medium","label":"360p","isPlayable":true}],
         "selectedCaption":null,"selectedAudio":null,"selectedQuality":"hd1080","rate":1}
        """#
        let menus = try #require(YouTubeTrackMenu.decode(json: json))
        #expect(menus.qualities.count == 2)
        #expect(menus.qualities.contains { $0.label == "1080p Premium" } == false)
    }

    /// A real read, as the player returned it: one manual Korean track, the
    /// levels a 1080p upload offers, and YouTube's eight speeds.
    @Test("a measured menu read decodes")
    func measuredMenuDecodes() throws {
        let json = #"""
        {"ok":true,
         "captions":[{"index":0,"name":"한국어","languageCode":"ko","isAutomatic":false}],
         "audio":[],
         "qualities":[
           {"level":"hd1080","label":"1080p","isPlayable":true},
           {"level":"hd720","label":"720p","isPlayable":true},
           {"level":"medium","label":"360p","isPlayable":true}],
         "rates":[0.25,0.5,0.75,1,1.25,1.5,1.75,2],
         "selectedCaption":0,"selectedAudio":null,"selectedQuality":"hd1080","rate":1}
        """#
        let menus = try #require(YouTubeTrackMenu.decode(json: json))
        #expect(menus.captions.count == 1)
        #expect(menus.captions.first?.name == "한국어")
        #expect(menus.captions.first?.isAutomatic == false)
        #expect(menus.selectedCaption == 0)
        #expect(menus.rates.count == 8)
        #expect(menus.selectedQuality == "hd1080")
        #expect(menus.isEmpty == false)
    }

    /// Subtitles off is `selectedCaption == nil`, which is a real state rather
    /// than a failed read — YouTube reports it as an empty object.
    @Test("subtitles off decodes as no selection")
    func offDecodesAsNoSelection() throws {
        let json = #"""
        {"ok":true,"captions":[{"index":0,"name":"한국어","languageCode":"ko","isAutomatic":false}],
         "audio":[],"qualities":[],"rates":[],
         "selectedCaption":null,"selectedAudio":null,"selectedQuality":"","rate":1}
        """#
        let menus = try #require(YouTubeTrackMenu.decode(json: json))
        #expect(menus.selectedCaption == nil)
        #expect(menus.captions.isEmpty == false)
    }

    /// A player that could not be reached leaves the menus empty, and empty is
    /// what stops the transport drawing controls that would do nothing.
    @Test("an empty read is representable")
    func emptyMenusAreRepresentable() {
        #expect(YouTubeTrackMenu.Menus().isEmpty)
    }
}
