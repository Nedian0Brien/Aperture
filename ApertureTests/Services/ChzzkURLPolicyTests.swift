import Foundation
import Testing
@testable import Aperture

struct ChzzkURLPolicyTests {
    // MARK: - Host allowlist

    @Test
    func allowsTheContentHostAndNaverSignInOnly() {
        #expect(ChzzkURLPolicy.allowsInApp(URL(string: "https://chzzk.naver.com/")!))
        #expect(ChzzkURLPolicy.allowsInApp(URL(string: "https://nid.naver.com/nidlogin.login")!))
        #expect(ChzzkURLPolicy.allowsInApp(URL(string: "about:blank")!))
    }

    /// The rest of the portal stays out: admitting `naver.com` wholesale would
    /// turn a stray link into a mail or shopping session inside a video app.
    @Test(arguments: [
        "https://www.naver.com",
        "https://naver.com",
        "https://mail.naver.com",
        "https://game.naver.com/lounge",
        "https://api.chzzk.naver.com/service/v2/channels",
        "https://example.com"
    ])
    func keepsTheRestOfNaverOutOfTheWindow(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.allowsInApp(url) == false)
    }

    /// Suffix matching on the host would let `chzzk.naver.com.example.org`
    /// through — the classic look-alike. The allowlist is exact.
    @Test(arguments: [
        "https://chzzk.naver.com.example.org/live/abc",
        "https://evilchzzk.naver.com/live/abc",
        "http://chzzk.naver.com/live/abc"
    ])
    func rejectsLookAlikeHostsAndPlainHTTP(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.allowsInApp(url) == false)
    }

    // MARK: - Playback routes
    //
    // Transcribed from Streamlink's chzzk plugin @pluginmatcher regexes.

    @Test(arguments: [
        "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683",
        "https://chzzk.naver.com/video/1234567",
        "https://chzzk.naver.com/clips/AbC-123_x",
        "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683?extra=1"
    ])
    func identifiesPlaybackRoutes(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.isPlaybackURL(url))
    }

    /// A bare `/live` plays nothing. Treating it as playback would hide the
    /// app's chrome over a page with no video on it.
    @Test(arguments: [
        "https://chzzk.naver.com/live",
        "https://chzzk.naver.com/live/",
        "https://chzzk.naver.com/video",
        "https://chzzk.naver.com/clips",
        "https://chzzk.naver.com/",
        "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683",
        "https://nid.naver.com/live/abc",
        "https://example.com/live/abc"
    ])
    func doesNotMistakeOtherRoutesForPlayback(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.isPlaybackURL(url) == false)
    }

    // MARK: - Sign-in

    @Test
    func recognisesNaverSignInAsASeparateHost() {
        #expect(ChzzkURLPolicy.isSignInURL(URL(string: "https://nid.naver.com/nidlogin.login")!))
        #expect(ChzzkURLPolicy.isSignInURL(URL(string: "https://chzzk.naver.com/")!) == false)
        #expect(ChzzkURLPolicy.isContentURL(URL(string: "https://nid.naver.com/nidlogin.login")!) == false)
        #expect(ChzzkURLPolicy.isContentURL(URL(string: "https://chzzk.naver.com/live/abc")!))
    }

    // MARK: - Channel pages

    @Test
    func readsChannelPagesAsA32CharacterHexIDAtTheRoot() {
        #expect(ChzzkURLPolicy.isChannelURL(URL(string: "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683")!))
        // 31 characters, and a non-hex character at full length.
        #expect(ChzzkURLPolicy.isChannelURL(URL(string: "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb05568")!) == false)
        #expect(ChzzkURLPolicy.isChannelURL(URL(string: "https://chzzk.naver.com/zd91ae67d83bd43ea9ea3322eb055683")!) == false)
        // Named routes at the root are not channels.
        #expect(ChzzkURLPolicy.isChannelURL(URL(string: "https://chzzk.naver.com/live")!) == false)
        // A channel id one level down is a stream, not the channel page.
        #expect(ChzzkURLPolicy.isChannelURL(URL(string: "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683")!) == false)
    }

    // MARK: - Restoration

    @Test
    func restorationStripsQueriesAndRefusesPagesNobodyShouldLandOn() {
        let channel = URL(string: "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683?tab=community#top")!
        #expect(
            ChzzkURLPolicy.restorationURL(from: channel)?.absoluteString
                == "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683"
        )

        // A restored stream would start talking to an empty room.
        #expect(ChzzkURLPolicy.restorationURL(from: URL(string: "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683")!) == nil)
        #expect(ChzzkURLPolicy.restorationURL(from: URL(string: "https://chzzk.naver.com/video/1234567")!) == nil)
        #expect(ChzzkURLPolicy.restorationURL(from: URL(string: "https://chzzk.naver.com/clips/abc")!) == nil)
        // Reopening a half-finished login is worse than starting over.
        #expect(ChzzkURLPolicy.restorationURL(from: URL(string: "https://nid.naver.com/nidlogin.login")!) == nil)
        #expect(ChzzkURLPolicy.restorationURL(from: URL(string: "https://example.com/")!) == nil)
        #expect(ChzzkURLPolicy.restorationURL(from: nil) == nil)
    }

    // MARK: - Deep links

    @Test
    func mapsNamespacedDeepLinks() {
        #expect(ChzzkURLPolicy.chzzkURL(from: URL(string: "aperture://chzzk")!) == ChzzkURLPolicy.homeURL)
        #expect(
            ChzzkURLPolicy.chzzkURL(from: URL(string: "aperture://chzzk/live/fd91ae67d83bd43ea9ea3322eb055683")!)?.absoluteString
                == "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683"
        )
        #expect(
            ChzzkURLPolicy.chzzkURL(from: URL(string: "aperture://chzzk/video/1234567")!)?.path == "/video/1234567"
        )
        #expect(
            ChzzkURLPolicy.chzzkURL(from: URL(string: "aperture://chzzk/clips/abc123")!)?.path == "/clips/abc123"
        )
        #expect(
            ChzzkURLPolicy.chzzkURL(from: URL(string: "aperture://chzzk/channel/fd91ae67d83bd43ea9ea3322eb055683")!)?.path
                == "/fd91ae67d83bd43ea9ea3322eb055683"
        )
    }

    /// A deep link is reachable from Shortcuts and from any other app, so an
    /// unvalidated id would be a way to point the window somewhere else on the
    /// host — or off it.
    @Test(arguments: [
        "aperture://chzzk/live/not-a-channel-id",
        "aperture://chzzk/live/..%2F..%2Faccount",
        "aperture://chzzk/video/../../evil",
        "aperture://chzzk/video/",
        "aperture://chzzk/live",
        "aperture://chzzk/unknown/abc",
        "aperture://netflix/live/abc",
        "https://chzzk.naver.com/live/abc"
    ])
    func refusesDeepLinksItCannotVouchFor(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.chzzkURL(from: url) == nil)
    }

    /// The unprefixed routes belong to Netflix, which shipped before there was
    /// a second service. Chzzk must not answer for them.
    @Test(arguments: ["aperture://home", "aperture://my-list", "aperture://watch/81234567"])
    func leavesNetflixsUnprefixedRoutesAlone(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkURLPolicy.chzzkURL(from: url) == nil)
    }

    // MARK: - Builders

    @Test
    func buildersValidateTheirIdentifiers() {
        #expect(ChzzkURLPolicy.liveURL(channelID: "fd91ae67d83bd43ea9ea3322eb055683") != nil)
        #expect(ChzzkURLPolicy.liveURL(channelID: "short") == nil)
        #expect(ChzzkURLPolicy.videoURL(videoID: "1234567") != nil)
        #expect(ChzzkURLPolicy.videoURL(videoID: "12/34") == nil)
        #expect(ChzzkURLPolicy.videoURL(videoID: "") == nil)
        #expect(ChzzkURLPolicy.clipURL(clipID: String(repeating: "a", count: 65)) == nil)
        #expect(ChzzkURLPolicy.channelURL(channelID: "fd91ae67d83bd43ea9ea3322eb055683")?.path
            == "/fd91ae67d83bd43ea9ea3322eb055683")
    }
}
