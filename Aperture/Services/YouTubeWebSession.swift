import Foundation
import Observation
import SwiftUI
import WebKit

/// Owns the YouTube web view, the feed it draws from, and the transport over
/// whatever is playing.
///
/// Deliberately a sibling of `NetflixWebSession` rather than an abstraction
/// over it. The two sites differ in the places that would have to be the shared
/// interface — Netflix has a detail modal to open and read, YouTube has none;
/// Netflix's reader is DOM-first, YouTube's had to be too but for the opposite
/// reason; Netflix has profiles, YouTube has ads. Pulling a protocol across
/// that now would fix the wrong shape. It can be extracted once both have run.
@MainActor
@Observable
final class YouTubeWebSession: NSObject {
    private enum DefaultsKey {
        static let lastURL = "youtube.lastSafeURL"
        static let nativeGrid = YouTubeCatalogReader.defaultsKey
    }

    private let defaults: UserDefaults

    /// **Two web views, and the split is what makes a miniplayer possible.**
    ///
    /// One page cannot be a feed and a watch page at the same time, and for a
    /// while this had only one — so browsing while something played meant
    /// loading over the top of the thing that was playing. The picture went
    /// with it. Every route change had to end the viewing.
    ///
    /// So browsing and playback get a pane each. They share
    /// `WKWebsiteDataStore.default()`, which is the same arrangement the
    /// sign-in sheet already used: nothing is copied between them, they simply
    /// look at one store, so the account is the same on both.
    ///
    /// The playback pane is built on the first viewing and torn down when the
    /// viewing ends, so a session that is only browsing carries one page.
    @ObservationIgnored private var webViewStorage: WKWebView?
    @ObservationIgnored private var webViewObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var playbackWebViewStorage: WKWebView?
    @ObservationIgnored private var playbackObservations: [NSKeyValueObservation] = []

    /// Which pane a piece of work belongs to. Almost everything in this file is
    /// about the video, so `.playback` is the default and the two browse-side
    /// reads name themselves.
    private enum Pane {
        case browse
        case playback
    }

    /// Falls back to the browse pane, so a call that arrives before the first
    /// viewing reaches a live page rather than nothing.
    private func pane(_ pane: Pane) -> WKWebView? {
        switch pane {
        case .browse: webViewStorage
        case .playback: playbackWebViewStorage ?? webViewStorage
        }
    }

    /// Where the playback pane is, which is not where the app is browsing.
    private(set) var playbackURL: URL?
    /// The handoff reports on the same channel the Netflix side uses. Both are
    /// talking about the same thing — whether the system player has the picture
    /// — and `NativeVideoHandoff` has no site-specific selector in it, only
    /// comments that predate there being a second site.
    @ObservationIgnored private lazy var playerBridge = NetflixPlayerBridge { [weak self] phase in
        self?.handlePlayerPhase(phase)
    }
    @ObservationIgnored private lazy var surfaceTapBridge = YouTubeSurfaceTapBridge { [weak self] in
        self?.toggleTransport()
    }
    /// Partial harvests from the sweep, so the grid grows while it runs rather
    /// than appearing all at once ten seconds in.
    @ObservationIgnored private lazy var feedBridge = YouTubeFeedBridge { [weak self] json in
        self?.applyPartialFeed(json)
    }

    /// Which surface the picture is on. Same two as Netflix's, for the same
    /// reason: docking is the one route into a visionOS Environment, and it
    /// costs the transport for as long as it lasts.
    enum PlaybackSurface: Sendable {
        case window
        case docked
    }

    private(set) var playbackSurface = PlaybackSurface.window

    /// **Always nil, and that is the answer rather than a gap.**
    ///
    /// This used to hand the window the video's shape, which was right while
    /// the picture *was* the window. The watching surface is three panels now —
    /// the video, the related list, and the title-and-comments column — so
    /// reshaping the window to 16:9 squashes two panels to make room for black
    /// bars that are not there.
    ///
    /// It also broke the transition into a viewing. `ApertureApp` switches
    /// `windowResizability` on whether this is nil, so the window was being
    /// resized at the exact moment the surface was swapping, and the resize
    /// took the animation with it. Measured by removing it: the transition
    /// appears.
    ///
    /// The Netflix and Chzzk sessions still answer, because on those surfaces
    /// the picture really is the whole window.
    var videoAspectRatio: Double? { nil }

    private(set) var currentURL: URL?
    private(set) var isLoading = false
    private(set) var externalURL: URL?
    private(set) var isNativeGridEnabled = true

    // MARK: - Feed

    private(set) var feed: YouTubeCatalogReader.Feed?
    private(set) var isFeedLoading = false
    private(set) var didAttemptFeed = false
    private(set) var isFeedUnreadable = false
    /// Whether YouTube says nobody is signed in. A real state with its own
    /// surface — it used to read as a feed that never finished loading.
    private(set) var isSignedOut = false
    /// Whether the sign-in sheet is up. See `YouTubeSignInSheet` for why the
    /// credential flow gets a sheet and a web view of its own.
    var isPresentingSignIn = false
    @ObservationIgnored private var signInWebViewStorage: WKWebView?
    /// Which sidebar row is lit, or nil on a route no row stands for — a
    /// channel, a search. Nil rather than a stale `.home`, which is what the
    /// sidebar showed before: searching left "홈" selected while the grid
    /// showed results, and there was no way to tell the two apart.
    private(set) var destination: YouTubeDestination?
    @ObservationIgnored private var feedReadPath: String?
    /// What the grid is showing when no destination stands for it, so the
    /// surface can name itself. Empty on an ordinary destination.
    private(set) var routeTitle = ""

    // MARK: - Watch

    /// The Short on screen. Separate from `watching` because the two surfaces
    /// share nothing: a Short has no scrubber, no chapters, no related column,
    /// and its whole interaction is paging to the next one.
    private(set) var short: YouTubeShortsReader.Short?
    private(set) var isPagingShort = false

    var isWatchingShort: Bool { short != nil }

    private(set) var watching: YouTubeWatchReader.Detail?

    /// Whether the viewing has the window or is only still going.
    ///
    /// **Backgrounded is not stopped.** Pulling the picture down puts the grid
    /// back and leaves the video running, so the viewer can go and look at
    /// something without giving up what they were watching. A bar along the
    /// bottom says what is playing and is the way back to it.
    ///
    /// This was a corner miniplayer first — a small live picture, the way
    /// YouTube's own app does it. It was abandoned: shrinking a `WKWebView`
    /// that is playing means relaying the page inside it, and on this platform
    /// that flickered black however it was done. A bar that says what is
    /// playing costs nothing and does not lie about what it is.
    enum WatchPresentation: Equatable {
        case full
        case background
    }

    private(set) var watchPresentation = WatchPresentation.full

    /// The artwork of the tile that was opened.
    ///
    /// Kept because `Detail` has none — it is read out of the watch page, and
    /// the watch page is what has not loaded yet at the moment this is needed.
    /// The tile the viewer pressed already carried the picture, so the loading
    /// state shows that rather than a black rectangle.
    private(set) var watchArtwork: URL?

