import Foundation
import Observation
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
    @ObservationIgnored private lazy var inlinePlayerBridge = NetflixInlinePlayerBridge { [weak self] state in
        self?.playerState = state
    }
    /// What the page says about playback, for the app's own transport.
    private(set) var playerState = NetflixInlinePlayer.State()
    private(set) var isAppPlayerControlsEnabled = true
    /// Where a viewing is in its life.
    ///
    /// Playback lives in fullscreen and nowhere else, so the window's only job
    /// during one is to not be seen: everything but `idle` is covered. Each
    /// other state is given a deadline, because a cover whose release signal
    /// never arrives is worse than no cover — an earlier one sat over playing
    /// audio with no way past it.
    enum PlaybackEntry: Sendable {
        /// Not watching. The catalogue is the window.
        case idle
        /// Play was pressed. Fullscreen has been asked for and the route is on
        /// its way to `/watch`; neither has landed yet.
        case entering
        /// Fullscreen is up on a watch route. Losing it now is the viewer
        /// saying they are done.
        case watching
        /// They said it. Playback is stopping and the route is unwinding.
        case leaving
    }

    private(set) var playbackEntry = PlaybackEntry.idle
    /// What the page last reported through `fullscreenchange`.
    @ObservationIgnored private var isFullscreenPresented = false
    /// One retry, for a fullscreen request that did not survive the trip from
    /// the browse route to `/watch`.
    @ObservationIgnored private var didRetryPlaybackFullscreen = false
    @ObservationIgnored private var playbackEntryDeadline = 0
#if DEBUG
    @ObservationIgnored private let diagnostics = NetflixDiagnostics()
