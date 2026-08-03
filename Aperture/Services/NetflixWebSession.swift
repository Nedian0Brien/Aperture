import Foundation
import Observation
// For `withAnimation` and `UIImage`. The transport's visibility and the scrub
// preview are both driven from here — a tap on the picture arrives through the
// web bridge, not through a gesture SwiftUI saw — so the animation has to be
// started where the change happens.
import SwiftUI
import WebKit

@MainActor
@Observable
final class NetflixWebSession: NSObject {
    struct NavigationFailure: Equatable, Sendable {
        let title: String
        let message: String
        let canRetry: Bool
    }

    private enum DefaultsKey {
        static let lastURL = "netflix.lastSafeURL"
    }

    private static let externalURLSchemes: Set<String> = ["http", "https", "mailto", "itms-apps"]

    private let defaults: UserDefaults
    @ObservationIgnored private lazy var titleBridge = NetflixTitleBridge { [weak self] request in
        self?.handleTitleRequest(request)
    }
    @ObservationIgnored private lazy var playerBridge = NetflixPlayerBridge { [weak self] phase in
        self?.handlePlayerPhase(phase)
    }
    @ObservationIgnored private lazy var inlinePlayerBridge = NetflixInlinePlayerBridge(
        onState: { [weak self] state in self?.playerState = state },
        onSurfaceTap: { [weak self] in self?.toggleTransport() }
    )
    /// What the page says about playback, for the app's own transport.
    private(set) var playerState = NetflixInlinePlayer.State()

    /// Which surface the picture is on.
    ///
    /// There is no state machine here any more, and that is the point. The one
    /// this replaces existed to reconcile two signals that could arrive in
    /// either order — fullscreen being up, and the route becoming a watch
    /// route — and every one of its states needed a deadline, because a window
    /// covered by a release signal that never arrives is worse than a window
    /// that was never covered. Playing in the window removes the first signal
    /// altogether, and with it the reconciliation.
    enum PlaybackSurface: Sendable {
        /// The app's own window, with the app's own transport. The default,
        /// and the only place scrubbing works.
        case window
        /// Handed to the system player, which is the one route to docking the
        /// picture into a visionOS Environment — and which costs the transport
        /// for as long as it lasts. See `NativeVideoHandoff`.
        case docked
    }

    private(set) var playbackSurface = PlaybackSurface.window

    /// What is playing, kept for the card the transport shows beside it.
    ///
    /// Held here rather than read from `titleDetail`, which is cleared the
    /// moment the sheet dismisses — and the sheet dismisses in the same breath
    /// as play is pressed.
    struct NowPlaying: Equatable, Sendable {
        var name: String
        var facts: String
        var synopsis: String
    }

    private(set) var nowPlaying: NowPlaying?

    /// Netflix's own label for the episode, when there is one.
    private(set) var nowPlayingEpisode: String?

    /// Whether the transport is on screen.
    ///
    /// A tap on the picture toggles it and it stands down on its own while
    /// something is playing — the same bargain every video player makes. It
    /// stays up while paused, because a paused picture is one the viewer is
    /// looking at rather than watching.
    private(set) var isTransportVisible = true
    @ObservationIgnored private var transportHideToken = 0

    /// Plain assignments. Wrapping these in `withAnimation` did nothing —
    /// an ornament's `visibility` is not an animatable change, and neither
    /// `.transition` nor an ambient transaction reaches it. Whatever the
    /// viewer saw was the system's raw swap.
    ///
    /// The motion lives on the ornament's *content* instead, which is the one
    /// thing that does animate. See `transportChrome` in
    /// `NetflixExperienceView`.
    private func toggleTransport() {
        if isTransportVisible {
            transportHideToken += 1
            setTransportVisible(false)
        } else {
            revealTransport()
        }
    }

    /// The picture steps back whenever the controls come forward, and brightens
    /// again when they go.
    private func setTransportVisible(_ visible: Bool) {
        isTransportVisible = visible
        evaluateInPage(NetflixInlinePlayer.setDimSource(visible))
    }

    /// Called by the transport's own controls as well as by a tap: pressing
    /// something should not be followed by the thing you pressed disappearing.
    func revealTransport() {
        setTransportVisible(true)
        transportHideToken += 1
        let issued = transportHideToken
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard transportHideToken == issued, isWatching, playerState.isPaused == false else {
                return
            }
            setTransportVisible(false)
        }
    }

    /// Netflix's audio and subtitle rows, as last read. Empty until a viewing
    /// has settled, and empty for good if Netflix's menu cannot be found — the
    /// native menus simply do not offer anything, and its own control is still
    /// there behind them.
    private(set) var tracks = NetflixTrackMenu.Tracks()
    @ObservationIgnored private var didReadTracksForPath: String?

    /// Cinema dimming, as a control rather than as something that merely
    /// happens. It is the same gesture as dimming the lights, and dimming the
    /// lights is a choice.
    private(set) var isDimmingSurroundings = true

    func setDimmingSurroundings(_ on: Bool) {
        isDimmingSurroundings = on
        defaults.set(on, forKey: Self.dimmingKey)
    }

    /// Whether the app's own theatre is up. Tracked here rather than in the
    /// view because opening it and dismissing it happen in different places,
    /// and because the answer has to survive the transport ornament being
    /// rebuilt underneath it.
    private(set) var isCinemaOpen = false

    func setCinemaOpen(_ open: Bool) {
        isCinemaOpen = open
    }

    private static let dimmingKey = "netflix.dimSurroundings"
    private static let rowScrollingRetiredKey = "netflix.rowScrolling.retired"

    /// These keys date from when the app wrapped one service, so they were
    /// written unnamespaced: `web.pageTreatments`, `web.nativeRows` and the
    /// rest. Two services later that prefix means nothing and is the obvious
    /// name for a future one to reach for. See `FRAGMENTATION.md`.
    ///
    /// **Copied rather than renamed.** Every one of these is a preference
    /// somebody may have set deliberately — `rowScrolling` in particular is
    /// *off* for a reason, and its companion marker records that it has already
    /// been switched off once. Renaming the constant alone would have silently
    /// reset all of them to their defaults on the next launch.
    static let renamedKeys = [
        "web.pageTreatments": NetflixPageTreatments.defaultsKey,
        "web.rowScrolling": NetflixRowScrolling.defaultsKey,
        "web.nativeRows": NetflixCatalogReader.defaultsKey,
        "web.dimSurroundings": dimmingKey,
        "web.rowScrolling.retired": rowScrollingRetiredKey
    ]

    /// What to write and what to drop, given whatever the old keys hold.
    ///
    /// **Pure, and that is deliberate.** The obvious shape for this is a method
    /// that reads and writes `defaults` directly, and it cannot be tested:
    /// the test host is the app itself, so by the time a test runs, the real
    /// `NetflixWebSession` has already written these very keys into the app's
    /// own domain — and a scratch `UserDefaults` suite still searches that
    /// domain. Every assertion about "this key is unset" was answered by the
    /// host app instead of by the store under test. So the decision is separated
    /// from the store, and the decision is what the suite covers.
    ///
    /// A key absent from `stored` yields no write at all. That matters more than
    /// it looks: writing a `false` for a key nobody ever set would turn a
    /// registered default of `true` into a stored `false`, switching page
    /// treatments and the native rows off for every viewer who had never touched
    /// either.
    static func namespacedMigration(
        from stored: [String: Any]
    ) -> (writes: [String: Any], removals: [String]) {
        var writes: [String: Any] = [:]
        var removals: [String] = []
        for (old, new) in renamedKeys {
            guard let value = stored[old] else { continue }
            writes[new] = value
            removals.append(old)
        }
        return (writes, removals)
    }

    /// Runs before anything is read. The old keys are cleared as it goes, so a
    /// second launch finds nothing to carry and this becomes a no-op — no
    /// marker needed, and no way for it to fire again over a preference the
    /// viewer has since changed.
    static func migrateUnnamespacedKeys(in defaults: UserDefaults) {
        var stored: [String: Any] = [:]
        for old in renamedKeys.keys {
            if let value = defaults.object(forKey: old) { stored[old] = value }
        }
        let plan = namespacedMigration(from: stored)
        for (key, value) in plan.writes { defaults.set(value, forKey: key) }
        for key in plan.removals { defaults.removeObject(forKey: key) }
    }

    private func migrateUnnamespacedKeys() {
        Self.migrateUnnamespacedKeys(in: defaults)
    }

    /// The shape the window should take, when the picture has one to give it.
    ///
    /// A window whose aspect ratio matches the video has no black bars in it,
    /// which is the whole of "full-screen video" as anyone actually means it.
    /// `nil` whenever there is nothing to match — before the element has
    /// described itself, and any time a viewing is not on — and the window
    /// keeps whatever shape the viewer gave it.
    var videoAspectRatio: Double? {
        guard isWatching, playerState.hasAspectRatio else { return nil }
        return playerState.aspectRatio
    }
    /// Whether Netflix's player object answered. False means seeks are back to
    /// the bounded write and the scrubber cannot cross the buffer — worth
    /// knowing, and worth saying, rather than leaving the viewer to discover it.
    private(set) var isPlayerAPIAvailable = false
    @ObservationIgnored private var didCheckPlayerAPIForPath: String?

#if DEBUG
    @ObservationIgnored private let diagnostics = NetflixDiagnostics()
    @ObservationIgnored private var didRunPlayerAPISurvey = false
