import Foundation
import Testing
@testable import Aperture

struct ChzzkPlayerSettingsTests {
    // MARK: - Why the page's menu at all

    /// Quality and subtitles are read out of the site's own pane because neither
    /// is reachable any other way: Safari picks HLS variants itself and exposes
    /// no level list, and the site draws captions into a `div` rather than as
    /// text tracks — measured `video.textTracks.length == 0`.
    ///
    /// The pane is hidden by the treatments, and measured to still build and
    /// still click while hidden. So the driver has to open it, read or press,
    /// and close it again.
    @Test
    func drivesTheSitesOwnPaneAndPutsItBack() {
        let source = ChzzkPlayerSettings.readSource
        #expect(source.contains(".pzp-pc__setting-button"))
        #expect(source.contains("quality-pane"))
        #expect(source.contains("subtitle-pane"))
        // Opened and closed: leaving it open would raise the site's UI under
        // the app's transport.
        #expect(source.components(separatedBy: "button.click()").count - 1 >= 2)
    }

    /// Measured item shape: `li.pzp-ui-setting-quality-item`, with no inner
    /// button — so the row itself is what gets clicked.
    @Test
    func readsQualityItemsAsListRows() {
        #expect(ChzzkPlayerSettings.Kind.quality.itemSelector.contains("li"))
        #expect(ChzzkPlayerSettings.Kind.quality.itemSelector.contains("quality-item"))
    }

    /// The label is matched exactly as it was read back, rather than parsed into
    /// parts the site would then have to reassemble the same way —
    /// "1080p(Source) HD 60fps" has no reliable structure.
    @Test
    func selectsByTheExactLabelItRead() {
        let script = ChzzkPlayerSettings.selectSource(kind: .quality, label: "1080p(Source) HD 60fps")
        #expect(script.contains(#""1080p(Source) HD 60fps""#))
        #expect(script.contains("apVisible(nodes[i]) === wanted"))
    }

    /// A label with a quote or a backslash must not be able to break out of the
    /// script — the same class of bug that a backtick in a CSS comment already
    /// caused once in this file's sibling.
    @Test
    func labelsAreEncodedNotInterpolatedRaw() {
        let script = ChzzkPlayerSettings.selectSource(kind: .subtitle, label: #"a"b\c"#)
        #expect(script.contains(#"var wanted = "a\"b\\c""#))
    }

    // MARK: - Decoding

    @Test
    func decodesAMeasuredRead() throws {
        let json = #"""
        {"ok":true,
         "qualities":["1080p(Source) HD 60fps","720p HD","480p"],
         "currentQuality":"1080p(Source) HD 60fps",
         "subtitles":["Subtitles Off","한국어"],
         "currentSubtitle":"Subtitles Off"}
        """#
        let options = try #require(ChzzkPlayerSettings.Options(json: json))
        #expect(options.qualities.count == 3)
        #expect(options.currentQuality == "1080p(Source) HD 60fps")
        #expect(options.hasQualities)
        #expect(options.hasSubtitles)
    }

    /// **A stream with no captions still returns one entry** — measured on a
    /// live esports broadcast, the pane read back exactly `["Subtitles Off"]`.
    /// One entry is not a choice, and offering a picker with a single disabled
    /// option would suggest the read had failed.
    @Test
    func aLoneSubtitlesOffEntryIsNotAChoice() throws {
        let json = #"{"ok":true,"qualities":["720p"],"subtitles":["Subtitles Off"]}"#
        let options = try #require(ChzzkPlayerSettings.Options(json: json))
        #expect(options.hasSubtitles == false)
        #expect(options.hasQualities)
    }

    @Test(arguments: [#"{"ok":false}"#, "not json", ""])
    func refusedReadsDecodeToNothing(_ raw: String) {
        #expect(ChzzkPlayerSettings.Options(json: raw) == nil)
    }

    @Test
    func anEmptyReadOffersNothingRatherThanGuessing() {
        let options = ChzzkPlayerSettings.Options()
        #expect(options.hasQualities == false)
        #expect(options.hasSubtitles == false)
    }
}
