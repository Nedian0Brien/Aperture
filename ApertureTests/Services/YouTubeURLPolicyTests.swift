import Foundation
import Testing
@testable import Aperture

@Suite("YouTube URL policy")
struct YouTubeURLPolicyTests {
    @Test("YouTube's own hosts stay in the window", arguments: [
        "https://www.youtube.com/",
        "https://youtube.com/feed/subscriptions",
        "https://m.youtube.com/watch?v=kPsMpODW_00",
        "https://youtu.be/kPsMpODW_00",
        "https://www.youtube-nocookie.com/embed/kPsMpODW_00"
    ])
    func allowsYouTubeHost(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.allowsInApp(url))
    }

    @Test("everything off YouTube's hosts is refused", arguments: [
        "https://www.google.com/",
        "https://myaccount.google.com/",
        "https://drive.google.com/",
        "http://www.youtube.com/"
    ])
    func refusesForeignHost(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.allowsInApp(url) == false)
    }

    /// **Google's sign-in host is admitted, and this test used to say the
    /// opposite.**
    ///
    /// It was written when sign-in was handed to Safari, and it stayed behind
    /// when that turned out not to work: on a device with the YouTube app
    /// installed the handoff never reached Safari at all, because every YouTube
    /// URL is a universal link. Sign-in happens in a sheet with a web view of
    /// its own now, and that sheet loads this host.
    ///
    /// The app still never handles credentials — Google draws its own form, on
    /// its own domain, which is also what lets visionOS offer a saved password.
    @Test("Google's own sign-in host is admitted, and only that one")
    func admitsTheSignInHostAndNoOtherGoogleHost() throws {
        let signIn = try #require(URL(string: "https://accounts.google.com/signin"))
        #expect(YouTubeURLPolicy.allowsInApp(signIn))
        // Not the whole company: `google.com` is mail, drive and search, and
        // admitting the domain would turn a stray link into a browser session
        // inside a video app.
        for other in ["https://mail.google.com/", "https://accounts.google.com.evil.test/"] {
            let url = try #require(URL(string: other))
            #expect(YouTubeURLPolicy.allowsInApp(url) == false, "\(other) must not be admitted")
        }
    }

    @Test("account routes leave for Safari", arguments: [
        "https://www.youtube.com/account",
        "https://www.youtube.com/premium",
        "https://www.youtube.com/upload"
    ])
    func opensExternally(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.opensExternally(url))
    }

    /// **Sign-in must stay in the window.**
    ///
    /// It was being sent to Safari, and on a device with the YouTube app
    /// installed it never reached Safari: `youtube.com/signin` is a universal
    /// link, so the system handed it to the YouTube app and there was no way to
    /// sign in to this one. `ChzzkURLPolicy` had already answered this with
    /// `nid.naver.com`.
    @Test("the credential flow never leaves the window", arguments: [
        "https://www.youtube.com/signin",
        "https://www.youtube.com/logout",
        "https://accounts.google.com/v3/signin/identifier",
        "https://accounts.google.com/ServiceLogin"
    ])
    func signInStaysInApp(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.allowsInApp(url), "the sign-in host is refused")
        #expect(YouTubeURLPolicy.opensExternally(url) == false, "sign-in is being handed to Safari")
        #expect(YouTubeURLPolicy.isSignInURL(url))
    }

    /// Only the account host. `google.com` is a whole company, and admitting
    /// the domain would turn a stray link into a browser session inside a
    /// video app.
    @Test("the rest of Google stays out", arguments: [
        "https://mail.google.com/",
        "https://drive.google.com/",
        "https://www.google.com/search",
        "https://myaccount.google.com/"
    ])
    func restOfGoogleIsRefused(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.allowsInApp(url) == false)
    }

    /// Reopening the app into someone's half-finished credential form is not
    /// where they left off.
    @Test("a sign-in page is never restored", arguments: [
        "https://accounts.google.com/v3/signin/identifier",
        "https://www.youtube.com/signin"
    ])
    func signInIsNotRestored(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.restorationURL(from: url) == nil)
    }

    /// The shell asks each service whether a URL is its credential form, and
    /// YouTube's answer has to cover Google's host as well as its own.
    @Test("the shell recognises YouTube's sign-in")
    func shellRecognisesSignIn() throws {
        let url = try #require(URL(string: "https://accounts.google.com/v3/signin/identifier"))
        #expect(StreamingService.youtube.isSignInURL(url))
        #expect(StreamingService.owning(url) == .youtube)
    }

    @Test("browsing routes stay in the window", arguments: [
        "https://www.youtube.com/",
        "https://www.youtube.com/feed/subscriptions",
        "https://www.youtube.com/feed/history",
        "https://www.youtube.com/playlist?list=WL",
        "https://www.youtube.com/watch?v=kPsMpODW_00"
    ])
    func staysInApp(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.opensExternally(url) == false)
    }

    /// The three shapes YouTube writes an id in.
    @Test("a video id is read from every URL shape", arguments: [
        ("https://www.youtube.com/watch?v=kPsMpODW_00", "kPsMpODW_00"),
        ("https://www.youtube.com/watch?v=kPsMpODW_00&list=WL&index=3", "kPsMpODW_00"),
        ("https://www.youtube.com/shorts/-ttlO-VtpGQ", "-ttlO-VtpGQ"),
        ("https://youtu.be/kPsMpODW_00", "kPsMpODW_00")
    ])
    func readsVideoID(raw: String, expected: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.videoID(from: url) == expected)
    }

    /// Eleven characters of `[A-Za-z0-9_-]`, checked rather than trusted — a
    /// mix shelf hands the reader a 13-character playlist id where a video id
    /// is expected, measured on 6 of 267 home tiles.
    @Test("an id that is not eleven characters is refused", arguments: [
        "RDEKMwznANX5A",
        "kPsMpODW_0",
        "kPsMpODW_000",
        "",
        "kPsMpODW_0!"
    ])
    func refusesBadID(candidate: String) {
        #expect(YouTubeURLPolicy.validVideoID(candidate) == nil)
    }

    @Test("a valid id survives", arguments: ["kPsMpODW_00", "-ttlO-VtpGQ", "dQw4w9WgXcQ"])
    func acceptsGoodID(candidate: String) {
        #expect(YouTubeURLPolicy.validVideoID(candidate) == candidate)
    }

    /// **Dropping `list=` is what made a mix play one video.** A mix tile's
    /// link is `/watch?v=<first>&list=<mix>`; opening it with the video id
    /// alone plays that video with nothing behind it.
    @Test("a playlist travels with the video it was opened from")
    func watchURLKeepsThePlaylist() {
        let bare = YouTubeURLPolicy.watchURL(id: "kPsMpODW_00")
        #expect(YouTubeURLPolicy.playlistID(from: bare) == nil)

        let queued = YouTubeURLPolicy.watchURL(id: "kPsMpODW_00", playlistID: "RDEKMwznANX5A")
        #expect(YouTubeURLPolicy.videoID(from: queued) == "kPsMpODW_00")
        #expect(YouTubeURLPolicy.playlistID(from: queued) == "RDEKMwznANX5A")
    }

    @Test("Watch Later is recognised by its list id")
    func watchLaterIsAPlaylist() throws {
        let url = try #require(URL(string: "https://www.youtube.com/playlist?list=WL"))
        #expect(YouTubeURLPolicy.playlistID(from: url) == "WL")
        #expect(YouTubeDestination.watchLater.matches(url))
    }

    /// A viewing is not a place to be put back into: restoring one starts
    /// playback nobody asked for, and on YouTube that also means an ad.
    @Test("a watch page is never restored", arguments: [
        "https://www.youtube.com/watch?v=kPsMpODW_00",
        "https://www.youtube.com/shorts/-ttlO-VtpGQ"
    ])
    func watchIsNotRestored(raw: String) throws {
        let url = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.restorationURL(from: url) == nil)
    }

    @Test("a browsing route is restored with its query intact")
    func browsingIsRestored() throws {
        let url = try #require(URL(string: "https://www.youtube.com/playlist?list=WL"))
        let restored = try #require(YouTubeURLPolicy.restorationURL(from: url))
        // The query is what makes a playlist route mean anything, so unlike
        // Netflix's restoration this one keeps it.
        #expect(YouTubeURLPolicy.playlistID(from: restored) == "WL")
    }

    /// Namespaced, like every service added after Netflix — Netflix owns the
    /// unprefixed routes that shipped before there was more than one.
    @Test("deep links resolve", arguments: [
        ("aperture://youtube", "/"),
        ("aperture://youtube/home", "/"),
        ("aperture://youtube/subscriptions", "/feed/subscriptions"),
        ("aperture://youtube/history", "/feed/history"),
        ("aperture://youtube/watch/kPsMpODW_00", "/watch"),
        ("aperture://youtube/shorts/-ttlO-VtpGQ", "/shorts/-ttlO-VtpGQ")
    ])
    func resolvesDeepLink(raw: String, expectedPath: String) throws {
        let link = try #require(URL(string: raw))
        let resolved = try #require(YouTubeURLPolicy.youtubeURL(from: link))
        #expect(resolved.path == expectedPath)
    }

    @Test("a deep link with a bad id resolves to nothing", arguments: [
        "aperture://youtube/watch/RDEKMwznANX5A",
        "aperture://youtube/watch",
        "aperture://youtube/nonsense"
    ])
    func badDeepLinkIsNil(raw: String) throws {
        let link = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.youtubeURL(from: link) == nil)
    }

    /// Netflix's unprefixed links must not be claimed by YouTube, and the
    /// shell asks each service in turn.
    @Test("YouTube does not claim another service's link", arguments: [
        "aperture://home",
        "aperture://chzzk/live/abc"
    ])
    func doesNotClaimOtherLinks(raw: String) throws {
        let link = try #require(URL(string: raw))
        #expect(YouTubeURLPolicy.youtubeURL(from: link) == nil)
    }

    /// The shell resolves a link by asking every service, so a YouTube link has
    /// to come back as YouTube's.
    @Test("the shell routes a YouTube link to YouTube")
    func shellRoutesToYouTube() throws {
        let link = try #require(URL(string: "aperture://youtube/watch/kPsMpODW_00"))
        let resolved = try #require(StreamingService.resolvingDeepLink(link))
        #expect(resolved.service == .youtube)
    }

    @Test("the shell knows which service owns a URL")
    func shellOwnsYouTubeURLs() throws {
        let url = try #require(URL(string: "https://www.youtube.com/feed/subscriptions"))
        #expect(StreamingService.owning(url) == .youtube)
    }

    /// Four routes, and the destination has to tell them apart — they are three
    /// different markups underneath.
    @Test("every destination matches its own route only")
    func destinationsAreDistinct() throws {
        for destination in YouTubeDestination.allCases {
            let matches = YouTubeDestination.allCases.filter { $0.matches(destination.url) }
            #expect(matches == [destination], "\(destination) is matched by \(matches)")
        }
    }
}