#endif
    @ObservationIgnored private var webViewStorage: WKWebView?
    /// Offscreen, and the reason the detail sheet is the same sheet on every
    /// tab. See `obtainDetailWebView`.
    @ObservationIgnored private var detailWebViewStorage: WKWebView?
    /// Whichever web view is holding the modal the sheet is showing. Play, My
    /// List, the season menu and "회차 더 보기" all press what is in *that*
    /// page rather than assuming it is the browse one.
    @ObservationIgnored private var modalWebView: WKWebView?
    @ObservationIgnored private var webViewObservations: [NSKeyValueObservation] = []
    private var pendingURL: URL?
    private(set) var isPageTreatmentsEnabled = true
    private(set) var isRowScrollingEnabled = false
    private(set) var isNativeRowsEnabled = true
    /// The catalogue the native browse UI draws. Empty until the first read
    /// lands; the web view shows through until then and if it never does.
    private(set) var catalogue: NetflixCatalogReader.Catalogue?
    private(set) var isCatalogueLoading = false
    /// True once the reader has run its retries, whether or not it found
    /// anything. Until then the browse surface waits behind a loading view
    /// rather than showing the web page it is about to replace.
    private(set) var didAttemptCatalogue = false
    /// The reader has given up on this route. The surface says so and offers
    /// to try again — it never hands the viewer Netflix's own page, which is
    /// what used to happen and is how a tap ended up in the web carousel.
    private(set) var isCatalogueUnreadable = false
    /// The title the detail sheet is showing, read out of Netflix's modal.
    var titleDetail: NetflixCatalogReader.TitleDetail?
    /// The episodes of that title, when it is a series.
    ///
    /// Kept beside `titleDetail` rather than inside it because `sheet(item:)`
    /// builds its content from the item once: a value swapped underneath the
    /// same identity does not redraw the sheet. The session is observed, so a
    /// season change does.
    private(set) var titleEpisodes: [NetflixCatalogReader.Episode] = []
    /// Empty for a single-season series — Netflix draws a name rather than a
    /// dropdown then, and there is nothing to choose between.
    private(set) var titleSeasons: [NetflixCatalogReader.Season] = []
    /// What Netflix's own header reads: "시즌 2", "리미티드 시리즈".
    private(set) var titleSeasonLabel = ""
    /// Whether Netflix's own expander is still under its list — it renders ten
    /// episodes and keeps the rest behind it. This is Netflix's answer rather
    /// than a count the app keeps, so the list can never run out quietly.
    private(set) var hasMoreEpisodes = false
    private(set) var isLoadingEpisodes = false
    private(set) var isExpandingEpisodes = false
    /// The bottom half of Netflix's own modal, which the sheet used to leave
    /// out entirely.
    private(set) var titleTrailers: [NetflixCatalogReader.Trailer] = []
    private(set) var titleRelated: [NetflixCatalogReader.RelatedTitle] = []
    private(set) var titleRating: NetflixCatalogReader.Rating = .none
    private(set) var canRateTitle = false
    private(set) var isOpeningTitle = false
    /// True while Netflix is asking who is watching.
    ///
    /// The chooser has to be seen and pressed, so every native surface stands
    /// down for it — the loading view most of all, which used to cover it for
    /// twenty-five seconds and then hand it over anyway.
    private(set) var isChoosingProfile = false
    /// Who is watching and who else could be, read off whichever of Netflix's
    /// two profile surfaces is in the page.
    private(set) var profiles: [NetflixProfiles.Profile] = []
    private(set) var isSwitchingProfile = false
    var currentProfile: NetflixProfiles.Profile? { profiles.first { $0.isCurrent } }
    /// Netflix's own genres for the route showing, and what it calls that
    /// route. Empty away from a genre page, which is the only place Netflix
    /// offers the menu at all.
    private(set) var genres: [NetflixCatalogReader.Genre] = []
    private(set) var currentGenreName = ""
    private(set) var extendingRowID: String?
    /// Rows that answered a page-forward with nothing new. Netflix reports no
    /// row length, so the end is only discoverable by hitting it.
    private(set) var exhaustedRowIDs: Set<String> = []
    /// The browse route the catalogue on screen was read from, and the one a
    /// read is in flight for. Nil means the next browse route reads.
    @ObservationIgnored private var catalogueReadPath: String?
    @ObservationIgnored private var profileReadPath: String?
    /// The title whose detail could not be read, in the page or offscreen.
    /// The sheet says so and offers to try again; it never opens Netflix's own
    /// page in its place.
    var titleReadFailure: NetflixCatalogReader.Tile?
    private var didRequestStart = false
    private var didStart = false
    private var consecutiveProcessTerminations = 0

    private(set) var hasCommittedContent = false
    private(set) var navigationFailure: NavigationFailure?
    private(set) var isResettingSession = false
    private(set) var isLoading = false
    private(set) var estimatedProgress = 0.0
    private(set) var currentURL: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var externalURL: URL?
#if targetEnvironment(simulator)
    private(set) var isShowingSimulatorPlaybackNotice = false
#endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        super.init()

        migrateUnnamespacedKeys()

        defaults.register(defaults: [
            NetflixPageTreatments.defaultsKey: true,
            // Off: rebuilding the row as a scroll view moves pixels but not
            // Netflix's page index, and its click handling reads that index —
            // so a tap opened whatever sat in the same slot on the page
            // Netflix still believed it was showing. See the type.
            NetflixRowScrolling.defaultsKey: false,
            NetflixCatalogReader.defaultsKey: true,
            Self.dimmingKey: true
        ])
        // Row scrolling shipped switched on for a while before the page-index
        // desync came to light. A stored preference survives a change of
        // default, so anyone who used those builds is switched back once —
        // leaving it on can open the wrong title.
        if defaults.bool(forKey: Self.rowScrollingRetiredKey) == false {
            defaults.set(false, forKey: NetflixRowScrolling.defaultsKey)
            defaults.set(true, forKey: Self.rowScrollingRetiredKey)
        }

        isPageTreatmentsEnabled = defaults.bool(forKey: NetflixPageTreatments.defaultsKey)
        isRowScrollingEnabled = defaults.bool(forKey: NetflixRowScrolling.defaultsKey)
        isNativeRowsEnabled = defaults.bool(forKey: NetflixCatalogReader.defaultsKey)
        isDimmingSurroundings = defaults.bool(forKey: Self.dimmingKey)
    }

    /// Creates the single long-lived web view at SwiftUI's UIKit creation
    /// boundary. Keeping construction here avoids creating UIKit gesture
    /// recognizers during the app value's own initialization.
    func obtainWebViewForRepresentable() -> WKWebView {
        if let webViewStorage {
            return webViewStorage
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        // Netflix autoplays billboard trailers, hover previews, and the
        // post-play next episode without a fresh user gesture — exactly like
        // its native players. The platform default (.all) blocks every one
        // of those, leaving dead stills and a click-to-continue binge flow.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        // visionOS 26 gaze scrolling. Safari and native ScrollViews get it
        // automatically; web views must opt in (WebKit default is off).
        // No-op unless the user enables Look to Scroll in system Settings.
        configuration.preferences.isLookToScrollEnabled = true
        configuration.limitsNavigationsToAppBoundDomains = false

#if DEBUG
        // The handler is registered once for the life of the web view; the
        // script itself goes through addUserScripts so that toggling any
        // injection — which has to rebuild the whole list — keeps it.
        // Must name the content world: the two-argument form registers the
        // handler in the page world, where a script running in
        // .defaultClient cannot see it.
        configuration.userContentController.add(
            diagnostics,
            contentWorld: .defaultClient,
            name: NetflixDiagnostics.channel
        )
#endif
        configuration.userContentController.add(
            titleBridge,
            contentWorld: .defaultClient,
            name: NetflixTitlePresentation.channel
        )
        configuration.userContentController.add(
            playerBridge,
            contentWorld: .defaultClient,
            name: NetflixPlayerMetadata.channel
        )
        configuration.userContentController.add(
            inlinePlayerBridge,
            contentWorld: .defaultClient,
            name: NetflixInlinePlayer.channel
        )
        addUserScripts(to: configuration.userContentController)

        let webView = WKWebView(frame: .zero, configuration: configuration)

        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Every layer that could paint an opaque page backdrop goes clear so
        // the window's own visionOS glass is what shows through Netflix's
        // page. The page still paints black until the treatments make its
        // own backgrounds transparent — these four only stop WebKit from
        // covering the glass before the page's CSS gets a say.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
#if targetEnvironment(simulator)
        // The Simulator's delayed-touch recognizer can abort in UIKit before
        // a webpage receives an ordinary click. On device the default delay
        // is correct — it lets the scroll view rule out a pan before content
        // sees the touch, reducing accidental tile hits during scrolling.
        webView.scrollView.delaysContentTouches = false
#endif
        webView.allowsBackForwardNavigationGestures = false
        // Catalog tiles are anchors; a held pinch would pop Safari's
        // link-preview platter with a URL — the loudest browser tell left.
        webView.allowsLinkPreview = false
        // Rows become real scroll containers under NetflixRowScrolling, so
        // both axes are worth offering to Look to Scroll. With that switch
        // off the horizontal axis simply has nothing to drive.
        webView.scrollView.lookToScrollAxes = [.horizontal, .vertical]
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // A window that rubber-bands on an axis it cannot actually scroll
        // reads as a web page, not an app. These keep the bounce for real
        // overscroll at the end of a long catalog and remove it everywhere
        // there is nothing to reach.
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.alwaysBounceHorizontal = false

#if DEBUG
        webView.isInspectable = true
#endif

        webViewStorage = webView
        observeWebViewState(of: webView)
        // Begin the first load now rather than after SwiftUI's first frame
        // reaches .task — a restored session paints visibly sooner.
        didRequestStart = true
        startIfReady()
        return webView
    }

    /// Registers whichever injections the switches currently allow. More
    /// than one script lives here now, so toggling any single one has to
    /// rebuild the whole list — `WKUserContentController` can only remove
    /// all scripts at once, never an individual one.
    private func addUserScripts(to controller: WKUserContentController) {
#if DEBUG
        controller.addUserScript(NetflixDiagnostics.userScript)
#endif
        if isPageTreatmentsEnabled {
            controller.addUserScript(NetflixPageTreatments.userScript)
        }
        // Playback drives the video where it already is and reports back on
        // it. There is no switch: the alternative it used to have was
        // Netflix's own player behind a fullscreen the app no longer enters.
        controller.addUserScript(NetflixInlinePlayer.userScript)
        // Handing the element to the system player is what docking needs, and
        // that is a surface the viewer asks for rather than the default.
        controller.addUserScript(NativeVideoHandoff.userScript)
        // Metadata always; caption mirroring only once docked, because the
        // page's own subtitles are on screen until then and two sets is worse
        // than either.
        controller.addUserScript(NetflixPlayerMetadata.userScript)
        if isRowScrollingEnabled {
            controller.addUserScript(NetflixRowScrolling.userScript)
        }
        controller.addUserScript(NetflixTitlePresentation.browseScript)
    }

    /// A title tap opens the app's own sheet; a play press inside it comes
    /// back here, because this web view owns the session, the native player
    /// handoff and cinema dimming — nothing else ever plays.
    ///
    /// `open` arrives from a page the viewer should not have been able to
    /// reach, and it used to be answered with Netflix's own `/title/<id>` in a
    /// web sheet. It is answered natively now: the modal is read offscreen and
    /// the app's sheet is what opens, the same as a tap on a native tile.
    private func handleTitleRequest(_ request: NetflixTitlePresentation.Request) {
        switch request {
        case .open(let id):
            openTitle(NetflixCatalogReader.Tile(jbv: id, title: "", artwork: nil, kind: .standard))
        case .play(let id):
            load(NetflixURLPolicy.makeURL(path: "/watch/\(id)"))
        }
    }

    /// The web view a title's detail is read from when it cannot be opened in
    /// the browse page.
    ///
    /// Netflix's legacy rows link straight to `/watch/`, so there is no
    /// `jbv=` tile to press on four of the six tabs — and on `/browse` a tile
    /// paged out of its row is gone from the DOM. Both used to hand the viewer
    /// Netflix's own web page instead of the app's sheet.
    ///
    /// `/title/<id>` renders the same DETAIL_MODAL, so this loads it offscreen
    /// and reads it. It is never shown and never plays: it carries
    /// `detailScript`, which takes any `/watch/` press and hands the id to the
    /// main web view, because that is the one that owns the session, the
    /// player handoff and cinema dimming.
    ///
    /// One instance, reused. A second `WKWebView` costs memory, and the sheet
    /// used to build one per presentation anyway.
    private func obtainDetailWebView() -> WKWebView {
        if let detailWebViewStorage { return detailWebViewStorage }
        let webView = makeTitleDetailWebView(titleID: nil)
        detailWebViewStorage = webView
        return webView
    }

    /// The sheet's own web view. It shares `WKWebsiteDataStore.default()`, so
    /// the sign-in and DRM material live in one place regardless of how many
    /// surfaces the app puts on screen.
    func makeTitleDetailWebView(titleID: String?) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isLookToScrollEnabled = true
        configuration.limitsNavigationsToAppBoundDomains = false
        configuration.userContentController.add(
            titleBridge,
            contentWorld: .defaultClient,
            name: NetflixTitlePresentation.channel
        )
        configuration.userContentController.addUserScript(NetflixTitlePresentation.detailScript)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.alwaysBounceHorizontal = false
#if DEBUG
        webView.isInspectable = true
#endif
        // Nil for the offscreen reader, which is handed a title per open
        // rather than built around one.
        if let titleID {
            webView.load(URLRequest(url: NetflixURLPolicy.makeURL(path: "/title/\(titleID)")))
        }
        return webView
    }

    /// Applies a switch to the live page as well as to future loads: the
    /// user script list governs the next navigation, the evaluated source
    /// governs the page already on screen.
    private func setInjection(
        enabled: Bool,
        defaultsKey: String,
        enableSource: String,
        disableSource: String,
        store: (Bool) -> Void
    ) {
        store(enabled)
        defaults.set(enabled, forKey: defaultsKey)
        guard let webView = webViewStorage else { return }

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        addUserScripts(to: controller)

        let source = enabled ? enableSource : disableSource
        webView.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func setPageTreatmentsEnabled(_ enabled: Bool) {
        guard enabled != isPageTreatmentsEnabled else { return }
        setInjection(
            enabled: enabled,
            defaultsKey: NetflixPageTreatments.defaultsKey,
            enableSource: NetflixPageTreatments.source,
            disableSource: NetflixPageTreatments.disableSource,
            store: { isPageTreatmentsEnabled = $0 }
        )
    }

    struct SelectorHealth: Sendable, Identifiable {
        let hook: NetflixPageTreatments.Hook
        /// Elements matched on the page checked, or nil when the page
        /// never answered (treatments off, or no page loaded yet).
        let matches: Int?
        var id: String { hook.selector }
        var isHealthy: Bool { (matches ?? 0) > 0 }
    }

    /// Counts every required hook against whatever page is on screen.
    /// Only meaningful on a browse surface — a watch or login page legitimately
    /// has none of them — so the caller shows the page it measured.
    func checkSelectorHealth() async -> [SelectorHealth] {
        let hooks = NetflixPageTreatments.requiredHooks
        guard let webView = webViewStorage,
              isPageTreatmentsEnabled,
              let payload = try? JSONEncoder().encode(hooks.map(\.selector)),
              let list = String(data: payload, encoding: .utf8) else {
            return hooks.map { SelectorHealth(hook: $0, matches: nil) }
        }

        let script = "window.__nvTreatments ? window.__nvTreatments.health(\(list)) : null"
        let result = try? await webView.evaluateJavaScript(script, in: nil, in: .defaultClient)
        guard let counts = result as? [String: Any] else {
            return hooks.map { SelectorHealth(hook: $0, matches: nil) }
        }
        return hooks.map { SelectorHealth(hook: $0, matches: counts[$0.selector] as? Int) }
    }

#if DEBUG
    /// Surveys the browse page on screen and writes the result to
    /// `Documents/apharvest.json`. The viability probe for native rows — see
    /// `NetflixCatalogHarvest`.
    func dumpCatalog() async -> NetflixCatalogHarvest.Summary? {
        guard let catalogue = await readCatalogue() else { return nil }

        let url = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(NetflixCatalogHarvest.fileName)
        if let url,
           let data = try? JSONEncoder().encode(catalogue) {
            try? data.write(to: url, options: .atomic)
            catalogLog("dumped \(catalogue.rows.count) rows to \(url.lastPathComponent)")
        }
        return NetflixCatalogHarvest.summarize(catalogue, fileURL: url)
    }
#endif

    /// Reports on the same stderr channel `NetflixDiagnostics` uses, which
    /// `devicectl … --console` does pick up. A silent reader is worse than no
    /// reader: an earlier version returned nil down three separate paths and
    /// left nothing behind to say which one it took.
    private func catalogLog(_ message: String) {
#if DEBUG
        fputs("[apCatalog] " + message + "\n", stderr)
        diagnostics.note("[apCatalog] " + message)
#endif
    }

    /// Runs the reader against the page on screen. Sweeps vertically to force
    /// Netflix's lazy rows to render, so this takes a few seconds — the caller
    /// should treat it as a load, not a lookup.
    func readCatalogue() async -> NetflixCatalogReader.Catalogue? {
        guard let webView = webViewStorage else {
            catalogLog("no web view")
            return nil
        }

        let result: Any
        do {
            result = try await webView.callAsyncJavaScript(
                NetflixCatalogReader.source,
                arguments: [:],
                in: nil,
                contentWorld: .defaultClient
            )
        } catch {
            catalogLog("threw: \(error)")
            return nil
        }
        guard let json = result as? String else {
            catalogLog("returned \(type(of: result)), not a String")
            return nil
        }
        guard let catalogue = NetflixCatalogReader.decode(json: json) else {
            catalogLog("could not decode \(json.count) bytes")
            return nil
        }
        catalogLog("read \(catalogue.rows.count) rows, \(catalogue.rows.reduce(0) { $0 + $1.tiles.count }) tiles"
            + ", billboard \(catalogue.billboard == nil ? "missing" : "ok") from \(catalogue.path)")
        return catalogue
    }

    /// Loads the catalogue into `catalogue` for the native browse UI. Failing
    /// leaves the previous value alone: a transient miss should not blank a
    /// list the viewer is already looking at.
    ///
    /// Retries, because the first read routinely lands before Netflix has
    /// rendered anything — measured returning zero rows three times before
    /// the page produced fifteen.
    func refreshCatalogue() async {
        guard isNativeRowsEnabled, isCatalogueLoading == false else { return }
        isCatalogueLoading = true
        defer {
            isCatalogueLoading = false
            didAttemptCatalogue = true
        }

        for attempt in 1...3 {
            if let read = await readCatalogue(), read.isUsable {
                catalogue = read
#if DEBUG
                if let url = await NetflixCatalogSnapshot.capture(read, session: self) {
                    catalogLog("snapshot written to \(url.lastPathComponent)")
                }
                await checkArtworkReachable(read)
#endif
                return
            }
            catalogLog("attempt \(attempt) found nothing usable")
            guard attempt < 3 else { break }
            try? await Task.sleep(for: .seconds(2))
        }
    }

#if DEBUG
    /// Fetches one tile's artwork the way `AsyncImage` will — `URLSession`,
    /// no cookies attached by us — because the snapshot cannot show whether
    /// artwork loads and a wall of grey placeholders would look identical
    /// either way.
    private func checkArtworkReachable(_ catalogue: NetflixCatalogReader.Catalogue) async {
        guard let url = catalogue.rows.first?.tiles.first?.artwork else {
            catalogLog("artwork check: no URL to try")
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            catalogLog("artwork check: HTTP \(code), \(data.count) bytes from \(url.host() ?? "?")")
        } catch {
            catalogLog("artwork check failed: \(error)")
        }
    }
#endif


    /// Opens a title's detail as a real sheet.
    ///
    /// Netflix's modal is opened but never shown — it is only the source of
    /// the text. What the viewer gets is a SwiftUI sheet, which is what a
    /// detail-of-this-thing should be on visionOS, and it means no page has to
    /// be revealed. Revealing one was what made the catalogue appear to jump:
    /// the page sits at its own scroll position, nothing like where the native
    /// rows were.
    ///
    /// **Two ways in, and the second is why this is the same sheet on every
    /// tab.** Pressing a live tile opens the modal in the browse page, which
    /// is cheap and leaves the page where it is — but only `/browse` and
    /// `/search` have `jbv=` tiles to press. Netflix's legacy rows link
    /// straight to `/watch/`, and a tile paged out of its row is gone from the
    /// DOM either way. Both used to hand the viewer Netflix's own web page
    /// instead. Now they read the same modal from `/title/<id>` in a web view
    /// that is never shown.
    ///
    /// The modal stays open behind the sheet so its play button can be
    /// pressed, and is closed through its own close button on dismiss.
    func openTitle(_ tile: NetflixCatalogReader.Tile) {
        Task {
            isOpeningTitle = true
            defer { isOpeningTitle = false }
            // The last title's episodes must not survive into this one's
            // sheet, which opens the moment the read lands.
            clearEpisodes()

            if let webView = webViewStorage,
               let json = await readModalInPage(webView, id: tile.jbv) {
                modalWebView = webView
                present(tile: tile, json: json, openedInPage: true)
                return
            }

            catalogLog("tile \(tile.jbv) has no modal to press — reading /title/\(tile.jbv)")
            guard let json = await readModalOffscreen(id: tile.jbv) else {
                // Netflix answered neither way. There is deliberately no web
                // sheet to fall back to: handing the viewer Netflix's own page
                // is the thing this surface exists to avoid.
                catalogLog("tile \(tile.jbv): no modal either way")
                titleReadFailure = tile
                return
            }
            modalWebView = detailWebViewStorage
            present(tile: tile, json: json, openedInPage: false)
        }
    }

    /// Presses the tile and reads what opens. Nil when there is no tile to
    /// press, which is the common case away from `/browse` and `/search`.
    private func readModalInPage(_ webView: WKWebView, id: String) async -> String? {
        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.openTitleSource,
            arguments: ["id": id],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String, Self.modalReadSucceeded(json) else { return nil }
        return json
    }

    /// Loads `/title/<id>` in the offscreen reader and reads the modal it
    /// renders. Measured to be the same DETAIL_MODAL the browse page shows,
    /// episode selector and all.
    private func readModalOffscreen(id: String) async -> String? {
        let webView = obtainDetailWebView()
        webView.load(URLRequest(url: NetflixURLPolicy.makeURL(path: "/title/\(id)")))
        // The reader's own poll covers the load; there is no navigation
        // callback worth waiting on here, because Netflix routes the modal in
        // after `didFinish` anyway.
        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.readModalSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String, Self.modalReadSucceeded(json) else { return nil }
        return json
    }

    private static func modalReadSucceeded(_ json: String) -> Bool {
        struct Read: Decodable { let ok: Bool }
        guard let data = json.data(using: .utf8),
              let read = try? JSONDecoder().decode(Read.self, from: data) else { return false }
        return read.ok
    }

    private func present(tile: NetflixCatalogReader.Tile, json: String, openedInPage: Bool) {
        struct Read: Decodable {
            let storyArt: String?
            let titleLogo: String?
            let facts: String?
            let supplemental: String?
            let synopsis: String?
            let genres: String?
            let cast: String?
            let name: String?
            let hasPlay: Bool?
            let hasMyList: Bool?
        }
        guard let data = json.data(using: .utf8),
              let read = try? JSONDecoder().decode(Read.self, from: data) else { return }

        // The episodes ride back on the same read — a series' detail is mostly
        // its episode list, and a second round trip would be one the viewer
        // watches happen.
        if let list = NetflixCatalogReader.decodeEpisodes(json: json) {
            titleSeasonLabel = list.label
            titleSeasons = list.seasons
            titleEpisodes = list.episodes
            hasMoreEpisodes = list.canExpand
            catalogLog("episodes: \(list.episodes.count), seasons: \(list.seasons.count),"
                + " selector \(list.sawSelector ? "found" : "absent") after \(list.waitedMs)ms"
                // Netflix's episode list has no marker for a finished episode
                // — one state rule in its whole stylesheet, `.episode-item
                // .current`, and no watched class anywhere — so the app reads
                // "seen" off a bar that has run out. Whether Netflix keeps
                // drawing one that far is what this counts.
                + ", bars on \(list.episodes.filter { $0.progress != nil }.count)"
                + " (\(list.episodes.filter { $0.watched == .finished }.count) full)")
        } else {
            catalogLog("episodes: the read did not decode")
        }

        if let extras = NetflixCatalogReader.decodeExtras(json: json) {
            titleTrailers = extras.trailers
            titleRelated = extras.related
            titleRating = extras.rating
            canRateTitle = extras.canRate
        }

        titleDetail = NetflixCatalogReader.TitleDetail(
            id: tile.jbv,
            // The tile's own name where there is one — a gallery card and a
            // legacy card both carry it. `/title/<id>` has it as text, which
            // is the fallback for a tile that came without one.
            name: tile.title.isEmpty ? (read.name ?? "") : tile.title,
            storyArt: read.storyArt.flatMap(URL.init(string:)) ?? tile.artwork,
            titleLogo: read.titleLogo.flatMap(URL.init(string:)),
            facts: read.facts ?? "",
            supplemental: read.supplemental ?? "",
            synopsis: read.synopsis ?? "",
            genres: read.genres ?? "",
            cast: read.cast ?? "",
            hasPlay: read.hasPlay ?? false,
            hasMyList: read.hasMyList ?? false
        )
        catalogLog("read detail for \(tile.jbv) \(openedInPage ? "in page" : "offscreen")"
            + " — \(titleEpisodes.count) episodes, \(titleSeasons.count) seasons")
    }

    private func handlePlayerPhase(_ phase: NetflixPlayerBridge.Phase) {
        switch phase {
        case .docked:
            playbackSurface = .docked
            // The system player lifts the <video> and leaves the page behind,
            // so Netflix's HTML captions do not travel. This is the one place
            // the mirrored track earns its keep.
            evaluateInPage(NetflixPlayerMetadata.setCaptionsSource(mirrored: true))
        case .undocked:
            playbackSurface = .window
            evaluateInPage(NetflixPlayerMetadata.setCaptionsSource(mirrored: false))
        case .report(let detail):
            catalogLog("player: \(detail)")
        }
    }

    /// Asks once a viewing settles whether Netflix's player object is
    /// reachable, so a build where it has moved says so in the log rather than
    /// quietly falling back to a scrubber that cannot cross a minute.
    private func checkPlayerAPI() {
        Task {
            try? await Task.sleep(for: .seconds(5))
            guard isWatching else { return }
            let reachable = await runPlayerAPI(NetflixPlayerAPI.probeSource)
            isPlayerAPIAvailable = reachable
            await readNowPlayingLabel()
            catalogLog("player api: \(reachable ? "reachable" : "NOT reachable — seeks are buffer-bound")")
#if DEBUG
            await runPlayerAPISurvey()
#endif
        }
    }

#if DEBUG
    /// Enumerates the player object once per launch. Three guesses about this
    /// page have been wrong in a row and each cost a device round trip; this
    /// is what replaces the fourth.
    private func runPlayerAPISurvey() async {
        guard didRunPlayerAPISurvey == false, let webView = webViewStorage else { return }
        didRunPlayerAPISurvey = true
        for source in [NetflixPlayerAPI.surveySource, NetflixPlayerAPI.shapeSurveySource] {
            let result = try? await webView.callAsyncJavaScript(
                source,
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            catalogLog((result as? String) ?? "player api survey returned nothing")
        }
    }

#endif

    /// Starts a viewing. Netflix navigates to `/watch/<id>` and builds its
    /// player; the app's transport appears over it once there is something to
    /// drive. There is no second player to pass through and no fullscreen
    /// transition to sequence around, which is what this used to be about.
    func playTitleDetail() {
        // Hand the system the name before Netflix navigates: its own overlay
        // only shows it for the first few seconds of playback, and the app
        // already knows it from the tile that was tapped.
        if let detail = titleDetail {
            supplyPlayerMetadata(
                title: detail.name,
                subtitle: detail.facts,
                artwork: detail.storyArt?.absoluteString ?? ""
            )
            nowPlaying = NowPlaying(
                name: detail.name,
                facts: detail.facts,
                synopsis: detail.synopsis
            )
        }
        pressModalButton("play", dismissing: true)
    }

    private func supplyPlayerMetadata(title: String, subtitle: String, artwork: String) {
        guard let webView = webViewStorage else { return }
        webView.evaluateJavaScript(
            NetflixPlayerMetadata.supplySource(title: title, subtitle: subtitle, artwork: artwork),
            in: nil,
            in: .defaultClient,
            completionHandler: nil
        )
    }

    /// Starts one episode of the series the sheet is showing.
    ///
    /// Netflix's own play button resumes wherever it decides; choosing an
    /// episode is the one thing the sheet can ask for that the modal has no
    /// button for. The id is Netflix's own, read off the episode's tracking
    /// context, so this is the same `/watch/<id>` the page would have gone to
    /// had its row been clicked — the app is not addressing anything Netflix
    /// did not already hand it. The web sheet's episode links have taken this
    /// path since `NetflixTitlePresentation`.
    func playEpisode(_ episode: NetflixCatalogReader.Episode) {
        // Before the navigation, for the same reason `playTitleDetail` does
        // it: Netflix only shows the name for the first seconds of playback.
        let name = titleDetail?.name ?? episode.name
        supplyPlayerMetadata(
            title: name,
            subtitle: episode.name,
            artwork: episode.still?.absoluteString ?? titleDetail?.storyArt?.absoluteString ?? ""
        )
        nowPlaying = NowPlaying(
            name: name,
            facts: [titleSeasonLabel, episode.name].filter { $0.isEmpty == false }.joined(separator: " · "),
            synopsis: episode.synopsis
        )
        titleDetail = nil
        clearEpisodes()
        load(NetflixURLPolicy.makeURL(path: "/watch/\(episode.id)"))
    }

    /// Shows another season in the still-open modal and reads it back.
    ///
    /// The index is Netflix's own menu position, which is where the season
    /// came from — see `NetflixCatalogReader.selectSeasonSource`.
    func selectSeason(_ index: Int) async {
        guard let webView = modalWebView, isLoadingEpisodes == false else { return }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }

        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.selectSeasonSource,
            arguments: ["index": index],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let list = NetflixCatalogReader.decodeEpisodes(json: json),
              list.episodes.isEmpty == false else {
            // The season that was showing is still showing, which is a worse
            // outcome than the one asked for but better than an empty list.
            catalogLog("season \(index): nothing came back")
            return
        }
        titleSeasonLabel = list.label
        // A season change does not re-read the menu — the season list cannot
        // change within a title, and asking again costs a round trip through
        // Netflix's dropdown for an answer already held.
        if list.seasons.isEmpty == false { titleSeasons = list.seasons }
        titleEpisodes = list.episodes
        hasMoreEpisodes = list.canExpand
        catalogLog("season \(index): \(list.episodes.count) episodes,"
            + " more: \(list.canExpand)")
    }

    /// Presses Netflix's own "회차 더 보기" once and appends what it revealed.
    ///
    /// Netflix renders ten episodes and keeps the rest behind that button, and
    /// this is the viewer's press rather than the app's — the same bargain
    /// `extendRow` makes with a catalogue row. Pressing it on their behalf
    /// would mean guessing how many presses are enough, and a guess that is
    /// too low truncates a season without saying so.
    func expandEpisodes() async {
        guard let webView = modalWebView,
              hasMoreEpisodes,
              isExpandingEpisodes == false,
              isLoadingEpisodes == false else { return }

        isExpandingEpisodes = true
        defer { isExpandingEpisodes = false }

        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.expandEpisodesSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let list = NetflixCatalogReader.decodeEpisodes(json: json) else {
            catalogLog("expand episodes: nothing came back")
            return
        }

        // Netflix revealed the whole season in one press every time it was
        // measured, so the read is normally a superset of what is on screen.
        // Appending rather than replacing keeps the list intact if a page ever
        // answers with only the part it just added.
        let known = Set(titleEpisodes.map(\.id))
        titleEpisodes.append(contentsOf: list.episodes.filter { known.contains($0.id) == false })
        hasMoreEpisodes = list.canExpand
        catalogLog("expand episodes: now \(titleEpisodes.count), more: \(list.canExpand)")
    }

    /// Rates the title through Netflix's own popover, which is the only place
    /// a rating can be set from — there is no addressable control otherwise.
    func rateTitle(_ rating: NetflixCatalogReader.Rating) {
        guard let webView = modalWebView, let button = rating.buttonName else { return }
        // Optimistic: Netflix redraws its own icon, but the sheet is in front
        // of the page and a control that waits a round trip to answer reads as
        // a control that missed.
        titleRating = rating
        Task {
            let result = try? await webView.callAsyncJavaScript(
                NetflixCatalogReader.rateSource,
                arguments: ["which": button],
                in: nil,
                contentWorld: .defaultClient
            )
            if (result as? Bool) != true {
                catalogLog("rating \(rating.rawValue): Netflix's own control is gone")
            }
        }
    }

    /// Plays a trailer or extra. Netflix's own id, so this is the same
    /// `/watch/<id>` its own card would have gone to.
    func playTrailer(_ trailer: NetflixCatalogReader.Trailer) {
        supplyPlayerMetadata(
            title: titleDetail?.name ?? trailer.name,
            subtitle: trailer.name,
            artwork: trailer.still?.absoluteString ?? ""
        )
        nowPlaying = NowPlaying(
            name: titleDetail?.name ?? trailer.name,
            facts: trailer.name,
            synopsis: ""
        )
        titleDetail = nil
        clearEpisodes()
        load(NetflixURLPolicy.makeURL(path: "/watch/\(trailer.id)"))
    }

    /// Opens one of "함께 시청된 콘텐츠". These carry no name — Netflix draws
    /// the row artwork-led — so the tile goes in without one and the modal
    /// reader's own name fallback supplies it.
    func openRelated(_ related: NetflixCatalogReader.RelatedTitle) {
        openTitle(
            NetflixCatalogReader.Tile(
                jbv: related.id,
                title: "",
                artwork: related.still,
                kind: .standard
            )
        )
    }

    private func clearEpisodes() {
        titleEpisodes = []
        titleSeasons = []
        titleSeasonLabel = ""
        hasMoreEpisodes = false
        titleTrailers = []
        titleRelated = []
        titleRating = .none
        canRateTitle = false
        // Every caller that presses the modal captures its web view before
        // this runs, so dropping the reference here is safe and keeps a stale
        // one from outliving the sheet.
        modalWebView = nil
        releaseDetailWebView()
    }

    /// Unloads the offscreen reader once its modal is no longer the sheet's.
    ///
    /// `/title/<id>` autoplays a trailer into a `previewModal--player_container`
    /// — muted, but decoding — and leaving one running behind the app for a
    /// page nobody is looking at is not something to find out about later.
    /// Netflix's own close button is no use here: measured on that page it
    /// leaves both the URL and the modal exactly where they were, because the
    /// modal *is* the page.
    private func releaseDetailWebView() {
        guard let detailWebViewStorage,
              detailWebViewStorage.url != nil else { return }
        detailWebViewStorage.loadHTMLString("", baseURL: nil)
    }

    func addTitleDetailToMyList() {
        pressModalButton("myList", dismissing: false)
    }

    private func pressModalButton(_ which: String, dismissing: Bool) {
        guard let webView = modalWebView else { return }
        if dismissing {
            titleDetail = nil
            clearEpisodes()
        }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                NetflixCatalogReader.pressModalPlaySource,
                arguments: ["which": which],
                in: nil,
                contentWorld: .defaultClient
            )
        }
    }

    /// Closes the page's modal when the sheet goes away, through Netflix's own
    /// close button so its router and the URL stay in agreement.
    func closeTitleDetail() {
        titleDetail = nil
        // Captured before `clearEpisodes` drops it, and only pressed when the
        // modal was opened in the browse page — the offscreen reader is
        // unloaded instead, which `clearEpisodes` does.
        let webView = modalWebView == webViewStorage ? webViewStorage : nil
        clearEpisodes()
        guard let webView else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                NetflixCatalogReader.closeModalSource,
                arguments: [:],
                in: nil,
                contentWorld: .defaultClient
            )
        }
    }

    func pressBillboard(_ which: String) {
        Task {
            guard let webView = webViewStorage else { return }
            _ = try? await webView.callAsyncJavaScript(
                NetflixCatalogReader.pressBillboardSource,
                arguments: ["which": which],
                in: nil,
                contentWorld: .defaultClient
            )
        }
    }

    /// Pages one row forward in the page and appends whatever is new.
    ///
    /// A row holds only a recycling window — nine to fourteen tiles however
    /// long it is — so this is the only way past the first screenful. Netflix
    /// gives no count, so there is no progress to show and no way to know the
    /// end has been reached except by asking and getting nothing back.
    func extendRow(_ rowID: String) async {
        guard let webView = webViewStorage,
              extendingRowID == nil,
              let index = catalogue?.rows.firstIndex(where: { $0.id == rowID }) else { return }

        extendingRowID = rowID
        defer { extendingRowID = nil }

        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.extendRowSource,
            arguments: ["rowId": rowID],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let tiles = NetflixCatalogReader.decodeTiles(json: json, rowID: rowID) else {
            catalogLog("extend \(rowID): nothing came back")
            return
        }

        guard var catalogue else { return }
        let existing = Set(catalogue.rows[index].tiles.map(\.jbv))
        let fresh = tiles.filter { existing.contains($0.jbv) == false }
        guard fresh.isEmpty == false else {
            exhaustedRowIDs.insert(rowID)
            catalogLog("extend \(rowID): no new tiles — row is exhausted")
            return
        }
        catalogue.rows[index].tiles.append(contentsOf: fresh)
        self.catalogue = catalogue
        catalogLog("extend \(rowID): +\(fresh.count) tiles, now \(catalogue.rows[index].tiles.count)")
    }

    func isExtending(_ rowID: String) -> Bool { extendingRowID == rowID }
    func isExhausted(_ rowID: String) -> Bool { exhaustedRowIDs.contains(rowID) }

    func setNativeRowsEnabled(_ enabled: Bool) {
        guard enabled != isNativeRowsEnabled else { return }
        isNativeRowsEnabled = enabled
        defaults.set(enabled, forKey: NetflixCatalogReader.defaultsKey)
        if enabled {
            // Turning it back on should re-read rather than show whatever was
            // on screen when it was turned off.
            let path = webViewStorage?.url?.path ?? ""
            catalogueReadPath = Self.isBrowsablePath(path) ? path : nil
            Task { await readCatalogueOnceSomeoneIsWatching(path: path) }
        } else {
            catalogueReadPath = nil
        }
    }

    /// Seeks, preferring Netflix's own player object.
    ///
    /// Three rungs, in the order of how well they work:
    ///
    /// 1. `player.seek()` — through Netflix's pipeline, so Netflix refills the
    ///    buffer and the picture follows immediately. Private API; see
    ///    `NetflixPlayerAPI` for why the app now uses one.
    /// 2. Pressing Netflix's own scrub bar — same effect, if its chrome is
    ///    mounted. On device it was not, every time.
    /// 3. Writing `currentTime` — bounded by what is already fetched, which is
    ///    about forty-five seconds. Better than a control that does nothing,
    ///    and not much better.
    ///
    /// Rung 1 runs in `WKContentWorld.page`, because `window.netflix` is a
    /// page-world global and the app's own scripts cannot see it from the
    /// isolated world they live in.
    func seekPlayer(to seconds: Double) {
        Task {
            if await runPlayerAPI(NetflixPlayerAPI.seekSource(to: seconds)) { return }
            evaluateInPage(NetflixInlinePlayer.seekSource(to: seconds))
        }
    }

    /// Computed here rather than in the page: the app already knows where
    /// playback is, and asking again would be a round trip for a number it is
    /// holding.
    func nudgePlayer(by seconds: Double) {
        seekPlayer(to: max(0, playerState.currentTime + seconds))
    }

    func togglePlayPause() {
        let wasPaused = playerState.isPaused
        Task {
            let source = wasPaused ? NetflixPlayerAPI.playSource : NetflixPlayerAPI.pauseSource
            if await runPlayerAPI(source) { return }
            evaluateInPage(NetflixInlinePlayer.togglePlaySource)
        }
    }

    /// Runs a source against Netflix's player object and reports whether it
    /// took. Every one of them returns a boolean rather than throwing, so a
    /// build where Netflix has moved the object simply falls through.
    @discardableResult
    private func runPlayerAPI(_ source: String) async -> Bool {
        guard let webView = webViewStorage else { return false }
        let result = try? await webView.callAsyncJavaScript(
            source,
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        return (result as? Bool) ?? false
    }

    func setPlaybackRate(_ rate: Double) {
        evaluateInPage(NetflixInlinePlayer.setRateSource(rate))
    }

    /// Reads Netflix's audio and subtitle tracks off its player object.
    ///
    /// A lookup now, not a round trip: the lists are simply there. The version
    /// this replaces opened Netflix's own popup, scraped it, and closed it
    /// again, and came back from the device with nothing at all.
    func refreshTracks() async {
        guard let webView = webViewStorage, isWatching else { return }
        let result = try? await webView.callAsyncJavaScript(
            NetflixPlayerAPI.trackListSource,
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        guard let json = result as? String,
              let read = NetflixTrackMenu.decode(json: json) else {
            catalogLog("tracks: nothing read")
            return
        }
        tracks = read
        catalogLog("tracks: audio \(read.audio.count), subtitles \(read.subtitles.count)")
    }

    private func schedulePlayerAPICheckIfNeeded() {
        guard isWatching else {
            didCheckPlayerAPIForPath = nil
            isPlayerAPIAvailable = false
            // Ready for the next viewing rather than however the last one was
            // left: a transport that starts hidden looks like a broken window.
            isTransportVisible = true
            // `nowPlaying` is **not** cleared here. This runs on every KVO
            // tick, and a route settling from /browse to /watch produces a
            // run of them while `isWatching` is still false — which wiped the
            // card the play press had just set, every time. It is only ever
            // read while a viewing is on, so letting it go stale outside one
            // costs nothing.
            return
        }
        let path = currentURL?.path ?? ""
        guard didCheckPlayerAPIForPath != path else { return }
        didCheckPlayerAPIForPath = path
        // A new title shows its controls once and then stands down on its own,
        // the same as it does after a tap.
        revealTransport()
        checkPlayerAPI()
    }

    /// Once per title, a few seconds in. Netflix's menu does not exist until
    /// its player is built, and reading it means opening and closing it, which
    /// is not something to do on every KVO tick while a route settles.
    private func scheduleTrackReadIfNeeded() {
        guard isWatching else {
            didReadTracksForPath = nil
            if tracks.isEmpty == false { tracks = NetflixTrackMenu.Tracks() }
            return
        }
        let path = currentURL?.path ?? ""
        guard didReadTracksForPath != path else { return }
        didReadTracksForPath = path
        Task {
            try? await Task.sleep(for: .seconds(6))
            await refreshTracks()
        }
    }

    /// Reads the episode label off the player. Reported either way: an
    /// undocumented call that returns something other than a string should say
    /// so in the log rather than quietly leave the line blank.
    private func readNowPlayingLabel() async {
        guard let webView = webViewStorage else { return }
        let result = try? await webView.callAsyncJavaScript(
            NetflixPlayerMetadata.episodeLabelSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        let label = (result as? String) ?? ""
        catalogLog("episode label: \(label.isEmpty ? "<empty>" : label)")
        nowPlayingEpisode = label.isEmpty ? nil : label
    }

    func selectTrack(kind: NetflixTrackMenu.Kind, id: String) {
        Task {
            let applied = await runPlayerAPI(NetflixPlayerAPI.selectTrackSource(kind: kind, id: id))
            catalogLog("tracks: set \(kind.rawValue) \(applied ? "ok" : "refused")")
            // Netflix takes a moment to settle on the new track; reading back
            // is what moves the tick in the menu.
            try? await Task.sleep(for: .milliseconds(600))
            await refreshTracks()
        }
    }

    // MARK: - Scrub preview

    /// The frame under the scrubber thumb, and which ten-second bucket it is.
    ///
    /// Netflix quantises these — asking for 600396ms returns the frame for
    /// 600000 — so the bucket is the cache key and a drag across a few seconds
    /// asks for nothing new.
    private(set) var previewFrame: PreviewFrame?

    /// Decoded here rather than in the view, so a frame that arrives and then
    /// fails to become an image says so. Those two look identical on screen,
    /// and the round that chased this could not tell them apart.
    struct PreviewFrame: Equatable, Sendable {
        let bucket: Int
        let image: UIImage
    }

    @ObservationIgnored private var previewRequestBucket: Int?

    /// How far the scrub thumb is from the transport bar's centre, in points.
    ///
    /// The preview follows the thumb, and the two live in different ornaments —
    /// so there is no shared coordinate space to ask. What they do share is a
    /// horizontal centre: both hang off `.scene(.bottom)`, which centres them
    /// on the same point. A distance from that centre is therefore the one
    /// measurement that means the same thing in both.
    private(set) var previewOffsetX: CGFloat = 0

    func setPreviewOffset(_ offset: CGFloat) {
        previewOffsetX = offset
    }

    /// Netflix's own quantisation, mirrored here so the app can tell whether
    /// it already has the frame before asking for it.
    private static func previewBucket(for seconds: Double) -> Int {
        Int((seconds / 10).rounded(.down))
    }

    func requestPreviewFrame(at seconds: Double) {
        // Deliberately **not** gated on `isPlayerAPIAvailable`. That flag is a
        // diagnostic: it is set five seconds into a viewing so the log can say
        // whether seeks are going through Netflix's player or falling back.
        // Using it as a precondition meant a viewer who reached for the
        // scrubber before those five seconds were up got no preview at all —
        // measured, and the seek beside it worked the whole time because it
        // does what this now does: try, and let the answer say why not.
        guard isWatching else {
            catalogLog("preview: not watching")
            return
        }
        let bucket = Self.previewBucket(for: seconds)
        guard previewFrame?.bucket != bucket, previewRequestBucket != bucket else { return }
        previewRequestBucket = bucket
        Task {
            guard let webView = webViewStorage else { return }
            let result = try? await webView.callAsyncJavaScript(
                NetflixPlayerAPI.trickPlayFrameSource(atSeconds: seconds),
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            previewRequestBucket = nil
            guard let json = result as? String,
                  let frame = NetflixPlayerAPI.FrameResult.decode(json) else {
                catalogLog("preview: no answer from the page")
                return
            }
            guard frame.ok, let url = frame.url else {
                catalogLog("preview: refused — \(frame.why ?? "no reason given")")
                return
            }
            guard let comma = url.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(url[url.index(after: comma)...])),
                  let image = UIImage(data: data) else {
                catalogLog("preview: arrived but would not decode — \(frame.about ?? "")")
                return
            }
            catalogLog("preview: bucket \(bucket), \(Int(image.size.width))x\(Int(image.size.height))"
                + " from \(url.count) chars, \(frame.about ?? "")")
            previewFrame = PreviewFrame(bucket: bucket, image: image)
        }
    }

    func clearPreviewFrame() {
        previewFrame = nil
        previewRequestBucket = nil
    }

    /// Ends the viewing and returns to where it started. Leaves the system
    /// player first if it has the picture — otherwise the route unwinds
    /// underneath a player still presented over everything.
    func stopWatching() {
        if playbackSurface == .docked {
            evaluateInPage(NativeVideoHandoff.leaveSource)
        }
        evaluateInPage(NetflixInlinePlayer.stopSource)
    }

    private func evaluateInPage(_ source: String) {
        guard let webView = webViewStorage else { return }
        webView.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// Hands the video to the system player, which is the one route to docking
    /// it into a visionOS Environment — and which costs the scrubber, the skip
    /// buttons, Skip Intro and the next-episode card for as long as it lasts.
    /// A viewer asks for this; nothing does it on their behalf.
    ///
    /// Needs nothing from them beyond the press: `WKWebView` runs app script
    /// with `forceUserGesture:YES`, so the call carries its own activation.
    func dockIntoEnvironment() {
        evaluateInPage(NativeVideoHandoff.enterSource)
    }

    func setRowScrollingEnabled(_ enabled: Bool) {
        guard enabled != isRowScrollingEnabled else { return }
        setInjection(
            enabled: enabled,
            defaultsKey: NetflixRowScrolling.defaultsKey,
            enableSource: NetflixRowScrolling.source,
            disableSource: NetflixRowScrolling.disableSource,
            store: { isRowScrollingEnabled = $0 }
        )
    }

    /// Netflix is a single-page app: most route changes never touch
    /// `WKNavigationDelegate`. KVO on the web view itself is the only source
    /// of truth that also covers `history.pushState` routing.
    private func observeWebViewState(of webView: WKWebView) {
        let onChange: @Sendable (WKWebView, Any) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.webViewStateChanged() }
        }
        webViewObservations = [
            webView.observe(\.url, changeHandler: onChange),
            webView.observe(\.canGoBack, changeHandler: onChange),
            webView.observe(\.canGoForward, changeHandler: onChange),
            webView.observe(\.estimatedProgress, changeHandler: onChange)
        ]
    }

    private func webViewStateChanged() {
        guard let webView = webViewStorage else { return }
        currentURL = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        estimatedProgress = webView.estimatedProgress
        // Persist only settled pages: while loading, currentURL is a
        // provisional destination that may still fail and would otherwise
        // overwrite the last good restoration point.
        if isLoading == false {
            persistCurrentURLIfSafe()
        }
        // Leaving the watch route ends any handoff that was up, whether the
        // viewer left it or Netflix navigated out from under it.
        if isWatching == false, playbackSurface != .window {
            playbackSurface = .window
            evaluateInPage(NetflixPlayerMetadata.setCaptionsSource(mirrored: false))
        }
        schedulePlayerAPICheckIfNeeded()
        scheduleTrackReadIfNeeded()
        scheduleCatalogueReadIfNeeded()
        scheduleProfileReadIfNeeded()
    }

    /// Netflix leaves its profile menu in the DOM on every signed-in page, so
    /// this only has to run when the route changes — and it has to run then,
    /// because a switch rebuilds the menu around a different current profile.
    private func scheduleProfileReadIfNeeded() {
        let path = webViewStorage?.url?.path ?? ""
        guard path.isEmpty == false, path != profileReadPath else { return }
        profileReadPath = path
        Task {
            await refreshProfiles()
            await refreshGenres()
        }
    }

    /// Reads Netflix's genre menu for the route showing.
    ///
    /// The app shipped with two genres hardcoded because that is what its tabs
    /// needed. Netflix has the rest behind a dropdown, and the list is
    /// contextual — 21 under 영화, 19 different ones under 시리즈 — so it is
    /// read per route rather than kept.
    func refreshGenres() async {
        guard let webView = webViewStorage else { return }
        let path = webViewStorage?.url?.path ?? ""
        guard path.hasPrefix("/browse/genre/") else {
            genres = []
            currentGenreName = ""
            return
        }
        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.readGenresSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let list = NetflixCatalogReader.decodeGenres(json: json) else { return }
        genres = list.genres
        currentGenreName = list.current
        catalogLog("genres: \(list.genres.count) under \(list.current)")
    }

    /// Opens one of Netflix's genres. The id came off its own link, so this is
    /// the route that link would have taken.
    func openGenre(_ genre: NetflixCatalogReader.Genre) {
        load(NetflixURLPolicy.makeURL(path: "/browse/genre/\(genre.id)"))
    }

    /// Reads the catalogue the first time a browse route settles.
    ///
    /// Hung off the KVO path rather than `didFinish`: Netflix is a single-page
    /// app, so most route changes never reach `WKNavigationDelegate`, and an
    /// earlier version of this never fired for exactly that reason — the
    /// warning was already written a few lines above when it happened.
    private func scheduleCatalogueReadIfNeeded() {
        guard isNativeRowsEnabled else { return }
        let path = webViewStorage?.url?.path ?? ""
        guard Self.isBrowsablePath(path) else { return }
        // Latched synchronously, before the Task exists. KVO fires several
        // times while a route settles, and gating on the async flags let
        // seven reads run at once the first time this shipped.
        //
        // Latched **per route**, not once per launch. A single latch meant
        // the rows read from Home were still the rows drawn on Series, and
        // meant the profile chooser — which is also at /browse — spent the
        // one read the session was ever going to get.
        guard catalogueReadPath != path else { return }
        catalogueReadPath = path
        // Whatever is on screen belongs to the route being left.
        catalogue = nil
        didAttemptCatalogue = false
        isCatalogueUnreadable = false
        Task { await readCatalogueOnceSomeoneIsWatching(path: path) }
    }

    /// Whether the route showing is one the app draws itself.
    ///
    /// On these the web view is **never** revealed. The native surface covers
    /// every state the route can be in — chooser, loading, rows, and a read
    /// that failed — because the alternative is what the device log caught:
    /// the reader gave up, Netflix's own carousel came through, and a tap in
    /// it went to Netflix's own detail page.
    var isOnBrowsableRoute: Bool {
        Self.isBrowsablePath(currentURL?.path ?? "")
    }

    /// Every route the catalogue can be read from. Netflix serves three
    /// different markups across them and the reader now takes all three; what
    /// they have in common is that they are lists of titles.
    private static func isBrowsablePath(_ path: String) -> Bool {
        path == "/browse" || path.hasPrefix("/browse/")
            || path == "/latest" || path.hasPrefix("/latest/")
            || path == "/search" || path.hasPrefix("/search/")
    }

    /// Holds the browse surface until the page is actually a catalogue, then
    /// reads it.
    ///
    /// **This does not wait on a URL change, and that is the whole point.**
    /// Netflix's profile chooser is at `/browse`, the same path as the
    /// catalogue, and choosing a profile does not move the URL — so there is
    /// no navigation to hang a re-read off. An earlier version asked the page
    /// once, found neither a chooser nor rows because nothing had rendered
    /// yet, swept an empty page three times, and gave up. Measured on device:
    ///
    /// ```
    /// ready path=/browse
    /// [apCatalog] attempt 1 found nothing usable      ← the chooser, unrendered
    /// [apCatalog] read 0 rows … from /browse
    /// [apCatalog] attempt 3 found nothing usable
    /// press id=<null> under=profile-avatar            ← Netflix's own web chooser
    /// ```
    ///
    /// So it polls the page instead. Whatever the page is showing — nothing
    /// yet, a chooser, or rows — this keeps asking until it is rows, and the
    /// native surface stays up throughout.
    private func readCatalogueOnceSomeoneIsWatching(path: String) async {
        var failedReads = 0

        // Bounded: a page nobody answers must not leave a task polling for
        // the life of the app.
        for tick in 0..<600 {
            guard isNativeRowsEnabled, webViewStorage != nil else { break }
            // A route change schedules its own read; this one is done.
            guard webViewStorage?.url?.path == path else { break }

            let state = await readBrowseState()

            if state.chooser {
                if isChoosingProfile == false {
                    isChoosingProfile = true
                    catalogLog("profile chooser is up — asking who is watching")
                    await refreshProfiles()
                }
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            isChoosingProfile = false

            if state.rows > 0 {
                await refreshCatalogue()
                if catalogue != nil { return }
                failedReads += 1
                // The page says it has rows and the reader cannot make a
                // catalogue of them. Three of those is a page this build does
                // not understand, and retrying forever would only hide it.
                if failedReads >= 3 {
                    catalogLog("gave up on \(path) after \(failedReads) reads of a page with rows")
                    isCatalogueUnreadable = true
                    return
                }
            } else if tick == 20 {
                // Twenty seconds of a page with neither a chooser nor a row.
                // Worth saying, and worth showing something other than a
                // spinner that never ends.
                catalogLog("\(path) has shown neither a chooser nor a row for 20s")
                isCatalogueUnreadable = true
            }

            try? await Task.sleep(for: .seconds(1))
        }

        isChoosingProfile = false
        catalogueReadPath = nil
    }

    /// Asks the page what it is showing. Cheap — no sweep, no waiting.
    private func readBrowseState() async -> NetflixCatalogReader.BrowseState {
        guard let webView = webViewStorage else {
            return NetflixCatalogReader.BrowseState(chooser: false, rows: 0)
        }
        let result = try? await webView.callAsyncJavaScript(
            NetflixCatalogReader.browseStateSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let state = NetflixCatalogReader.decodeBrowseState(json: json) else {
            return NetflixCatalogReader.BrowseState(chooser: false, rows: 0)
        }
        return state
    }

    /// Lets the viewer ask again after the surface gave up.
    func retryCatalogue() {
        isCatalogueUnreadable = false
        didAttemptCatalogue = false
        catalogue = nil
        let path = webViewStorage?.url?.path ?? ""
        guard Self.isBrowsablePath(path) else { return }
        catalogueReadPath = path
        Task { await readCatalogueOnceSomeoneIsWatching(path: path) }
    }

    /// Reads who is watching. Cheap enough to run whenever a route settles —
    /// no menu is opened and nothing is swept.
    func refreshProfiles() async {
        guard let webView = webViewStorage else { return }
        let result = try? await webView.callAsyncJavaScript(
            NetflixProfiles.readSource,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String,
              let roster = NetflixProfiles.decode(json: json) else { return }
        // A page that has neither surface — a watch route, the welcome — is
        // not an account that lost its profiles.
        guard roster.isEmpty == false else { return }
        profiles = roster.profiles
        catalogLog("profiles: \(roster.profiles.count)"
            + (roster.isChoosing ? ", chooser" : ", watching as \(currentProfile?.name ?? "?")"))
    }

    /// Switches by pressing the entry Netflix put in the page.
    ///
    /// The app builds no switch URL: the chooser's profiles are links and the
    /// menu's are buttons, and Netflix decides what pressing one means — the
    /// same bargain `pressBillboard` makes with the hero.
    func switchProfile(_ profile: NetflixProfiles.Profile) async {
        guard let webView = webViewStorage, isSwitchingProfile == false else { return }
        isSwitchingProfile = true
        defer { isSwitchingProfile = false }

        let result = try? await webView.callAsyncJavaScript(
            NetflixProfiles.switchSource,
            arguments: ["id": profile.id],
            in: nil,
            contentWorld: .defaultClient
        )
        guard (result as? Bool) == true else {
            catalogLog("profile \(profile.id): Netflix's own control is gone")
            return
        }
        catalogLog("switched to \(profile.name)")
        // Everything on screen belongs to whoever was watching a moment ago.
        catalogue = nil
        didAttemptCatalogue = false
        catalogueReadPath = nil
        // Netflix rebuilds the page in place, so nothing else will say when
        // it is worth reading again.
        try? await Task.sleep(for: .seconds(2))
        await refreshProfiles()
        let path = webViewStorage?.url?.path ?? ""
        if Self.isBrowsablePath(path) {
            catalogueReadPath = path
            await readCatalogueOnceSomeoneIsWatching(path: path)
        }
    }

    var isWatching: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isWatchPlaybackURL(currentURL)
    }

    var isSignedOut: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isSignedOutURL(currentURL)
    }

    /// The marketing root gets a native welcome surface; login and signup
    /// pages show Netflix's real form so Password AutoFill can offer saved
    /// netflix.com credentials.
    var isShowingWelcome: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isMarketingURL(currentURL)
    }

    func signIn() {
        load(NetflixURLPolicy.loginURL)
    }

    var isShowingLaunchSurface: Bool {
        hasCommittedContent == false && navigationFailure == nil
    }

    func start() {
        didRequestStart = true
        startIfReady()
    }

    private func startIfReady() {
        guard didRequestStart, didStart == false, webViewStorage != nil else { return }

        let restoredURL = defaults.string(forKey: DefaultsKey.lastURL)
            .flatMap(URL.init(string:))
            .flatMap(NetflixURLPolicy.restorationURL)
        let target = pendingURL ?? restoredURL ?? NetflixURLPolicy.homeURL
        pendingURL = nil
        load(target)
    }

    func go(to destination: NetflixDestination) {
        navigate(to: destination.url)
    }

    /// Netflix search is query-driven: a bare /search page has nothing to
    /// show and bounces back to browse, so search only navigates once there
    /// is a query to run.
    func search(for query: String) {
        guard let url = NetflixURLPolicy.searchURL(for: query) else { return }
        load(url)
    }

    /// The active search query, or nil when the current page is not a
    /// results page — drives the Search tab's empty state.
    var searchQuery: String? {
        guard let currentURL,
              currentURL.path.lowercased() == "/search",
              let items = URLComponents(url: currentURL, resolvingAgainstBaseURL: false)?.queryItems,
              let q = items.first(where: { $0.name == "q" })?.value,
              q.isEmpty == false else {
            return nil
        }
        return q
    }

    /// Tab taps reuse session history when the target page is already in
    /// it: WebKit's page cache restores DOM and scroll position instantly,
    /// like a native tab switch. Any miss degrades to a fresh load.
    private func navigate(to url: URL) {
        guard let webView = webViewStorage,
              navigationFailure == nil,
              defaults.bool(forKey: "netflix.disableInstantTabSwitch") == false,
              let targetTab = NetflixTab(matching: url) else {
            load(url)
            return
        }

        let list = webView.backForwardList
        let candidates = Array(list.backList.reversed()) + list.forwardList
        if let item = candidates.first(where: { NetflixTab(matching: $0.url) == targetTab }),
           webView.go(to: item) != nil {
            didStart = true
            return
        }

        // First visit to a section: Netflix's own client-side router can
        // switch without a document reload — much faster than a full load
        // and no white flash. A miss falls back to the normal load. Any
        // signed-in non-watch page (including genre pages) hosts the SPA
        // shell whose hidden header nav the script clicks.
        let onSPAPage = webView.url.map {
            NetflixURLPolicy.allowsInApp($0)
                && NetflixURLPolicy.isWatchPlaybackURL($0) == false
                && NetflixURLPolicy.isSignedOutURL($0) == false
        } ?? false
        if isPageTreatmentsEnabled, onSPAPage {
            didStart = true
            let script = "window.__nvTreatments ? window.__nvTreatments.navigate('\(url.path)') : false"
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
                let handled = ((try? result.get()) as? Bool) ?? false
                if handled == false {
                    self?.load(url)
                }
            }
            return
        }

        load(url)
    }

    /// Account and profile management have no native equivalent — they are
    /// Netflix's own forms, and the app does not handle credentials or
    /// billing. They go to Safari rather than into this window: the browse
    /// surface is the app's, and a Netflix web page inside it is exactly what
    /// a viewer cannot tell apart from the app failing.
    func openAccount() {
        externalURL = NetflixURLPolicy.accountURL
    }

    func manageProfiles() {
        externalURL = NetflixURLPolicy.manageProfilesURL
    }

    func signOut() async {
        if let webViewStorage {
            await webViewStorage.pauseAllMediaPlayback()
        }
        defaults.removeObject(forKey: DefaultsKey.lastURL)
        load(NetflixURLPolicy.signOutURL)
    }

    func resetNetflixSession() async {
        guard isResettingSession == false else { return }
        isResettingSession = true
        defer { isResettingSession = false }

        if let webViewStorage {
            await webViewStorage.pauseAllMediaPlayback()
            await webViewStorage.closeAllMediaPresentations()
        }

        let dataStore = WKWebsiteDataStore.default()
        let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: dataTypes)
        let netflixRecords = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("netflix") || name.contains("nflx")
        }
        await dataStore.removeData(ofTypes: dataTypes, for: netflixRecords)

        defaults.removeObject(forKey: DefaultsKey.lastURL)
        hasCommittedContent = false
        navigationFailure = nil
        load(NetflixURLPolicy.homeURL)
    }

    func goBack() {
        guard let webView = webViewStorage, webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard let webView = webViewStorage, webView.canGoForward else { return }
        webView.goForward()
    }

    func reload() {
        guard let webView = webViewStorage else { return }
        navigationFailure = nil
        if webView.url == nil {
            load(NetflixURLPolicy.homeURL)
        } else {
            webView.reload()
        }
    }

    func handleDeepLink(_ url: URL) {
        guard let netflixURL = NetflixURLPolicy.netflixURL(from: url) else { return }
        // On a cold launch the deep link can arrive before the web view
        // exists; buffer it so startIfReady honors it instead of the
        // restored page.
        if webViewStorage == nil {
            pendingURL = netflixURL
            didRequestStart = true
        } else {
            load(netflixURL)
        }
    }

    /// Pauses playback only when the app truly leaves the shared space. On
    /// visionOS a scene turns `.inactive` whenever the user focuses another
    /// app's window; pausing there would break side-by-side viewing.
    func pauseMediaForBackground() async {
        guard let webViewStorage else { return }
        await webViewStorage.pauseAllMediaPlayback()
    }

    func takeExternalURL() -> URL? {
        defer { externalURL = nil }
        return externalURL
    }