    /// The first read of a watch page, kept so the comment read can wait for it.
    ///
    /// Both walk the same document and the comment read scrolls it, so running
    /// them at once has one stepping on the other's scroll position. They used
    /// not to overlap because comments were only read when the viewer opened a
    /// panel; the watch surface draws them from the start now, so the two are
    /// asked for at the same moment.
    @ObservationIgnored private var watchReadTask: Task<Void, Never>?
    /// Whether the page behind the current video has been read at all yet.
    ///
    /// What tells "YouTube listed nothing beside this video" apart from "the
    /// read has not landed". The related panel is on screen from the moment a
    /// video opens now, and without this it would either spin forever on a
    /// livestream — which carries chat where related videos go — or claim
    /// emptiness a second before the tiles arrive.
    private(set) var didReadWatchPage = false
    /// YouTube's own save-to-playlist list, once the viewer has asked for it.
    ///
    /// Empty until then: reading it means opening YouTube's dialog, and opening
    /// a dialog nobody asked for is the app doing something on the site's
    /// behalf rather than on the viewer's.
    private(set) var playlists = YouTubePlaylists.Menu()
    private(set) var isLoadingPlaylists = false

    private(set) var isLoadingComments = false
    private(set) var canLoadMoreComments = true
    /// YouTube's own comment sort options — measured two, 인기순 and 최신순.
    /// Empty until the comments panel has been opened, because the options only
    /// exist while YouTube's dropdown is open and reading them means opening it.
    private(set) var commentSortOptions: [YouTubeWatchReader.SortOption] = []
    private(set) var selectedCommentSort: Int?

    /// What the page says about playback. Everything the transport draws comes
    /// from here, and `playerState.isAd` is what stops it drawing nonsense —
    /// see `YouTubePlayerAPI.stateSource`.
    private(set) var playerState = YouTubePlayerAPI.State()
    private(set) var spherical = YouTubePlayerAPI.Spherical()
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    /// Subtitles, audio, quality and speed, as last read. Empty until a viewing
    /// settles — the captions module is not in the page until something asks
    /// for it — and empty for good if the player cannot be reached, in which
    /// case the menus simply offer nothing and YouTube's own controls are still
    /// there behind them.
    private(set) var tracks = YouTubeTrackMenu.Menus()
    @ObservationIgnored private var didReadTracksForVideo: String?

    /// Whether the picture is ready to be uncovered.
    ///
    /// **The web view is covered until this is true.** The page treatments hide
    /// YouTube's own UI, but a stylesheet cannot cover the gap between a
    /// navigation starting and the player existing — and that gap is where the
    /// raw site kept showing through. So the app draws over it and lifts the
    /// cover only once the player reports a real video.
    ///
    /// An ad counts: an ad is a picture the viewer is meant to see, and holding
    /// a loading screen over one would be hiding it.
    var isPictureReady: Bool {
        playerState.isAd
            || (playerState.videoID.isEmpty == false && playerState.duration > 0)
    }

    /// Whether the transport is on screen. Same bargain as the Netflix one: it
    /// stands down while something plays and stays up while paused.
    private(set) var isTransportVisible = true
    @ObservationIgnored private var transportHideToken = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        defaults.register(defaults: [DefaultsKey.nativeGrid: true])
        isNativeGridEnabled = defaults.bool(forKey: DefaultsKey.nativeGrid)
    }

    // MARK: - Web view

    func obtainWebViewForRepresentable() -> WKWebView {
        if let webViewStorage { return webViewStorage }
        let webView = makeWebView()
        webViewStorage = webView
        observeWebViewState(of: webView)
        webView.load(URLRequest(url: (destination ?? .home).url))
        return webView
    }

    /// The pane a viewing plays in. Built on demand: a session that never opens
    /// a video never pays for it.
    func obtainPlaybackWebView() -> WKWebView {
        if let playbackWebViewStorage { return playbackWebViewStorage }
        let webView = makeWebView()
        playbackWebViewStorage = webView
        playbackObservations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.handlePlaybackURLChange(webView.url) }
            }
        ]
        return webView
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        // YouTube autoplays the watch page and rolls straight into the next
        // video. The platform default blocks both, which would leave a dead
        // still where the app expects a viewing to have started.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.isLookToScrollEnabled = true
        configuration.limitsNavigationsToAppBoundDomains = false

        configuration.userContentController.add(
            playerBridge,
            contentWorld: .defaultClient,
            name: NativeVideoHandoff.channel
        )
        // Handing the element to the system player is what docking into an
        // Environment needs, and that is a surface the viewer asks for rather
        // than the default — same bargain as the Netflix side.
        configuration.userContentController.addUserScript(NativeVideoHandoff.userScript)
        // A tap on the picture toggles the transport, and it has to arrive from
        // the page rather than from a SwiftUI gesture laid over the web view —
        // see `YouTubeSurfaceTap`.
        configuration.userContentController.add(
            surfaceTapBridge,
            contentWorld: .defaultClient,
            name: YouTubeSurfaceTap.channel
        )
        configuration.userContentController.addUserScript(
            YouTubeSurfaceTap.userScript
        )
        configuration.userContentController.add(
            feedBridge,
            contentWorld: .defaultClient,
            name: YouTubeCatalogReader.feedChannel
        )
        // Strips the watch page down to the picture. Without it the video pane
        // is a small web browser showing YouTube's masthead, description,
        // comments and related column — all of which the panel beside it
        // already draws natively. See `YouTubePageTreatments`.
        configuration.userContentController.addUserScript(YouTubePageTreatments.userScript)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.lookToScrollAxes = [.vertical]
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.alwaysBounceHorizontal = false
#if DEBUG
        webView.isInspectable = true
