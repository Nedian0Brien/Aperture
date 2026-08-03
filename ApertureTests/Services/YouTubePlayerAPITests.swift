import Foundation
import Testing
@testable import Aperture

/// These guard the ad handling, which is the one part of the YouTube surface
/// that cannot be checked by looking at it.
///
/// The developer's own account has been Premium, and a Premium account is never
/// served an ad — `adPlacements` came back empty on a video that schedules five
/// breaks for everyone else. So the ad path is code that ships untested unless
/// something fails when it is quietly undone. That is what this file is.
@Suite("YouTube player API")
struct YouTubePlayerAPITests {
    /// **`getAdState()` is dead and must stay unused.**
    ///
    /// Measured −1 in every combination there is: signed in and signed out,
    /// Chrome and an embedded webview, pre-roll and mid-roll, during the break
    /// and after it. It is the API that looks like the answer, which is exactly
    /// why someone will reach for it again.
    @Test("the dead ad API is never called")
    func adStateIsNeverRead() {
        for source in [YouTubePlayerAPI.stateSource, YouTubePlayerAPI.probeSource] {
            #expect(source.contains("getAdState") == false)
        }
    }

    /// The signal that does work. Both class names, because YouTube sets
    /// `ad-interrupting` alongside `ad-showing` and a build that watched only
    /// one would be relying on an implementation detail of the other.
    @Test("the ad gate reads the player's own class")
    func adGateReadsTheClass() {
        let source = YouTubePlayerAPI.stateSource
        #expect(source.contains("ad-showing"))
        #expect(source.contains("ad-interrupting"))
    }

    /// A mid-roll reports `getPlayerState() === 1` with the clock frozen — a
    /// video that is playing as far as the API is concerned. If `isPlaying` did
    /// not carry the ad gate, the transport would show a normal scrubber over
    /// an ad and a drag would seek the video underneath it.
    @Test("playing and paused are both gated on the ad")
    func playbackFlagsCarryTheGate() {
        let source = YouTubePlayerAPI.stateSource
        #expect(source.contains("isPlaying: !ad && state === 1"))
        #expect(source.contains("isPaused: !ad && state === 2"))
    }