#if targetEnvironment(simulator)
    func dismissSimulatorPlaybackNotice() {
        isShowingSimulatorPlaybackNotice = false
    }
#endif

    private func load(_ url: URL) {
        guard let webView = webViewStorage else { return }
        // Any explicit load satisfies the start handshake, so a warm deep
        // link that lands before start() cannot be clobbered by it.
        didStart = true
#if targetEnvironment(simulator)
        isShowingSimulatorPlaybackNotice = false
#endif
        navigationFailure = nil
        let request = URLRequest(
            url: url,
            cachePolicy: .useProtocolCachePolicy,
            timeoutInterval: 60
        )
        webView.load(request)
    }

    private func navigationStarted() {
        isLoading = true
        navigationFailure = nil
        webViewStateChanged()
    }

    private func navigationCommitted() {
        hasCommittedContent = true
        webViewStateChanged()
    }

    private func navigationFinished() {
        hasCommittedContent = true
        isLoading = false
        estimatedProgress = 1
        navigationFailure = nil
        consecutiveProcessTerminations = 0
        webViewStateChanged()
    }

    private func navigationFailed(_ error: Error) {
        // Reset loading state even for suppressed errors — a cancelled
        // navigation still ended, and nothing else will clear the flag.
        isLoading = false
        webViewStateChanged()

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKit reports "frame load interrupted" (102) when a navigation is
        // cancelled by policy — e.g. handing an external link to the system.
        // That is routine, not a failure worth a full-screen overlay.
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 {
            return
        }

        navigationFailure = NavigationFailure(
            title: String(localized: "Netflix couldn’t load"),
            message: error.localizedDescription,
            canRetry: true
        )
    }

    private func persistCurrentURLIfSafe() {
        guard let url = NetflixURLPolicy.restorationURL(from: currentURL) else { return }
        let value = url.absoluteString
        guard value != defaults.string(forKey: DefaultsKey.lastURL) else { return }
        defaults.set(value, forKey: DefaultsKey.lastURL)
    }

}