#endif

        return webView
    }

    private func observeWebViewState(of webView: WKWebView) {
        webViewObservations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.handleURLChange(webView.url) }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            }
        ]
    }

    private func handleURLChange(_ url: URL?) {
        currentURL = url
        guard let url else { return }

        // Nil when nothing claims the route. A channel and a search page are
        // both real places the app can be, and neither is a sidebar row.
        destination = YouTubeDestination.allCases.first { $0.matches(url) }
        scheduleFeedReadIfNeeded(for: url)
    }

    /// The playback pane moving, which is a different question from the app
    /// moving. YouTube rolls into the next video on its own and this is the
    /// only notice of it.
    private func handlePlaybackURLChange(_ url: URL?) {
        playbackURL = url
        guard let url else { return }
        schedulePlayerPollIfNeeded(for: url)
        scheduleTrackReadIfNeeded()
        scheduleWatchRefreshIfNeeded(for: url)
    }

    /// YouTube rolls into the next video on its own, and the URL changing is
    /// the only notice the app gets. Without this the watch surface keeps the
    /// previous video's title, channel, description and comments over a
    /// completely different picture — which reads as the app having lost track
    /// of itself rather than as a feature.
    private func scheduleWatchRefreshIfNeeded(for url: URL) {
        guard YouTubeURLPolicy.isWatchURL(url), let id = YouTubeURLPolicy.videoID(from: url) else {
            return
        }
        guard watching != nil, watching?.videoID != id else { return }
        log("autoplay moved to \(id) — re-reading the page")
        // A stub for the new video rather than `nil`. Clearing it would take
        // the watch surface down and drop the viewer back into the feed mid
        // playback — the previous video's title is wrong, but the previous
        // video's *screen* is where they still are.
        watching = YouTubeWatchReader.Detail(
            videoID: id,
            title: "",
            channel: "",
            channelHref: "",
            channelAvatar: nil,
            subscribers: "",
            views: "",
            published: "",
            description: "",
            likes: "",
            isLiked: false,
            isSubscribed: false
        )
        canLoadMoreComments = true
        Task { await readWatchPage(withComments: false) }
    }

    func log(_ message: String) {
#if DEBUG
        fputs("[apYouTube] " + message + "\n", stderr)
#endif
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        guard YouTubeURLPolicy.allowsInApp(url) else { return }
        guard YouTubeURLPolicy.opensExternally(url) == false else {
            externalURL = url
            return
        }
        webViewStorage?.load(URLRequest(url: url))
    }

    func select(_ destination: YouTubeDestination) {
        guard destination != self.destination || feed == nil else { return }
        self.destination = destination
        routeTitle = ""
        goTo(destination.url)
    }

    func search(_ query: String) {
        guard let url = YouTubeURLPolicy.searchURL(for: query) else { return }
        destination = nil
        routeTitle = String(localized: "\"\(query)\" 검색 결과")
        goTo(url)
    }

    /// Opens a channel. The tiles need nothing new — a channel page serves the
    /// same lockups the home feed does, measured 69 of them — so this is an
    /// ordinary feed route with a header on top.
    func openChannel(href: String) {
        let trimmed = href.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") else { return }
        guard let url = URL(string: "https://www.youtube.com\(trimmed)"),
              YouTubeURLPolicy.allowsInApp(url) else { return }
        destination = nil
        // Named from the header once the read lands; until then the handle is
        // better than a blank title over a loading grid.
        routeTitle = trimmed
        goTo(url)
    }

    /// A route change invalidates whatever the grid is showing, and the read is
    /// keyed on the path so the next settle picks it up.
    private func goTo(_ url: URL) {
        feedReadPath = nil
        feed = nil
        didAttemptFeed = false
        isFeedUnreadable = false
        load(url)
    }

    func clearExternalURL() { externalURL = nil }

    /// Leaves the credential flow without finishing it.
    ///
    /// Back to the home feed rather than `goBack()`: Google's sign-in is a
    /// chain of pages, and stepping back through it one at a time is not what
    /// "cancel" means.
    func cancelSignIn() {
        select(.home)
    }

    /// Starts the credential flow.
    ///
    /// `/signin` is YouTube's own redirector into Google's form. It stays in
    /// the window — see `YouTubeURLPolicy.signInHost` — so Password AutoFill
    /// can offer a saved password for the domain the form is actually on.
    func signIn() {
        log("signIn(): presenting the sheet")
        isPresentingSignIn = true
    }

    /// Closes the sheet and asks the page who is signed in now.
    ///
    /// The sheet's web view is unloaded rather than kept: it is a credential
    /// form, and leaving one alive behind the app for a flow that is over is
    /// not something to find out about later.
    /// The viewer closing the sheet themselves.
    ///
    /// Distinct from `finishSignIn`: this makes no claim that anything was
    /// signed in, so it re-reads and lets the page say.
    func dismissSignIn() {
        confirmSignInTask?.cancel()
        confirmSignInTask = nil
        isPresentingSignIn = false
        signInWebViewStorage?.loadHTMLString("", baseURL: nil)
        Task {
            webViewStorage?.reload()
            try? await Task.sleep(for: .seconds(3))
            feedReadPath = nil
            await refreshFeed()
        }
    }

    /// The sheet's own web view.
    ///
    /// It shares `WKWebsiteDataStore.default()` with the browsing one, so the
    /// session the sign-in establishes is the session the feed then reads.
    ///
    /// **It deliberately has no navigation policy.** Google's flow crosses
    /// several hosts and adding them to `YouTubeURLPolicy` would widen what the
    /// *browsing* surface admits; everything inside this sheet is the auth flow
    /// by definition, so it is scoped by being a sheet rather than by a host
    /// list. It is closed the moment the flow lands back on YouTube.
    func obtainSignInWebView() -> WKWebView {
        if let signInWebViewStorage {
            signInWebViewStorage.load(URLRequest(url: YouTubeURLPolicy.signInURL))
            return signInWebViewStorage
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // Google serves its account form to a phone-shaped viewport more
        // reliably than to a desktop one, and the form is all this shows.
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        configuration.limitsNavigationsToAppBoundDomains = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = signInDelegate
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
#if DEBUG
        webView.isInspectable = true
#endif
        signInWebViewStorage = webView
        log("sign-in sheet loading \(YouTubeURLPolicy.signInURL.absoluteString)")
        webView.load(URLRequest(url: YouTubeURLPolicy.signInURL))
        return webView
    }

    /// Watches the sheet for the flow finishing.
    @ObservationIgnored private lazy var signInDelegate = YouTubeSignInDelegate { [weak self] url in
        guard let self else { return }
        // Landing back on YouTube is not the same as being signed in.
        //
        // **Closing here is what broke it.** Google's flow reaches
        // `youtube.com` and then keeps going — more redirects, more
        // `Set-Cookie` — and tearing the web view down at the first arrival cut
        // the chain that establishes the session. The sheet stayed, the form
        // was filled, and nothing was signed in.
        //
        // So arrival only starts the question; the page is asked whether it
        // actually knows the viewer before anything is dismissed.
        guard YouTubeURLPolicy.allowsInApp(url),
              YouTubeURLPolicy.isSignInURL(url) == false else { return }
        log("sign-in reached \(url.path) — confirming the session")
        confirmSignIn()
    }

    @ObservationIgnored private var confirmSignInTask: Task<Void, Never>?

    /// Asks the sheet's own page whether YouTube knows the viewer yet.
    ///
    /// Polls rather than waits a fixed delay: the number of redirects varies,
    /// and a delay long enough for the slow case is a delay everyone pays.
    /// Bounded, because a flow that never signs in must not hold the sheet
    /// open forever — the viewer can still cancel.
    private func confirmSignIn() {
        guard confirmSignInTask == nil, let webView = signInWebViewStorage else { return }
        confirmSignInTask = Task {
            defer { confirmSignInTask = nil }
            for attempt in 1...12 {
                try? await Task.sleep(for: .milliseconds(700))
                let result = try? await webView.evaluateJavaScript(
                    """
                    (function () {
                        try {
                            if (window.ytcfg && typeof window.ytcfg.get === 'function') {
                                return window.ytcfg.get('LOGGED_IN') === true;
                            }
                        } catch (e) {}
                        return !!document.querySelector('#avatar-btn');
                    })()
                    """,
                    in: nil,
                    in: .defaultClient
                )
                if (result as? Bool) == true {
                    log("sign-in confirmed after \(attempt) checks")
                    finishSignIn()
                    return
                }
            }
            log("sign-in: YouTube still does not report a session — leaving the sheet up")
        }
    }

    /// Closes the sheet once the session is real and hands it to the browsing
    /// web view.
    private func finishSignIn() {
        isPresentingSignIn = false
        // Unloaded only now. Doing it on arrival is what cut the redirect chain
        // that sets the session cookies.
        signInWebViewStorage?.loadHTMLString("", baseURL: nil)
        Task {
            webViewStorage?.reload()
            // Long enough for the reload to commit and YouTube to publish
            // `ytcfg`; the read that follows is what draws the feed.
            try? await Task.sleep(for: .seconds(3))
            feedReadPath = nil
            isSignedOut = false
            await refreshFeed()
        }
    }

    /// YouTube's account pages, which have no native equivalent and open in
    /// Safari rather than in the window.
    func openAccount() {
        log("openAccount(): handing \(YouTubeURLPolicy.accountURL.absoluteString) to Safari")
        externalURL = YouTubeURLPolicy.accountURL
    }

    // MARK: - What the shell asks of every service

    /// Whether the credential flow is on screen.
    ///
    /// The web view is revealed for it — the app never handles credentials, and
    /// the way to keep that true is to show the service's own form so Password
    /// AutoFill can offer a saved password for that domain. Same bargain the
    /// Netflix and Chzzk surfaces make.
    var isSigningIn: Bool {
        guard let currentURL else { return false }
        return YouTubeURLPolicy.isSignInURL(currentURL)
    }

    /// Whether a viewing is on, which is what takes the app's chrome down.
    ///
    /// Asked of the app's own state rather than of a URL. The browsing pane's
    /// URL says where the viewer is browsing, which since the panes were split
    /// is a different question entirely.
    var isWatching: Bool { watching != nil || short != nil }

    var canGoBack: Bool { webViewStorage?.canGoBack ?? false }
    var canGoForward: Bool { webViewStorage?.canGoForward ?? false }

    func goBack() { webViewStorage?.goBack() }
    func goForward() { webViewStorage?.goForward() }
    func reload() { webViewStorage?.reload() }

    /// Reloads whatever is playing. What the watch surface's "try again"
    /// presses — reloading the browse pane would leave the dead picture exactly
    /// where it was.
    func reloadPlayback() {
        guard let playbackWebViewStorage else { return }
        playbackWebViewStorage.reload()
    }

    /// Loads a viewing into the playback pane, building it if this is the first.
    private func loadPlayback(_ url: URL) {
        obtainPlaybackWebView().load(URLRequest(url: url))
    }

    /// Ends playback and gives the memory back.
    ///
    /// Blanked before it is released: a `WKWebView` that still holds a playing
    /// page goes on making sound for as long as something retains it, and
    /// "the video I closed is still talking" is a bug with no visible cause.
    private func tearDownPlayback() {
        playbackObservations = []
        playbackWebViewStorage?.stopLoading()
        playbackWebViewStorage?.loadHTMLString("", baseURL: nil)
        playbackWebViewStorage?.removeFromSuperview()
        playbackWebViewStorage = nil
        playbackURL = nil
    }

    func handleDeepLink(_ url: URL) {
        guard let target = YouTubeURLPolicy.youtubeURL(from: url) else { return }
        if let id = YouTubeURLPolicy.videoID(from: target) {
            // A link straight to a video is a viewing, so the watch surface has
            // to come up with it rather than the grid the app happens to be on.
            open(YouTubeCatalogReader.Tile(
                videoID: id,
                title: "",
                artwork: nil,
                channel: "",
                channelHref: "",
                avatar: nil,
                metadata: "",
                duration: "",
                kind: YouTubeURLPolicy.isShortsURL(target) ? .short : .video,
                progress: nil
            ))
            return
        }
        watching = nil
        feedReadPath = nil
        feed = nil
        didAttemptFeed = false
        load(target)
    }

    /// Switching services keeps this web view alive — that is what makes coming
    /// back instant — so without this it would go on playing into the surface
    /// that replaced it.
    ///
    /// Goes through YouTube's own player rather than through the `<video>`
    /// element: pausing the element under an ad leaves YouTube's ad state
    /// running, and its own pause is what the page expects.
    func pauseMediaForBackground() async {
        pollTask?.cancel()
        pollTask = nil
        _ = await runPlayerAPI(YouTubePlayerAPI.pauseSource)
    }

    // MARK: - Feed

    private func scheduleFeedReadIfNeeded(for url: URL) {
        guard isNativeGridEnabled,
              YouTubeURLPolicy.isWatchURL(url) == false,
              // Google's account host is not a feed. Sweeping it would scroll a
              // credential form for twenty seconds and report failure.
              YouTubeURLPolicy.isSignInURL(url) == false else { return }
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        guard feedReadPath != path else { return }
        feedReadPath = path
        Task { await refreshFeed() }
    }

    /// Asks again from scratch.
    ///
    /// **The signed-out surface needs a way out that is not signing in.** That
    /// verdict is partly a guess, and a viewer who is already signed in has to
    /// be able to say so — otherwise the only control on screen asks them to do
    /// something they have already done.
    func retryFeed() {
        feedReadPath = nil
        isSignedOut = false
        isFeedUnreadable = false
        Task { await refreshFeed() }
    }

    /// Reads the feed into `feed`. A failure leaves the previous value alone —
    /// a transient miss should not blank a grid the viewer is looking at.
    ///
    /// Retries, because the first read routinely lands before YouTube has
    /// mounted anything, and because a read taken while the document was
    /// hidden is worth taking again rather than believing.
    func refreshFeed() async {
        guard isNativeGridEnabled, isFeedLoading == false else { return }
        isFeedLoading = true
        defer {
            isFeedLoading = false
            didAttemptFeed = true
        }

        var lastRead: YouTubeCatalogReader.Feed?

        for attempt in 1...3 {
            guard let read = await readFeed(sweeping: true) else {
                log("feed attempt \(attempt): nothing came back")
                if attempt < 3 { try? await Task.sleep(for: .seconds(2)) }
                continue
            }
            lastRead = read
            log("feed attempt \(attempt): \(read.tileCount) tiles in \(read.sections.count)"
                + " sections, markup \(read.markup), swept \(read.sweptTiles),"
                + " visibility \(read.visibility)")
            log("feed attempt \(attempt): signed \(read.isSignedIn ? "in" : (read.isSignedOut ? "out" : "?"))"
                + " (flag \(read.signedOutFlag))")

            // **Only YouTube saying so outright ends the loop.**
            //
            // `isSignedOut` is partly an inference — an empty feed the page
            // could not explain — and acting on it here meant the *first*
            // attempt decided the question. The first read routinely lands
            // before YouTube has mounted a tile or published `ytcfg`, which is
            // exactly why there are three of them, so a signed-in viewer got a
            // sign-in wall whenever the read was early.
            //
            // It went unnoticed while opening a video navigated this same web
            // view: coming back re-read the page and the second verdict was
            // usually right. The browsing pane does not move any more, so the
            // wrong verdict simply stayed on screen.
            if read.signedOutFlag == 1 {
                isSignedOut = true
                feed = nil
                isFeedUnreadable = false
                return
            }
            if read.isUsable {
                feed = read
                isSignedOut = false
                isFeedUnreadable = false
                return
            }
            if attempt < 3 { try? await Task.sleep(for: .seconds(2)) }
        }

        // Three tries and nothing usable. *Now* the inference is worth acting
        // on: a signed-out home has no tiles, so an unexplained empty feed is
        // most likely an account that is not signed in — and guessing the other
        // way leaves no way to reach the credential flow at all.
        isSignedOut = lastRead?.isSignedOut ?? false
        if isSignedOut {
            feed = nil
            isFeedUnreadable = false
            return
        }

        // A feed that never arrived is not proof of anything about the
        // account, but it must not be a dead end either: the account menu
        // always offers sign-in, so there is a way forward from here.
        isFeedUnreadable = feed == nil
    }

    private func readFeed(sweeping: Bool = true) async -> YouTubeCatalogReader.Feed? {
        let json = await evaluate(
            YouTubeCatalogReader.source,
            arguments: ["withSweep": sweeping],
            pane: .browse
        )
        guard let json else { return nil }
        return YouTubeCatalogReader.decode(json: json)
    }

    /// A harvest posted mid-sweep.
    ///
    /// Drawn as soon as it arrives, and only ever forward: a later post with
    /// fewer tiles than the grid already shows is a page that recycled
    /// something, not a feed that shrank.
    private func applyPartialFeed(_ json: String) {
        guard let read = YouTubeCatalogReader.decode(json: json), read.isUsable else { return }
        if read.isSignedOut {
            isSignedOut = true
            feed = nil
            return
        }
        isSignedOut = false
        isFeedUnreadable = false
        guard read.tileCount >= (feed?.tileCount ?? 0) else { return }
        feed = read
    }

    func setNativeGridEnabled(_ enabled: Bool) {
        guard enabled != isNativeGridEnabled else { return }
        isNativeGridEnabled = enabled
        defaults.set(enabled, forKey: DefaultsKey.nativeGrid)
        if enabled {
            feedReadPath = nil
            if let currentURL { scheduleFeedReadIfNeeded(for: currentURL) }
        }
    }

    // MARK: - Watching

    /// Opens a tile. There is no modal to read first — YouTube has none — so
    /// this navigates and then reads the page it landed on.
    func open(_ tile: YouTubeCatalogReader.Tile) {
        // A Short goes to its own surface. Opening one into the landscape watch
        // view is what the audit found: a scrub bar across thirty seconds, and
        // no way to reach the next one.
        if tile.kind == .short {
            watching = nil
            short = YouTubeShortsReader.Short(
                videoID: tile.videoID,
                title: tile.title,
                channel: tile.channel,
                channelHref: tile.channelHref,
                likes: "",
                isLiked: false,
                hasNext: false,
                hasPrevious: false
            )
            watchPresentation = .full
            watchArtwork = tile.artwork
            loadPlayback(YouTubeURLPolicy.shortsURL(id: tile.videoID))
            Task { await readShort() }
            return
        }

        let url = switch tile.kind {
        case .short:
            YouTubeURLPolicy.shortsURL(id: tile.videoID)
        case .video, .playlist:
            // The queue the tile was sitting in travels with it. Without the
            // playlist id a mix plays its first video alone, which is not what
            // a mix tile offers.
            YouTubeURLPolicy.watchURL(id: tile.videoID, playlistID: tile.playlistID)
        }
        // Optimistic, so the surface has a name and artwork to draw while the
        // page loads rather than a spinner over nothing.
        watching = YouTubeWatchReader.Detail(
            videoID: tile.videoID,
            title: tile.title,
            channel: tile.channel,
            channelHref: tile.channelHref,
            channelAvatar: tile.avatar,
            subscribers: "",
            views: tile.metadata,
            published: "",
            description: "",
            likes: "",
            isLiked: false,
            isSubscribed: false
        )
        canLoadMoreComments = true
        didReadWatchPage = false
        watchPresentation = .full
        watchArtwork = tile.artwork
        playlists = YouTubePlaylists.Menu()
        loadPlayback(url)
        watchReadTask = Task { await readWatchPage(withComments: false) }
    }

    /// Whether the full watching surface is the thing that owns this video's
    /// picture on screen.
    ///
    // MARK: - Playlists

    /// Opens YouTube's save dialog and reads what is in it.
    func loadPlaylists() async {
        guard watching != nil, isLoadingPlaylists == false else { return }
        isLoadingPlaylists = true
        defer { isLoadingPlaylists = false }
        let json = await evaluate(YouTubePlaylists.readSource)
        guard let json, let menu = YouTubePlaylists.decode(json: json) else {
            log("playlists: nothing came back")
            return
        }
        playlists = menu
        log("playlists: \(menu.playlists.count), open \(menu.isOpen)"
            + (menu.reason.map { " — \($0)" } ?? ""))
    }

    /// Saves to, or removes from, one playlist — by pressing YouTube's own row.
    ///
    /// The whole list is read back rather than the one row flipped locally:
    /// YouTube can refuse, and a control that claims a save that did not happen
    /// is worse than one that does nothing.
    func togglePlaylist(_ id: Int) {
        guard isLoadingPlaylists == false else { return }
        Task {
            isLoadingPlaylists = true
            defer { isLoadingPlaylists = false }
            let json = await evaluate(YouTubePlaylists.toggleSource(index: id))
            guard let json, let menu = YouTubePlaylists.decode(json: json),
                  menu.playlists.isEmpty == false else {
                log("playlist \(id): refused")
                return
            }
            playlists = menu
        }
    }

    /// Shuts YouTube's dialog behind the app's own menu.
    func closePlaylists() {
        Task {
            _ = await evaluate(YouTubePlaylists.closeSource)
            playlists = YouTubePlaylists.Menu()
        }
    }

    /// Puts the grid back and leaves the video running.
    func sendPlaybackToBackground() {
        guard watching != nil else { return }
        watchPresentation = .background
    }

    /// Back to the full surface.
    func returnToPlayback() {
        guard watching != nil else { return }
        watchPresentation = .full
    }

    func closeWatching() {
        watching = nil
        watchPresentation = .full
        watchArtwork = nil
        watchReadTask?.cancel()
        watchReadTask = nil
        pollTask?.cancel()
        pollTask = nil
        playerState = YouTubePlayerAPI.State()
        spherical = YouTubePlayerAPI.Spherical()
        tracks = YouTubeTrackMenu.Menus()
        // **Nothing is navigated back to.** The browsing pane never left, so
        // closing a video simply takes the playing one away and the grid is
        // still exactly where the viewer put it — including the channel page
        // they opened the video from, which the single-pane version had to
        // reconstruct from a restoration URL and often got wrong.
        tearDownPlayback()
    }

    /// Reads the watch page. Comments are behind a page sweep, so the first
    /// read skips them — the viewer is looking at the picture — and the
    /// comments panel asks for them when it opens.
    func readWatchPage(withComments: Bool) async {
        let json = await evaluate(YouTubeWatchReader.source, arguments: ["withComments": withComments])
        guard let json,
              let detail = YouTubeWatchReader.decode(json: json) else {
            log("watch read: nothing came back")
            return
        }
        watching = detail
        didReadWatchPage = true
        log("watch read: \(detail.title.isEmpty ? "<no title>" : detail.title)"
            + ", \(detail.chapters.count) chapters, \(detail.related.count) related"
            + ", \(detail.comments.count) comments")
    }

    /// **Reads comments, and only comments.**
    ///
    /// This used to call the full page reader with `withComments: true`, which
    /// waited for the title a second time, re-read the metadata, the chapters
    /// and the related column, and only then swept for threads — all of it
    /// seconds after the same read had already landed, and none of it changed.
    /// That double read is most of why the panel took as long as it did.
    ///
    /// The sort options are read afterwards rather than before: they need
    /// YouTube's own dropdown opened and shut again, and nothing about the
    /// threads waits on them.
    func loadComments() async {
        // The first read is already in flight when a video opens. Waiting for
        // it costs nothing the viewer sees — the picture is what they are
        // looking at — and it keeps two sweeps off the same scroll position.
        await watchReadTask?.value
        guard let watching, watching.commentsLoaded == false, isLoadingComments == false else {
            return
        }
        isLoadingComments = true
        defer { isLoadingComments = false }

        let json = await evaluate(YouTubeWatchReader.commentsSource)
        guard let json, let read = YouTubeWatchReader.decodeComments(json: json) else {
            log("comments: nothing came back")
            return
        }
        self.watching?.comments = read.comments
        self.watching?.commentHeader = read.header
        self.watching?.commentsLoaded = true
        log("comments: \(read.comments.count) threads, header \(read.header)")

        await refreshCommentSortOptions()
    }

    /// Reads YouTube's sort options by opening its dropdown and shutting it
    /// again — they are not in the page until it is open, the same way
    /// Netflix's season menu was not.
    private func refreshCommentSortOptions() async {
        guard commentSortOptions.isEmpty else { return }
        let json = await evaluate(YouTubeWatchReader.commentSortOptionsSource)
        guard let json,
              let read = YouTubeWatchReader.decodeSortOptions(json: json) else { return }
        commentSortOptions = read.options
        selectedCommentSort = read.selected
        log("comment sort: \(read.options.map(\.name).joined(separator: ", "))")
    }

    /// Expands one thread's replies through YouTube's own control.
    ///
    /// The index is the thread's position in the page, which is where the
    /// comment in hand came from — `comment-<i>`. Nothing is guessed about
    /// which thread is which.
    func expandReplies(for comment: YouTubeWatchReader.Comment) {
        guard 
              let index = Int(comment.id.replacingOccurrences(of: "comment-", with: "")),
              let position = watching?.comments.firstIndex(where: { $0.id == comment.id }),
              watching?.comments[position].repliesLoaded == false else { return }

        Task {
            let json = await evaluate(YouTubeWatchReader.expandRepliesSource(threadIndex: index))
            guard let json,
                  let read = YouTubeWatchReader.decodeReplies(json: json) else {
                log("replies for \(comment.id): nothing came back")
                return
            }
            guard var detail = watching,
                  let slot = detail.comments.firstIndex(where: { $0.id == comment.id }) else {
                return
            }
            detail.comments[slot].replies = read.replies
            detail.comments[slot].hasMoreReplies = read.hasMore
            // Marked loaded even when nothing came back, so a thread whose
            // replies YouTube will not serve stops asking on every tap.
            detail.comments[slot].repliesLoaded = true
            watching = detail
            log("replies for \(comment.id): \(read.replies.count), more \(read.hasMore)")
        }
    }

    /// Re-sorts through YouTube's own dropdown and re-reads.
    ///
    /// The list is replaced rather than merged: the first page of 최신순 has
    /// nothing to do with the first page of 인기순, and appending one to the
    /// other would produce an order that is neither.
    func setCommentSort(_ index: Int) {
        guard isLoadingComments == false else { return }
        Task {
            isLoadingComments = true
            defer { isLoadingComments = false }
            let json = await evaluate(YouTubeWatchReader.sortCommentsSource(index: index))
            struct Sorted: Decodable { let ok: Bool; let reason: String? }
            guard let json,
                  let data = json.data(using: .utf8),
                  let sorted = try? JSONDecoder().decode(Sorted.self, from: data),
                  sorted.ok else {
                log("comment sort: refused")
                return
            }
            selectedCommentSort = index
            canLoadMoreComments = true
            await readWatchPage(withComments: true)
        }
    }

    /// Steps the page again for the next page of comments. YouTube appends in
    /// place, so this re-reads rather than diffing, and whether there was
    /// anything more is YouTube's answer rather than a count the app keeps.
    func loadMoreComments() async {
        guard 
              isLoadingComments == false,
              canLoadMoreComments else { return }
        isLoadingComments = true
        defer { isLoadingComments = false }

        let json = await evaluate(YouTubeWatchReader.moreCommentsSource)
        guard let json,
              let more = YouTubeWatchReader.decodeMoreComments(json: json) else {
            log("more comments: nothing came back")
            return
        }
        canLoadMoreComments = more.grew
        watching?.comments = more.comments
        watching?.commentHeader = more.header
        log("more comments: now \(more.comments.count), grew \(more.grew)")
    }

    // MARK: - Transport

    private func schedulePlayerPollIfNeeded(for url: URL) {
        guard YouTubeURLPolicy.isWatchURL(url) else {
            pollTask?.cancel()
            pollTask = nil
            isTransportVisible = true
            return
        }
        guard pollTask == nil else { return }
        revealTransport()
        pollTask = Task { [weak self] in
            // YouTube has to build its player before any of this answers, and
            // on a fresh watch page that is also when the pre-roll runs.
            try? await Task.sleep(for: .seconds(2))
            await self?.checkPlayerAPI()
            while Task.isCancelled == false {
                await self?.refreshPlayerState()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func checkPlayerAPI() async {
        // Reported rather than stored: nothing draws from it, and a flag no
        // surface reads is a flag that goes stale unnoticed. The log is what
        // this is for — a build where YouTube has moved the player should say
        // so rather than leave every control quietly dead.
        let reachable = await runPlayerAPI(YouTubePlayerAPI.probeSource)
        log("player api: \(reachable ? "reachable" : "NOT reachable")")
        await refreshSpherical()
    }

    func refreshPlayerState() async {
        let json = await evaluate(YouTubePlayerAPI.stateSource, in: .page)
        guard let json,
              let state = YouTubePlayerAPI.decodeState(json: json) else { return }

        // An ad starting is worth saying once rather than every tick.
        if state.isAd != playerState.isAd {
            log("ad: \(state.isAd ? "started" : "ended")")
        }
        playerState = state
    }

    func refreshSpherical() async {
        let json = await evaluate(YouTubePlayerAPI.sphericalStateSource, in: .page)
        guard let json,
              let read = YouTubePlayerAPI.decodeSpherical(json: json) else { return }
        spherical = read
        if read.isSphericalContent {
            log("360: content yes, renderer \(read.isEngaged ? "engaged" : "NOT engaged")"
                + ", webgl class \(read.hasWebGLClass)")
        }
    }

    /// Seeks. Refused outright during an ad: `getCurrentTime` reports 0 on a
    /// pre-roll and freezes at the break on a mid-roll, so a seek issued then
    /// lands on the main video underneath the ad.
    func seek(to seconds: Double) {
        guard playerState.isScrubbable else { return }
        Task {
            _ = await runPlayerAPI(YouTubePlayerAPI.seekSource(to: max(0, seconds)))
            await refreshPlayerState()
        }
    }

    func nudge(by seconds: Double) {
        guard playerState.isScrubbable else { return }
        seek(to: max(0, playerState.currentTime + seconds))
    }

    func togglePlayPause() {
        let wasPlaying = playerState.isPlaying
        Task {
            _ = await runPlayerAPI(wasPlaying
                ? YouTubePlayerAPI.pauseSource
                : YouTubePlayerAPI.playSource)
            await refreshPlayerState()
        }
    }

    /// Presses YouTube's own skip control, when YouTube has drawn one.
    ///
    /// Guarded on `canSkipAd` so the app cannot ask for a skip that is not on
    /// offer — the state comes from the page rather than from a timer of the
    /// app's own.
    func skipAd() {
        guard playerState.isAd, playerState.canSkipAd else { return }
        Task {
            let pressed = await runPlayerAPI(YouTubePlayerAPI.skipAdSource)
            log("skip ad: \(pressed ? "pressed" : "no button")")
            await refreshPlayerState()
        }
    }

    func setRate(_ rate: Double) {
        Task {
            _ = await runPlayerAPI(YouTubePlayerAPI.setRateSource(rate))
            await refreshTracks()
        }
    }

    // MARK: - Shorts

    func readShort() async {
        let json = await evaluate(YouTubeShortsReader.source)
        guard let json,
              let read = YouTubeShortsReader.decode(json: json), read.isUsable else {
            log("short: nothing came back")
            return
        }
        short = read
        log("short \(read.videoID): \(read.title.isEmpty ? "<no title>" : read.title)"
            + ", next \(read.hasNext), previous \(read.hasPrevious)")
    }

    /// Pages to the next or previous Short through YouTube's own control.
    ///
    /// The app is not choosing what comes next — it is pressing the button the
    /// viewer would have swiped, and YouTube decides. The same bargain every
    /// other press in this app makes.
    func pageShort(next: Bool) {
        guard isPagingShort == false else { return }
        Task {
            isPagingShort = true
            defer { isPagingShort = false }
            let json = await evaluate(YouTubeShortsReader.paginateSource(next: next))
            struct Moved: Decodable { let ok: Bool; let reason: String? }
            if let json,
               let data = json.data(using: .utf8),
               let moved = try? JSONDecoder().decode(Moved.self, from: data),
               moved.ok == false {
                log("short paging: \(moved.reason ?? "refused")")
                return
            }
            await readShort()
        }
    }

    func closeShort() {
        short = nil
        let back = destination ?? .shorts
        load(back.url)
    }

    // MARK: - Docking

    private func handlePlayerPhase(_ phase: NetflixPlayerBridge.Phase) {
        switch phase {
        case .docked:
            playbackSurface = .docked
        case .undocked:
            playbackSurface = .window
        case .report(let detail):
            log("player: \(detail)")
        }
    }

    /// Hands the picture to the system player, which is the one route into a
    /// visionOS Environment.
    ///
    /// Refused during an ad. The handoff lifts the `<video>` out of the page,
    /// and doing that mid-ad hands the system player the *ad* — with YouTube's
    /// own skip control left behind in a page nobody is looking at.
    func dockToEnvironment() {
        guard playerState.isAd == false else {
            log("docking refused: an ad is playing")
            return
        }
        supplyNowPlaying()
        evaluateInPage(NativeVideoHandoff.enterSource)
    }

    func undockFromEnvironment() {
        evaluateInPage(NativeVideoHandoff.leaveSource)
    }

    /// Hands the system the title before it needs it. YouTube does set
    /// `mediaSession` metadata itself, but not always before the picture
    /// arrives, and the app already knows the name from the page it just read.
    private func supplyNowPlaying() {
        guard let detail = watching else { return }
        evaluateInPage(YouTubePlayerAPI.supplyMetadataSource(
            title: detail.title,
            subtitle: detail.channel,
            artwork: detail.channelAvatar?.absoluteString ?? ""
        ))
    }

    private func evaluateInPage(_ source: String) {
        pane(.playback)?.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    // MARK: - Write actions

    /// Presses YouTube's own like button.
    ///
    /// Optimistic, then corrected: YouTube redraws its own control, but a
    /// button that waits a round trip to answer reads as a button that missed.
    /// The same shape `NetflixWebSession.rateTitle` uses.
    func toggleLike() {
        guard var detail = watching else { return }
        detail.isLiked.toggle()
        watching = detail
        Task {
            let json = await evaluate(YouTubeWatchReader.likeSource)
            guard let json,
                  let action = YouTubeWatchReader.decodeAction(json: json), action.ok else {
                log("like: YouTube's own control is gone")
                return
            }
            // What YouTube ended up believing, which is not always what was
            // asked for — a press can be refused while signed out.
            if var detail = watching {
                detail.isLiked = action.isLiked ?? detail.isLiked
                if let likes = action.likes, likes.isEmpty == false { detail.likes = likes }
                watching = detail
            }
        }
    }

    /// Subscribes to whatever channel the current surface is showing.
    ///
    /// **Only ever subscribes.** YouTube puts a confirmation dialog in front of
    /// unsubscribing, and clicking through someone's confirmation on their
    /// behalf is not something a wrapper should do quietly — that one is left
    /// to YouTube's own control.
    func toggleSubscribe() {
        Task {
            // Both surfaces have this control — the watch page's owner row and
            // the channel header in the grid — and they are different pages
            // now, so the press has to go to the one being looked at.
            let json = await evaluate(
                YouTubeWatchReader.subscribeSource,
                pane: watching == nil ? .browse : .playback
            )
            guard let json,
                  let action = YouTubeWatchReader.decodeAction(json: json) else {
                log("subscribe: nothing came back")
                return
            }
            if action.ok == false {
                log("subscribe: \(action.reason)")
                // Already subscribed is not a failure to report to the viewer —
                // unsubscribing is YouTube's own flow, so this says so and
                // leaves the control where it is.
                if action.isSubscribed == true { await refreshSubscribeState() }
                return
            }
            await refreshSubscribeState()
        }
    }

    /// Re-reads whichever surface is showing, so the subscribe control reflects
    /// YouTube rather than the app's guess.
    private func refreshSubscribeState() async {
        if watching != nil {
            await readWatchPage(withComments: watching?.commentsLoaded ?? false)
        } else {
            await refreshFeed()
        }
    }

    // MARK: - Track menus

    /// Reads the four menus off the player. A lookup rather than a round trip
    /// through YouTube's own settings popup — which is what `NetflixTrackMenu`
    /// had to do, and what came back from the device empty.
    func refreshTracks() async {
        guard isWatching else { return }
        let json = await evaluate(YouTubePlayerAPI.trackMenuSource, in: .page)
        guard let json,
              let read = YouTubeTrackMenu.decode(json: json) else {
            log("tracks: nothing read")
            return
        }
        tracks = read
        log("tracks: captions \(read.captions.count), audio \(read.audio.count),"
            + " qualities \(read.qualities.count), rate \(read.rate)")
    }

    /// Turns a subtitle track on, or off when `index` is nil.
    ///
    /// The index is a position in the player's own tracklist, which is where
    /// the menu's rows came from — asking for a language by name would mean
    /// synthesising a track object YouTube never handed out.
    func selectCaption(_ index: Int?) {
        Task {
            let applied: Bool
            if let index {
                applied = await runPlayerAPI(YouTubePlayerAPI.selectCaptionSource(index: index))
            } else {
                applied = await runPlayerAPI(YouTubePlayerAPI.disableCaptionsSource)
            }
            log("captions: \(index.map(String.init) ?? "off") \(applied ? "ok" : "refused")")
            // YouTube takes a moment to settle on the new track; reading back is
            // what moves the tick in the menu.
            try? await Task.sleep(for: .milliseconds(500))
            await refreshTracks()
        }
    }

    func selectAudioTrack(_ index: Int) {
        Task {
            let applied = await runPlayerAPI(YouTubePlayerAPI.selectAudioTrackSource(index: index))
            log("audio: \(index) \(applied ? "ok" : "refused")")
            try? await Task.sleep(for: .milliseconds(500))
            await refreshTracks()
        }
    }

    /// Asking for `auto` does not restore the previous level at once — measured
    /// still reporting the old one a second later, because auto adapts rather
    /// than jumps. So the read back is delayed enough to catch the change
    /// without pretending it is instant.
    func setQuality(_ level: String) {
        Task {
            let applied = await runPlayerAPI(YouTubePlayerAPI.setQualitySource(level))
            log("quality: \(level) \(applied ? "ok" : "refused")")
            try? await Task.sleep(for: .seconds(2))
            await refreshTracks()
        }
    }

    /// Once per video, a few seconds in. The captions module is not in the page
    /// until `loadModule` brings it in, and doing that on every KVO tick while a
    /// route settles would be a round trip per tick.
    private func scheduleTrackReadIfNeeded() {
        guard isWatching else {
            didReadTracksForVideo = nil
            if tracks.isEmpty == false { tracks = YouTubeTrackMenu.Menus() }
            return
        }
        // A watch route always has an id; `isWatching` is what guarantees it.
        // This used to reach for a placeholder URL to force-unwrap against,
        // which was a lie told to the optional rather than a fact about the
        // route.
        guard let playbackURL, let id = YouTubeURLPolicy.videoID(from: playbackURL) else { return }
        guard didReadTracksForVideo != id else { return }
        didReadTracksForVideo = id
        Task {
            // After the pre-roll, which is when the player is finally built and
            // the module can load. Reading during an ad returns the ad's own
            // player state and no tracks at all.
            try? await Task.sleep(for: .seconds(5))
            await refreshTracks()
        }
    }

    func setSpherical(yaw: Double, pitch: Double, fov: Double) {
        guard spherical.isUsable else { return }
        Task {
            _ = await runPlayerAPI(
                YouTubePlayerAPI.setSphericalSource(yaw: yaw, pitch: pitch, fov: fov)
            )
            await refreshSpherical()
        }
    }

    /// Runs an injected source and hands back whatever string it answered with.
    ///
    /// Fourteen call sites had written this out: fetch the web view, call, cast
    /// to `String`, and treat every failure as nil. The shape is the same every
    /// time and the differences that matter — which world, which arguments —
    /// stay at the call site.
    ///
    /// `.defaultClient` by default. The player sources are the exception and
    /// pass `.page`: YouTube's controls are expandos on its own element, and an
    /// isolated world gets a wrapper for that element without them.
    private func evaluate(
        _ source: String,
        arguments: [String: Any] = [:],
        in world: WKContentWorld = .defaultClient,
        pane target: Pane = .playback
    ) async -> String? {
        guard let webView = pane(target) else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            source,
            arguments: arguments,
            in: nil,
            contentWorld: world
        )
        return result as? String
    }

    /// Runs a player source in the page world and reports whether it took.
    ///
    /// Kept separate from `evaluate` because these answer with a boolean rather
    /// than with JSON — every one of them returns `false` instead of throwing,
    /// so a build where YouTube has moved the player falls through.
    @discardableResult
    private func runPlayerAPI(_ source: String) async -> Bool {
        guard let webView = pane(.playback) else { return false }
        let result = try? await webView.callAsyncJavaScript(
            source,
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        if let flag = result as? Bool { return flag }
        // The state sources answer with JSON rather than a boolean; reaching
        // here with a string still means the player was found.
        return result is String
    }

    func revealTransport() {
        isTransportVisible = true
        transportHideToken += 1
        let issued = transportHideToken
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard transportHideToken == issued,
                  playerState.isPlaying,
                  // The transport never hides over an ad. It is the only thing
                  // on screen saying why the picture is not the video.
                  playerState.isAd == false else { return }
            isTransportVisible = false
        }
    }

    func toggleTransport() {
        if isTransportVisible {
            transportHideToken += 1
            isTransportVisible = false
        } else {
            revealTransport()
        }
    }
}

extension YouTubeWebSession: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        guard YouTubeURLPolicy.allowsInApp(url) else {
            // Off YouTube's hosts entirely. The credential flow is the one
            // exception and it has its own sheet — see `YouTubeSignInSheet`.
            log("main webview -> EXTERNAL (host refused): \(url.absoluteString.prefix(120))")
            externalURL = url
            return .cancel
        }
        guard YouTubeURLPolicy.opensExternally(url) == false else {
            log("main webview -> EXTERNAL (route): \(url.absoluteString.prefix(120))")
            externalURL = url
            return .cancel
        }
        log("main webview nav \(navigationAction.navigationType.rawValue): \(url.absoluteString.prefix(120))")
        // **A pressed link is re-issued as a programmatic load.**
        //
        // `WKWebView` honours universal links for `.linkActivated`
        // navigations, and every YouTube URL is one — so a press on anything in
        // the page handed the URL to the installed YouTube app and left this
        // one behind. It does not do that for navigations the app issues
        // itself, so cancelling and re-loading is what keeps the viewer here.
        if navigationAction.navigationType == .linkActivated {
            webView.load(URLRequest(url: url))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The browsing pane only. Where the viewer was browsing is worth coming
        // back to next launch; the video they had open is not.
        guard webView === webViewStorage else { return }
        if let url = webView.url, let restorable = YouTubeURLPolicy.restorationURL(from: url) {
            defaults.set(restorable.absoluteString, forKey: DefaultsKey.lastURL)
        }
    }
}