    /// Measured on a real mid-roll: `ad-showing` true, state 1, time frozen at
    /// 90.5 with the main video's 883-second duration beside it. Everything
    /// looks live. `isScrubbable` is the single place that says otherwise.
    @Test("a mid-roll is not scrubbable however normal it looks")
    func midRollIsNotScrubbable() throws {
        let json = #"""
        {"ok":true,"isAd":true,"isPlaying":false,"isPaused":false,
         "currentTime":90.5,"duration":883,"loaded":0.4,"rate":1,
         "videoID":"kPsMpODW_00","isLive":false,"canSkipAd":true,
         "width":1280,"height":720}
        """#
        let state = try #require(YouTubePlayerAPI.decodeState(json: json))
        #expect(state.isAd)
        #expect(state.isScrubbable == false)
        // The numbers still decode — they are reported so the log can show what
        // the page was claiming — they are simply not to be acted on.
        #expect(state.currentTime == 90.5)
        #expect(state.duration == 883)
        #expect(state.canSkipAd)
    }

    /// A pre-roll lies differently: time 0, state unstarted, and the main
    /// video's duration. Same verdict.
    @Test("a pre-roll is not scrubbable either")
    func preRollIsNotScrubbable() throws {
        let json = #"""
        {"ok":true,"isAd":true,"isPlaying":false,"isPaused":false,
         "currentTime":0,"duration":213,"loaded":0,"rate":1,
         "videoID":"dQw4w9WgXcQ","isLive":false,"canSkipAd":true,
         "width":1280,"height":720}
        """#
        let state = try #require(YouTubePlayerAPI.decodeState(json: json))
        #expect(state.isScrubbable == false)
    }

    @Test("ordinary playback is scrubbable")
    func playbackIsScrubbable() throws {
        let json = #"""
        {"ok":true,"isAd":false,"isPlaying":true,"isPaused":false,
         "currentTime":12.4,"duration":883,"loaded":0.2,"rate":1,
         "videoID":"kPsMpODW_00","isLive":false,"canSkipAd":false,
         "width":2560,"height":1440}
        """#
        let state = try #require(YouTubePlayerAPI.decodeState(json: json))
        #expect(state.isScrubbable)
        #expect(state.isPlaying)
        #expect(state.aspectRatio == 2560.0 / 1440.0)
        #expect(state.isPortrait == false)
    }

    /// A live stream has a duration the scrubber cannot mean anything with.
    @Test("a live stream is not scrubbable")
    func liveIsNotScrubbable() throws {
        let json = #"""
        {"ok":true,"isAd":false,"isPlaying":true,"isPaused":false,
         "currentTime":30,"duration":30,"loaded":1,"rate":1,
         "videoID":"aaaaaaaaaaa","isLive":true,"canSkipAd":false,
         "width":1920,"height":1080}
        """#
        let state = try #require(YouTubePlayerAPI.decodeState(json: json))
        #expect(state.isScrubbable == false)
    }

    /// Measured 720×1280 on a Shorts player. The grid draws these portrait and
    /// the window wants their shape, so it has to be readable from the state.
    @Test("a Short reports itself portrait")
    func shortIsPortrait() throws {
        let json = #"""
        {"ok":true,"isAd":false,"isPlaying":true,"isPaused":false,
         "currentTime":1,"duration":30,"loaded":1,"rate":1,
         "videoID":"-ttlO-VtpGQ","isLive":false,"canSkipAd":false,
         "width":720,"height":1280}
        """#
        let state = try #require(YouTubePlayerAPI.decodeState(json: json))
        #expect(state.isPortrait)
    }

    /// A Shorts page carries two `.html5-video-player` elements and one
    /// `ytd-reel-video-renderer`, and **that renderer has no `is-active`
    /// attribute** — measured, its attributes are `id="reel-video-renderer"`
    /// and a handful of layout flags. An earlier version scoped the player
    /// lookup through `[is-active]`; the selector matched nothing on every page
    /// it ran on and the fallback did all the work.
    @Test("the player is found by id, not by a reel attribute that does not exist")
    func playerIsFoundByID() {
        let source = YouTubePlayerAPI.stateSource
        #expect(source.contains("#movie_player"))
        #expect(
            source.contains("is-active") == false,
            "the reel scoping that never matched has come back"
        )
    }

    /// 360 asks two questions, because the answers differ. The content's
    /// `projectionType` says whether there is a sphere; the player says whether
    /// it is rendering one. Measured: an equirectangular upload that round-tripped
    /// `setSphericalProperties` exactly in Chrome fell back to a flat 640×360
    /// stream elsewhere, with `getSphericalProperties()` returning `{}`.
    @Test("360 is only offered when the content and the renderer agree", arguments: [
        (true, true, true),
        (true, false, false),
        (false, true, false),
        (false, false, false)
    ])
    func sphericalNeedsBoth(content: Bool, engaged: Bool, usable: Bool) {
        let spherical = YouTubePlayerAPI.Spherical(
            isSphericalContent: content,
            isEngaged: engaged
        )
        #expect(spherical.isUsable == usable)
    }

    /// An empty object is YouTube saying "not spherical here", not a failure —
    /// so it has to decode to something unusable rather than to nil.
    @Test("a flat video decodes to no 360")
    func flatVideoDecodes() throws {
        let json = #"""
        {"ok":true,"isSphericalContent":false,"isEngaged":false,
         "hasWebGLClass":false,"yaw":0,"pitch":0,"roll":0,"fov":0}
        """#
        let spherical = try #require(YouTubePlayerAPI.decodeSpherical(json: json))
        #expect(spherical.isUsable == false)
    }

    /// The measured round trip, as Chrome returned it.
    @Test("a real 360 read decodes")
    func sphericalReadDecodes() throws {
        let json = #"""
        {"ok":true,"isSphericalContent":true,"isEngaged":true,
         "hasWebGLClass":true,"yaw":270,"pitch":-15,"roll":0,"fov":60}
        """#
        let spherical = try #require(YouTubePlayerAPI.decodeSpherical(json: json))
        #expect(spherical.isUsable)
        #expect(spherical.yaw == 270)
        #expect(spherical.fov == 60)
    }

    /// Every source has to answer rather than throw, so a build where YouTube
    /// has moved the object falls through instead of breaking the app.
    @Test("every source fails open", arguments: [
        YouTubePlayerAPI.probeSource,
        YouTubePlayerAPI.stateSource,
        YouTubePlayerAPI.sphericalStateSource,
        YouTubePlayerAPI.playSource,
        YouTubePlayerAPI.pauseSource,
        YouTubePlayerAPI.seekSource(to: 12),
        YouTubePlayerAPI.setRateSource(1.5),
        YouTubePlayerAPI.setQualitySource("hd1080"),
        YouTubePlayerAPI.setSphericalSource(yaw: 0, pitch: 0, fov: 100)
    ])
    func sourceFailsOpen(source: String) {
        #expect(source.contains("try {"))
        #expect(source.contains("catch (e)"))
        #expect(source.contains("if (!player) { return false; }"))
    }
}