extension NetflixWebSession: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if navigationAction.targetFrame?.isMainFrame == false {
            let isSafeSubframeURL = url.scheme?.lowercased() == "https"
                || url.absoluteString == "about:blank"
            decisionHandler(isSafeSubframeURL ? .allow : .cancel)
            return
        }

#if targetEnvironment(simulator)
        if NetflixURLPolicy.isWatchPlaybackURL(url) {
            isShowingSimulatorPlaybackNotice = true
            decisionHandler(.cancel)
            return
        }
#endif

        if NetflixURLPolicy.allowsInApp(url), navigationAction.shouldPerformDownload == false {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
            return
        }

        if Self.externalURLSchemes.contains(url.scheme?.lowercased() ?? "") {
            externalURL = url
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        navigationStarted()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        navigationCommitted()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        navigationFinished()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: Error
    ) {
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        navigationFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        consecutiveProcessTerminations += 1

        if consecutiveProcessTerminations <= 2 {
            // A crash before the first commit leaves url nil, making
            // reload() a no-op that would strand the launch splash.
            if webView.url == nil {
                load(NetflixURLPolicy.homeURL)
            } else {
                webView.reload()
            }
        } else {
            navigationFailure = NavigationFailure(
                title: String(localized: "Netflix needs to reload"),
                message: String(localized: "The web content process stopped repeatedly. Reloading should restore your Netflix session."),
                canRetry: true
            )
        }
    }
}

extension NetflixWebSession: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
            return nil
        }

        // window.open("about:blank") would replace the live Netflix page with
        // an empty one; popups only follow into this web view for real pages.
        if url.absoluteString == "about:blank" {
            return nil
        }

        if NetflixURLPolicy.allowsInApp(url) {
            webView.load(navigationAction.request)
        } else if Self.externalURLSchemes.contains(url.scheme?.lowercased() ?? "") {
            externalURL = url
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        Task { await webView.pauseAllMediaPlayback() }
    }
}