#endif
    @ObservationIgnored private var webViewStorage: WKWebView?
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
    /// The title the detail sheet is showing, read out of Netflix's modal.
    var titleDetail: NetflixCatalogReader.TitleDetail?
    private(set) var isOpeningTitle = false
    private(set) var extendingRowID: String?
    /// Rows that answered a page-forward with nothing new. Netflix reports no
    /// row length, so the end is only discoverable by hitting it.
    private(set) var exhaustedRowIDs: Set<String> = []
    @ObservationIgnored private var didScheduleCatalogueRead = false
    /// Set when the page asks the app to present a title; drives the sheet.
    var presentedTitleID: String?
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

        defaults.register(defaults: [
            NetflixPageTreatments.defaultsKey: true,
            // Off: rebuilding the row as a scroll view moves pixels but not
            // Netflix's page index, and its click handling reads that index —
            // so a tap opened whatever sat in the same slot on the page
            // Netflix still believed it was showing. See the type.
            NetflixRowScrolling.defaultsKey: false,
            NetflixCatalogReader.defaultsKey: true,
            NetflixInlinePlayer.defaultsKey: true
        ])
        // Row scrolling shipped switched on for a while before the page-index
        // desync came to light. A stored preference survives a change of
        // default, so anyone who used those builds is switched back once —
        // leaving it on can open the wrong title.
        if defaults.bool(forKey: "web.rowScrolling.retired") == false {
            defaults.set(false, forKey: NetflixRowScrolling.defaultsKey)
            defaults.set(true, forKey: "web.rowScrolling.retired")
        }

        isPageTreatmentsEnabled = defaults.bool(forKey: NetflixPageTreatments.defaultsKey)
        isRowScrollingEnabled = defaults.bool(forKey: NetflixRowScrolling.defaultsKey)
        isNativeRowsEnabled = defaults.bool(forKey: NetflixCatalogReader.defaultsKey)
        isAppPlayerControlsEnabled = defaults.bool(forKey: NetflixInlinePlayer.defaultsKey)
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
        // These compose rather than compete. One takes Netflix's player
        // fullscreen so it can be docked into an Environment; the others draw
        // the transport over it and report playback state. Making them
        // exclusive was a mistake from when the fullscreen route was AVKit's,
        // which really did preclude the other.
        if isAppPlayerControlsEnabled {
            controller.addUserScript(NetflixInlinePlayer.userScript)
            // Drawn inside the page because that is the only surface that
            // survives fullscreen: WebKit presents it outside our window, so
            // nothing the app draws can sit over the picture.
            controller.addUserScript(NetflixPlayerControls.userScript)
        }
        do {
            controller.addUserScript(NetflixFullscreen.userScript)
            // Needed again, for docking rather than for AVKit. An Environment
            // lifts the <video> and nothing else, so Netflix's subtitles —
            // HTML beside the video, not in it — do not come along. Mirroring
            // them into a real TextTrack attaches them to the element itself,
            // which is what does travel.
            controller.addUserScript(NetflixPlayerMetadata.userScript)
        }
        if isRowScrollingEnabled {
            controller.addUserScript(NetflixRowScrolling.userScript)
        }
        controller.addUserScript(NetflixTitlePresentation.browseScript)
    }

    /// A title tap opens the app's own sheet; a play press inside it comes
    /// back here, because this web view owns the session, the native player
    /// handoff and cinema dimming — nothing else ever plays.
    private func handleTitleRequest(_ request: NetflixTitlePresentation.Request) {
        switch request {
        case .open(let id):
            presentedTitleID = id
        case .play(let id):
            presentedTitleID = nil
            load(NetflixURLPolicy.makeURL(path: "/watch/\(id)"))
        }
    }

    /// The sheet's own web view. It shares `WKWebsiteDataStore.default()`, so
    /// the sign-in and DRM material live in one place regardless of how many
    /// surfaces the app puts on screen.
    func makeTitleDetailWebView(titleID: String) -> WKWebView {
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
        webView.load(URLRequest(url: NetflixURLPolicy.makeURL(path: "/title/\(titleID)")))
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
    /// Netflix's modal is opened in the page but never shown — it is only the
    /// source of the text. What the viewer gets is a SwiftUI sheet, which is
    /// what a detail-of-this-thing should be on visionOS, and it means the
    /// page never has to be revealed. Revealing it was what made the
    /// catalogue appear to jump: the page sits at its own scroll position,
    /// nothing like where the native rows were.
    ///
    /// The modal stays open behind the sheet so its play button can be
    /// pressed, and is closed through its own close button on dismiss.
    func openTitle(_ tile: NetflixCatalogReader.Tile) {
        Task {
            guard let webView = webViewStorage else {
                presentedTitleID = tile.jbv
                return
            }
            isOpeningTitle = true
            defer { isOpeningTitle = false }

            let result = try? await webView.callAsyncJavaScript(
                NetflixCatalogReader.openTitleSource,
                arguments: ["id": tile.jbv],
                in: nil,
                contentWorld: .defaultClient
            )
            struct Read: Decodable {
                let ok: Bool
                let storyArt: String?
                let titleLogo: String?
                let facts: String?
                let supplemental: String?
                let synopsis: String?
                let genres: String?
                let cast: String?
                let hasPlay: Bool?
                let hasMyList: Bool?
            }
            guard let json = result as? String,
                  let data = json.data(using: .utf8),
                  let read = try? JSONDecoder().decode(Read.self, from: data),
                  read.ok else {
                // The tile has been paged out of its row, so Netflix cannot be
                // asked about it. The web sheet loads /title/<id> and always
                // works.
                catalogLog("tile \(tile.jbv) is no longer on the page — using the web sheet")
                presentedTitleID = tile.jbv
                return
            }

            titleDetail = NetflixCatalogReader.TitleDetail(
                id: tile.jbv,
                name: tile.title,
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
            catalogLog("read detail for \(tile.jbv)")
        }
    }

    private func handlePlayerPhase(_ phase: NetflixPlayerBridge.Phase) {
        switch phase {
        case .fullscreen:
            isFullscreenPresented = true
            advancePlaybackEntry()
#if DEBUG
            scheduleSeekProbe()
#endif
        case .left:
            isFullscreenPresented = false
            advancePlaybackEntry()
        case .report(let detail):
            catalogLog("player: \(detail)")
        }
    }

    /// Moves the viewing along from the only two facts that define it: whether
    /// fullscreen is up, and whether the route is a watch route. Called from
    /// both, since either can arrive first — fullscreen is asked for on the
    /// browse route, before Netflix has navigated anywhere.
    private func advancePlaybackEntry() {
        switch playbackEntry {
        case .idle:
            break

        case .entering:
            if isFullscreenPresented, isWatching {
                setPlaybackEntry(.watching, deadline: nil)
            } else if isWatching, isFullscreenPresented == false,
                      didRetryPlaybackFullscreen == false {
                // Asked for on `/browse` and lost on the way here. The player
                // exists now, so ask again: a fresh evaluation carries a fresh
                // gesture, so this needs nothing from the viewer.
                didRetryPlaybackFullscreen = true
                enterFullscreen()
            }

        case .watching:
            if isFullscreenPresented == false {
                setPlaybackEntry(.leaving, deadline: 6)
                evaluateInPage(NetflixFullscreen.stopWatchingSource)
            } else if isWatching == false {
                // Netflix navigated out from under the player by itself.
                // Nothing left to end.
                setPlaybackEntry(.idle, deadline: nil)
            }

        case .leaving:
            if isWatching == false {
                setPlaybackEntry(.idle, deadline: nil)
            }
        }
    }

    /// Every state but `idle` hides the window, so every one of them gets a
    /// way out that does not depend on a signal arriving.
    private func setPlaybackEntry(_ entry: PlaybackEntry, deadline seconds: Int?) {
        playbackEntry = entry
        playbackEntryDeadline += 1
        guard let seconds else { return }
        let issued = playbackEntryDeadline
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard playbackEntryDeadline == issued, playbackEntry == entry else { return }
            catalogLog("player: \(entry) timed out; uncovering")
            playbackEntry = .idle
        }
    }

#if DEBUG
    /// Runs the seek probe a little after the system player takes over, so
    /// the answer arrives from a real playing title on the real device.
    /// Five seconds is small enough not to spoil what is being watched.
    private func scheduleSeekProbe() {
        Task {
            try? await Task.sleep(for: .seconds(12))
            guard let webView = webViewStorage, isWatching else { return }
            let result = try? await webView.callAsyncJavaScript(
                NetflixPlayerMetadata.seekProbeSource,
                arguments: [:],
                in: nil,
                contentWorld: .defaultClient
            )
            catalogLog("player: \((result as? String) ?? "seek probe returned nothing")")
        }
    }
#endif

    /// Starts a viewing: fullscreen first, then play.
    ///
    /// That order is the whole point. Netflix navigates to `/watch/<id>` and
    /// builds its player itself, which takes seconds — long enough that asking
    /// for fullscreen afterwards reads as a second player opening on top of
    /// the first. Asking before means everything Netflix does happens inside a
    /// page that is already fullscreen, and the viewer sees one transition.
    ///
    /// Fullscreen goes in its own evaluation because the gesture `WKWebView`
    /// attaches to a script lasts only until that script returns, and
    /// `requestFullscreen()` has to be reached synchronously within it.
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
        }
        didRetryPlaybackFullscreen = false
        setPlaybackEntry(.entering, deadline: 20)
        evaluateInPage(NetflixFullscreen.enterDocumentSource)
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

    func addTitleDetailToMyList() {
        pressModalButton("myList", dismissing: false)
    }

    private func pressModalButton(_ which: String, dismissing: Bool) {
        guard let webView = webViewStorage else { return }
        if dismissing { titleDetail = nil }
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
        guard let webView = webViewStorage else { return }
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
            didScheduleCatalogueRead = true
            Task { await refreshCatalogue() }
        }
    }

    func seekPlayer(to seconds: Double) {
        evaluateInPage(NetflixInlinePlayer.seekSource(to: seconds))
    }

    func nudgePlayer(by seconds: Double) {
        evaluateInPage(NetflixInlinePlayer.nudgeSource(by: seconds))
    }

    func togglePlayPause() {
        evaluateInPage(NetflixInlinePlayer.togglePlaySource)
    }

    private func evaluateInPage(_ source: String) {
        guard let webView = webViewStorage else { return }
        webView.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// Enters fullscreen, which is where playback lives and the only route to
    /// an Environment. Needs nothing from the viewer: `WKWebView` runs app
    /// script with `forceUserGesture:YES`, so the call carries the activation
    /// `requestFullscreen()` asks for.
    func enterFullscreen() {
        evaluateInPage(NetflixFullscreen.enterSource)
    }

    /// One switch for "the app's transport, rather than Netflix's" — which is
    /// two scripts: the state reporter and the layer drawn over the picture.
    /// Turning it off gives Netflix's own player back exactly as it ships,
    /// including the taps the layer claims.
    func setAppPlayerControlsEnabled(_ enabled: Bool) {
        guard enabled != isAppPlayerControlsEnabled else { return }
        setInjection(
            enabled: enabled,
            defaultsKey: NetflixInlinePlayer.defaultsKey,
            enableSource: NetflixInlinePlayer.source + "\n" + NetflixPlayerControls.source,
            disableSource: NetflixInlinePlayer.disableSource + "\n"
                + NetflixPlayerControls.disableSource,
            store: { isAppPlayerControlsEnabled = $0 }
        )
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
        // The route is half of what decides where a viewing is: fullscreen is
        // asked for before Netflix has navigated, so `/watch` arriving is
        // often the second of the two facts, not the first.
        advancePlaybackEntry()
        scheduleCatalogueReadIfNeeded()
    }

    /// Reads the catalogue the first time a browse route settles.
    ///
    /// Hung off the KVO path rather than `didFinish`: Netflix is a single-page
    /// app, so most route changes never reach `WKNavigationDelegate`, and an
    /// earlier version of this never fired for exactly that reason — the
    /// warning was already written a few lines above when it happened.
    private func scheduleCatalogueReadIfNeeded() {
        // Latched synchronously, before the Task exists. KVO fires several
        // times while a route settles, and gating on the async flags let
        // seven reads run at once the first time this shipped.
        guard isNativeRowsEnabled, didScheduleCatalogueRead == false else { return }
        let path = webViewStorage?.url?.path ?? ""
        guard path == "/browse" || path.hasPrefix("/browse/") else { return }
        didScheduleCatalogueRead = true
        Task { await refreshCatalogue() }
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

    func openAccount() {
        load(NetflixURLPolicy.accountURL)
    }

    func manageProfiles() {
        load(NetflixURLPolicy.manageProfilesURL)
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
