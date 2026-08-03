import Foundation
import Testing
@testable import Aperture

@Suite("YouTube Shorts")
struct YouTubeShortsReaderTests {
    /// **There is no `is-active` reel to scope to.** Measured on a Shorts page:
    /// exactly one `ytd-reel-video-renderer`, carrying `id="reel-video-renderer"`
    /// and a handful of layout flags — no `is-active` anywhere. An earlier
    /// version scoped through that selector, matched nothing on every page it
    /// ran on, and was right only because of its fallback.
    @Test("nothing scopes through a reel attribute that does not exist", arguments: [
        YouTubeShortsReader.source,
        YouTubePlayerAPI.stateSource
    ])
    func noPhantomReelScoping(source: String) {
        #expect(source.contains("is-active") == false)
    }

    /// Paging is YouTube's own control pressed in the page — the app does not
    /// choose what comes next. Measured: the down button moved the route from
    /// one `/shorts/<id>` to another.
    @Test("paging presses YouTube's own navigation", arguments: [true, false])
    func pagingPressesYouTubesControl(next: Bool) {
        let source = YouTubeShortsReader.paginateSource(next: next)
        let expected = next ? "#navigation-button-down button" : "#navigation-button-up button"
        #expect(source.contains(expected))
        #expect(source.contains("button.click()"))
        // YouTube routes client-side, so the URL moving is the only signal the
        // press took — there is no navigation callback to wait on.
        #expect(source.contains("location.pathname !== was"))
    }

    /// The channel link on a Short addresses the channel's Shorts tab. A tap
    /// should land on the channel.
    @Test("the channel link is trimmed to the channel itself")
    func channelHrefIsTrimmed() {
        #expect(YouTubeShortsReader.source
            .contains("replace(/\\/(shorts|videos|streams|playlists)$/, '')"))
    }

    /// A real read, as the page returned it.
    @Test("a measured Short decodes")
    func shortDecodes() throws {
        let json = #"""
        {"ok":true,"videoID":"ZHjtmMk2Gl4","title":"삼성이 인수한 사기급 스피커의 실체",
         "channel":"@진짜잠깐만","channelHref":"/@진짜잠깐만",
         "likes":"다른 사용자 9.1만명과 함께 이 동영상에 좋아요 표시","isLiked":false,
         "hasNext":true,"hasPrevious":true}
        """#
        let short = try #require(YouTubeShortsReader.decode(json: json))
        #expect(short.isUsable)
        #expect(short.videoID == "ZHjtmMk2Gl4")
        #expect(short.channelHref == "/@진짜잠깐만")
        #expect(short.hasNext)
    }

    @Test("a refused read decodes to nothing", arguments: [
        #"{"ok":false,"reason":"boom"}"#,
        "not json"
    ])
    func refusedReadIsNil(json: String) {
        #expect(YouTubeShortsReader.decode(json: json) == nil)
    }

    /// **A tap on the picture arrives through the page, not through SwiftUI.**
    /// A gesture laid over a `WKWebView` is not reliably delivered — the web
    /// view claims the touch for its own recognisers — which is why the Netflix
    /// side moved to a bridge and why this one starts there.
    @Test("the surface tap is a page bridge and leaves YouTube's chrome alone")
    func surfaceTapIsNarrow() {
        let source = YouTubeSurfaceTap.source
        #expect(source.contains("video, .html5-video-container"))
        // **Capture phase, and this test used to assert the opposite.**
        //
        // It was written when the listener was on the bubble phase, and stayed
        // behind when that turned out not to work: a press on the picture still
        // reached YouTube's own handler and toggled playback, so a tap meant to
        // raise the app's transport paused the video instead. Taking the event
        // in the capture phase is what leaves this app as the only thing that
        // responds to a press.
        #expect(source.contains("}, true)"))
        // An ad stands the whole thing down. Its skip control, its countdown
        // and the advertiser's link are YouTube's to handle.
        #expect(source.contains("adShowing()"))
        #expect(source.contains("fail open"))
    }

    /// A drag is taken as well as a tap, and only the moves are.
    ///
    /// YouTube has its own swipe-down on a touch device — it collapses the
    /// video into `ytd-miniplayer` — and this app has one too, so one gesture
    /// was doing both. Stopping the moves kills YouTube's recogniser;
    /// `pointerdown`, `pointerup` and the click they produce are left alone,
    /// because taking those would take the tap with them.
    @Test
    func dragsOnThePictureDoNotReachYouTube() {
        let source = YouTubeSurfaceTap.source
        #expect(source.contains("pointermove"))
        #expect(source.contains("touchmove"))
        #expect(source.contains("stopImmediatePropagation"))
        // Not the presses themselves.
        #expect(source.contains("'pointerdown'") == false)
    }
}
