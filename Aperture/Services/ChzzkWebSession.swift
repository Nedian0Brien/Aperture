import Foundation
import Observation
import WebKit

/// The web session behind the Chzzk surface.
///
/// Deliberately not `NetflixWebSession` with a switch in it. That type is 2,000
/// lines of catalogue reader, profile chooser, player bridge and page
/// treatments, all of which read a DOM that only netflix.com has; parameterising
/// it would carry every one of those into a service they cannot describe, and
/// would put a second author inside the file the Netflix work is still moving.
/// What Chzzk needs from a session right now is the part that is genuinely
/// general — hold a web view, decide what may load in it, remember where the
/// viewer was — so that is what this is.
///
/// **The page shows through here.** On Netflix's browse routes the app draws the
/// catalogue itself and the web view is never revealed, because a viewer who
/// lands in Netflix's own carousel has hit the bug this app exists to route
/// around. Chzzk has no native surface yet — nobody has been able to read its
/// DOM from this environment — and the honest consequence is that its own UI is
/// what the window shows. That is a smaller failure than a native surface built
/// from selectors nobody ran. See `AGENTS.md`, "Measure, do not guess".
@MainActor
@Observable
final class ChzzkWebSession: NSObject {
    struct NavigationFailure: Equatable, Sendable {
        let title: String
        let message: String
        let canRetry: Bool
    }

    private enum DefaultsKey {
        static let lastURL = "chzzk.lastSafeURL"
        static let dimming = "chzzk.dimSurroundings"
    }

    private static let externalURLSchemes: Set<String> = ["http", "https", "mailto", "itms-apps"]

    private let defaults: UserDefaults
    @ObservationIgnored private var webViewStorage: WKWebView?
    @ObservationIgnored private var webViewObservations: [NSKeyValueObservation] = []
    private var pendingURL: URL?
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

    private(set) var isPageTreatmentsEnabled = true
    private(set) var isNativeGridEnabled = true

    /// Chat for the stream on screen, oldest first.
    ///
    /// Capped: a busy channel produces thousands an hour and every one of them
    /// would otherwise be retained for the life of the session.
    private(set) var chatMessages: [ChzzkChat.Message] = []
    private static let chatBacklog = 300
    @ObservationIgnored private var chatSequence = 0
    /// The stream the current `chatMessages` belong to.
    @ObservationIgnored private var chatStreamPath: String?

    /// Whether chat has been pulled off into a window of its own.
    ///
    /// Attached is the default: chat hangs off the player's trailing edge as an
    /// ornament, floating beside the picture but following it. Detaching is a
    /// deliberate act — a button — because a window the viewer has to place is
    /// only worth the trouble when they want it somewhere specific.
    private(set) var isChatDetached = false

    func setChatDetached(_ detached: Bool) {
        guard detached != isChatDetached else { return }
        isChatDetached = detached
    }
    @ObservationIgnored private lazy var chatBridge = ChzzkChatBridge { [weak self] body in
        self?.receiveChat(body)
    }

    private func receiveChat(_ body: Any) {
        chatSequence += 1
        guard let message = ChzzkChat.Message(body: body, id: chatSequence) else {
            // Not logged per occurrence: emoticon-only lines are rejected here
            // and a busy channel produces them several times a second.
            return
        }
        chatMessages.append(message)
        if chatMessages.count > Self.chatBacklog {
            chatMessages.removeFirst(chatMessages.count - Self.chatBacklog)
        }
    }

    private func clearChat() {
        guard chatMessages.isEmpty == false else { return }
        chatMessages = []
    }

    // MARK: - Sending chat

    private(set) var chatComposer = ChzzkChat.Composer()

    func refreshChatComposer() async {
        guard isWatching, let webView = webViewStorage else { return }
        let result = try? await webView.callAsyncJavaScript(
            ChzzkChat.composerSource, arguments: [:], in: nil, contentWorld: .defaultClient
        )
        guard let json = result as? String, let composer = ChzzkChat.Composer(json: json) else { return }
        chatComposer = composer
        catalogLog("composer present=\(composer.isPresent) canSend=\(composer.canSend)")
    }

    /// Sends what the viewer typed, through the site's own field and button.
    ///
    /// The app never composes anything itself — this carries the viewer's own
    /// words to the page they are already looking at, which is the same boundary
    /// sign-in keeps: the site owns the account, the app owns the surface.
    func sendChat(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false, chatComposer.canSend else { return }
        run(ChzzkChat.sendSource(message: trimmed))
    }

    // MARK: - Following

    private(set) var follow = ChzzkChannel.Follow()

    func refreshFollow() async {
        guard isWatching, let webView = webViewStorage else { return }
        let result = try? await webView.callAsyncJavaScript(
            ChzzkChannel.readSource, arguments: [:], in: nil, contentWorld: .defaultClient
        )
        guard let json = result as? String, let state = ChzzkChannel.Follow(json: json) else { return }
        follow = state
    }

    /// Reads the label back rather than flipping the app's own copy: signed out
    /// the site answers a press with its login prompt and the state does not
    /// change, and a button that lies about what it did is worse than one that
    /// does nothing.
    func toggleFollow() {
        guard follow.isPresent, let webView = webViewStorage else { return }
        Task {
            let result = try? await webView.callAsyncJavaScript(
                ChzzkChannel.toggleSource, arguments: [:], in: nil, contentWorld: .defaultClient
            )
            guard let json = result as? String, let state = ChzzkChannel.Follow(json: json) else { return }
            follow = state
        }
    }

    // MARK: - Player

    private(set) var player = ChzzkPlayer.State()
    @ObservationIgnored private lazy var playerBridge = ChzzkPlayerBridge { [weak self] body in
        guard let state = ChzzkPlayer.State(body: body) else { return }
        self?.player = state
    }

    // MARK: - Showing the transport

    /// Whether the transport is on screen.
    ///
    /// A press on the picture toggles it and it stands down on its own while
    /// something is playing — the same bargain the Netflix surface makes, and
    /// the same one every video player makes. It stays up while paused, because
    /// a paused picture is one the viewer is looking at rather than watching.
    private(set) var isTransportVisible = true
    @ObservationIgnored private var transportHideToken = 0

    @ObservationIgnored private lazy var surfaceTapBridge = ChzzkSurfaceTapBridge { [weak self] in
        self?.toggleTransport()
    }

    /// Plain assignments, deliberately not wrapped in `withAnimation`: an
    /// ornament's `visibility` is not an animatable change and no ambient
    /// transaction reaches it. The motion lives on the ornament's *content*
    /// instead — see `transportChrome`, which the Netflix surface established
    /// and this one now shares.
    private func toggleTransport() {
        if isTransportVisible {
            transportHideToken += 1
            isTransportVisible = false
        } else {
            revealTransport()
        }
    }

    /// Called by the transport's own controls as well as by a press on the
    /// picture: pressing something should not be followed by the thing you
    /// pressed disappearing.
    func revealTransport() {
        isTransportVisible = true
        transportHideToken += 1
        let issued = transportHideToken
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard transportHideToken == issued, isWatching, player.isPaused == false else {
                return
            }
            isTransportVisible = false
        }
    }

    /// The shape the picture wants, for the window to take. Nil off a stream and
    /// nil until the element has decoded enough to know its own size — a window
    /// resized to a guess and then corrected would visibly jump.
    var videoAspectRatio: Double? {
        guard isWatching else { return nil }
        return player.aspectRatio
    }

    func togglePlayPause() {
        run(ChzzkPlayer.command("if (v.paused) { v.play(); } else { v.pause(); }"))
    }

    func setMuted(_ muted: Bool) {
        run(ChzzkPlayer.command("v.muted = \(muted);"))
    }

    func setVolume(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)
        // Unmuting on a volume change: dragging a slider on a muted player and
        // hearing nothing reads as a broken slider.
        run(ChzzkPlayer.command("v.volume = \(clamped); if (\(clamped) > 0) { v.muted = false; }"))
    }

    /// Seeking is refused on a live stream: there is nothing behind the live
    /// edge to seek to, and writing `currentTime` there stalls the element.
    func seek(to seconds: Double) {
        guard player.isScrubbable else { return }
        let clamped = min(max(seconds, 0), player.duration)
        run(ChzzkPlayer.command("v.currentTime = \(clamped);"))
    }

    func nudge(by seconds: Double) {
        guard player.isScrubbable else { return }
        seek(to: player.currentTime + seconds)
    }

    // MARK: - Quality, subtitles, speed, theatre

    private(set) var playerOptions = ChzzkPlayerSettings.Options()
    private(set) var playbackRate = 1.0

    /// Read once per stream rather than on a tick: opening the site's settings
    /// pane is a click on its real UI, and doing that twice a second would fight
    /// the page.
    func refreshPlayerOptions() async {
        guard isWatching, let webView = webViewStorage else { return }
        let result = try? await webView.callAsyncJavaScript(
            ChzzkPlayerSettings.readSource, arguments: [:], in: nil, contentWorld: .defaultClient
        )
        guard let json = result as? String, let options = ChzzkPlayerSettings.Options(json: json) else {
            catalogLog("player options unreadable")
            return
        }
        playerOptions = options
        catalogLog("options: \(options.qualities.count) qualities, \(options.subtitles.count) subtitle entries")
    }

    func selectQuality(_ label: String) {
        run(ChzzkPlayerSettings.selectSource(kind: .quality, label: label))
        playerOptions.currentQuality = label
    }

    func selectSubtitle(_ label: String) {
        run(ChzzkPlayerSettings.selectSource(kind: .subtitle, label: label))
        playerOptions.currentSubtitle = label
    }

    /// Set straight on the element. `playbackRate` is an ordinary property and
    /// measured settable here, so there is no reason to drive the site's menu
    /// for it the way quality and subtitles have to be.
    func setPlaybackRate(_ rate: Double) {
        playbackRate = rate
        run(ChzzkPlayer.command("v.playbackRate = \(rate);"))
    }

    /// Whether the room is being dimmed around the window.
    ///
    /// The platform's own effect, which the Netflix surface has used all along.
    /// It costs nothing, cannot be refused, and leaves every window where it
    /// is — which is why it is the default and the room below is not.
    private(set) var isDimmingSurroundings = true

    func setDimmingSurroundings(_ on: Bool) {
        isDimmingSurroundings = on
        defaults.set(on, forKey: DefaultsKey.dimming)
    }

    /// True when the page turned the handoff down. Drawn by the transport so a
    /// press that cannot work says so, rather than looking like a dead button.
    /// Cleared on the next attempt and when the stream changes.
    private(set) var didRefuseSystemPlayer = false

    /// Hands the picture to the system player. See
    /// `ChzzkPlayer.enterSystemPlayerSource` for what that costs and why it is
    /// a button.
    ///
    /// `evaluateJavaScript` rather than the `callAsyncJavaScript` the rest of
    /// this file uses: the call has to be reached in the same turn as the
    /// script entry point that supplies the user gesture.
    func dockIntoEnvironment() {
        guard isWatching, let webView = webViewStorage else { return }
        didRefuseSystemPlayer = false
        webView.evaluateJavaScript(
            ChzzkPlayer.enterSystemPlayerSource, in: nil, in: .defaultClient
        ) { [weak self] result in
            MainActor.assumeIsolated {
                let answer = (try? result.get()) as? String ?? "no answer"
                self?.catalogLog("system player: \(answer)")
                self?.didRefuseSystemPlayer = answer != "entered"
                    && answer != "entered-unreported"
                    && answer != "already"
            }
        }
    }

    private func run(_ script: String) {
        guard let webView = webViewStorage else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                script, arguments: [:], in: nil, contentWorld: .defaultClient
            )
        }
    }

    /// The catalogue the native grid draws. Nil until a read lands; the page
    /// shows through until then and if it never does.
    private(set) var catalogue: ChzzkCatalogReader.Catalogue?
    private(set) var isCatalogueLoading = false
    /// True once a read has run its retries, whether or not it found anything.
    private(set) var didAttemptCatalogue = false
    @ObservationIgnored private var catalogueReadPath: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        defaults.register(defaults: [
            ChzzkPageTreatments.defaultsKey: true,
            ChzzkCatalogReader.defaultsKey: true,
            DefaultsKey.dimming: true
        ])
        isPageTreatmentsEnabled = defaults.bool(forKey: ChzzkPageTreatments.defaultsKey)
        isNativeGridEnabled = defaults.bool(forKey: ChzzkCatalogReader.defaultsKey)
        isDimmingSurroundings = defaults.bool(forKey: DefaultsKey.dimming)
    }

    func setNativeGridEnabled(_ enabled: Bool) {
        guard enabled != isNativeGridEnabled else { return }
        isNativeGridEnabled = enabled
        defaults.set(enabled, forKey: ChzzkCatalogReader.defaultsKey)
        if enabled {
            scheduleCatalogueReadIfNeeded()
        } else {
            catalogue = nil
            didAttemptCatalogue = false
            catalogueReadPath = nil
        }
    }

    /// The routes whose grids have actually been read off the live site.
    ///
    /// `/category` and `/schedule` are absent on purpose: the first is a list of
    /// categories rather than of streams and the second is a timetable, and
    /// neither has been measured. Pointing the stream reader at them would
    /// return nothing and put an empty native surface over a page that works.
    static func isBrowsablePath(_ path: String) -> Bool {
        let trimmed = path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // `/category` redirects to `/category/ALL`, so the index is matched by
        // prefix — but a category *detail* (`/category/GAME/x/lives`) is a
        // stream list and already read by the ordinary path.
        if trimmed == "category" || trimmed.hasPrefix("category/") {
            return trimmed.split(separator: "/").count <= 2
        }
        return trimmed.isEmpty || ["lives", "clips", "following", "search"].contains(trimmed)
    }

    var isOnBrowsableRoute: Bool {
        Self.isBrowsablePath(currentURL?.path ?? "")
    }

    private func scheduleCatalogueReadIfNeeded() {
        guard isNativeGridEnabled, let path = webViewStorage?.url?.path else { return }
        guard Self.isBrowsablePath(path) else {
            catalogue = nil
            didAttemptCatalogue = false
            catalogueReadPath = nil
            return
        }
        guard catalogueReadPath != path else { return }
        catalogueReadPath = path
        catalogue = nil
        didAttemptCatalogue = false
        // A new route starts with everything still to give.
        hasMoreCatalogue = true
        dryLoadMoreRounds = 0
        Task { await readCatalogueUntilItArrives(path: path) }
    }

    /// Polls rather than reading once.
    ///
    /// This is a client-rendered SPA: `didFinish` fires on a shell whose `#root`
    /// is still empty, and the grid arrives over a separate fetch some time
    /// later. Measured while building the reader — a probe run 6 seconds after
    /// load found the page; one run immediately after `didFinish` found nothing
    /// at all. So this keeps asking until the answer is usable.
    private func readCatalogueUntilItArrives(path: String) async {
        isCatalogueLoading = true
        defer {
            isCatalogueLoading = false
            didAttemptCatalogue = true
        }

        // Bounded: a page nobody answers must not leave a task polling for the
        // life of the app.
        for _ in 0..<40 {
            guard isNativeGridEnabled, let webView = webViewStorage else { return }
            // A route change schedules its own read; this one is done.
            guard webView.url?.path == path else { return }

            if let found = await readCatalogue(), found.isUsable {
                // The read has to be of the page that was asked for, not just of
                // whatever was on screen when it ran. See `read(_:answers:)`.
                guard Self.read(found.path, answers: path) else {
                    catalogLog("discarded a read of \(found.path) while waiting for \(path)")
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                catalogue = found
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// True when a read describes the page it was scheduled for.
    ///
    /// **This is what keeps a tab tap from landing on the wrong grid.**
    /// `readCatalogue` reads whichever DOM is on screen, and during a navigation
    /// that is still the *previous* page — `webView.url` flips at the start of
    /// the navigation while the old document stays rendered a moment longer. A
    /// read that lands in that gap is a perfectly usable grid of the wrong
    /// section, and because it was usable it was kept and never re-read: tapping
    /// 전체 방송 selected that tab and left 인기 클립 underneath it.
    ///
    /// The reader already reports its own `location.pathname`, so the answer was
    /// in the payload the whole time; nothing here has to be inferred from
    /// timing.
    ///
    /// Tolerant in one direction only. `/category` redirects to `/category/ALL`,
    /// so a read one or more segments *deeper* than the request is the same page
    /// after its redirect. A shallower or divergent read is refused, and home —
    /// which has no segments at all, and would otherwise prefix-match every page
    /// on the site — only ever answers for itself.
    static func read(_ readPath: String, answers requestedPath: String) -> Bool {
        let read = pathSegments(readPath)
        let wanted = pathSegments(requestedPath)
        if read == wanted { return true }
        guard wanted.isEmpty == false, read.count > wanted.count else { return false }
        return Array(read.prefix(wanted.count)) == wanted
    }

    private static func pathSegments(_ path: String) -> [String] {
        path.lowercased().split(separator: "/").map(String.init)
    }

    func readCatalogue() async -> ChzzkCatalogReader.Catalogue? {
        guard let webView = webViewStorage else { return nil }
        // `callAsyncJavaScript` with the source as a function body, which is how
        // both other readers in this repo are invoked — and, more to the point,
        // exactly how this source was verified against the live page.
        // `evaluateJavaScript` on the same source came back `Optional(())`: the
        // completion value of the IIFE never reached Swift, so every read
        // returned nil and the native grid silently never appeared.
        let result = try? await webView.callAsyncJavaScript(
            "return \(ChzzkCatalogReader.source)",
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let json = result as? String else {
            catalogLog("returned \(String(describing: result)), not a String")
            return nil
        }
        guard let catalogue = ChzzkCatalogReader.decode(json: json) else {
            catalogLog("could not decode \(json.count) bytes")
            return nil
        }
        catalogLog("read \(catalogue.sections.count) sections, \(catalogue.tileCount) tiles from \(catalogue.path)")
        return catalogue
    }

    /// The empty early reads this prints are not a fault — the page is a
    /// client-rendered SPA and its grid arrives well after the document does.
    /// Seeing them is how the polling above was tuned.
    private func catalogLog(_ message: String) {
#if DEBUG
        print("[apChzzk] \(message)")
#endif
    }

    // MARK: - More of the grid

    /// True while the page is being asked for another screenful.
    private(set) var isLoadingMoreCatalogue = false

    /// False once the page has stopped producing anything new, so the grid
    /// stops asking and stops drawing a spinner it will never satisfy.
    ///
    /// `/lives` sets this on the first attempt — measured, that page renders its
    /// whole board at once and scrolling yields nothing. `/clips` was still
    /// producing new tiles 610 in and 56 seconds later, which is why this is
    /// driven by the viewer reaching the end rather than by a sweep with a time
    /// budget: a budget there would just be a different arbitrary cap.
    private(set) var hasMoreCatalogue = true

    /// Two, not one. A single empty read is a fetch that has not landed yet.
    @ObservationIgnored private var dryLoadMoreRounds = 0
    private static let dryRoundsBeforeGivingUp = 2

    /// Asks the page for the next screenful and folds what arrives into the
    /// catalogue the grid is drawing.
    func loadMoreCatalogue() async {
        guard isNativeGridEnabled, isLoadingMoreCatalogue == false, hasMoreCatalogue,
              isWatching == false,
              let webView = webViewStorage,
              let current = catalogue else {
            return
        }
        // The page the grid belongs to has to still be the page that is loaded,
        // or this would scroll one route and append its tiles to another's.
        let path = webView.url?.path ?? ""
        guard Self.isBrowsablePath(path), Self.read(current.path, answers: path) else { return }

        isLoadingMoreCatalogue = true
        defer { isLoadingMoreCatalogue = false }

        _ = try? await webView.callAsyncJavaScript(
            ChzzkCatalogReader.loadMoreSource, arguments: [:], in: nil, contentWorld: .defaultClient
        )

        guard let read = await readCatalogue(), read.isUsable,
              Self.read(read.path, answers: path) else {
            return
        }
        // Re-read rather than reusing `current`: the await above is long enough
        // for a route change to have replaced it.
        guard let existing = catalogue, Self.read(existing.path, answers: path) else { return }

        let merged = existing.merging(read)
        let gained = merged.tileCount - existing.tileCount
        if gained > 0 {
            catalogue = merged
            dryLoadMoreRounds = 0
        } else {
            dryLoadMoreRounds += 1
            if dryLoadMoreRounds >= Self.dryRoundsBeforeGivingUp {
                hasMoreCatalogue = false
            }
        }
        catalogLog("load more on \(path): +\(gained), now \(merged.tileCount)")
    }

    func refreshCatalogue() async {
        guard let path = webViewStorage?.url?.path else { return }
        catalogueReadPath = path
        catalogue = nil
        didAttemptCatalogue = false
        await readCatalogueUntilItArrives(path: path)
    }

    /// Opens a tile. Everything the reader produces is a site-relative path it
    /// read out of an `href`, so this resolves against the content host and
    /// re-checks it rather than trusting the string.
    func open(_ tile: ChzzkCatalogReader.Tile) {
        guard let url = URL(string: tile.href, relativeTo: ChzzkURLPolicy.homeURL)?.absoluteURL,
              ChzzkURLPolicy.allowsInApp(url) else {
            return
        }
        load(url)
    }

    /// Rebuilds the injection list — `WKUserContentController` can only remove
    /// every script at once, never an individual one.
    func setPageTreatmentsEnabled(_ enabled: Bool) {
        guard enabled != isPageTreatmentsEnabled else { return }
        isPageTreatmentsEnabled = enabled
        defaults.set(enabled, forKey: ChzzkPageTreatments.defaultsKey)

        guard let controller = webViewStorage?.configuration.userContentController else { return }
        controller.removeAllUserScripts()
        if enabled {
            controller.addUserScript(ChzzkPageTreatments.userScript)
        }
        // Neither bridge is part of the kill switch — they draw the app's own
        // chat and transport — but both go down with every other script when
        // the list is rebuilt, so both have to be put back.
        controller.addUserScript(ChzzkChat.userScript)
        controller.addUserScript(ChzzkPlayer.userScript)
        controller.addUserScript(ChzzkPlayer.surfaceTapUserScript)
        // Takes effect on the next load; the live page keeps whatever it has.
        webViewStorage?.reload()
    }

    /// True while a stream, VOD or clip is open — which is what hides the app's
    /// chrome.
    var isWatching: Bool {
        guard let currentURL else { return false }
        return ChzzkURLPolicy.isPlaybackURL(currentURL)
    }

    /// True during the detour through Naver's account host. The app shows that
    /// page exactly as Naver rendered it: it handles no credentials, and
    /// visionOS Password AutoFill can only offer a saved naver.com password to
    /// naver.com's own form.
    var isSigningIn: Bool {
        guard let currentURL else { return false }
        return ChzzkURLPolicy.isSignInURL(currentURL)
    }

    var isShowingLaunchSurface: Bool {
        hasCommittedContent == false && navigationFailure == nil
    }

    /// Creates the single long-lived web view at SwiftUI's UIKit creation
    /// boundary, for the same reason `NetflixWebSession` does: constructing
    /// UIKit gesture recognizers during an app value's own initialization is
    /// not safe.
    func obtainWebViewForRepresentable() -> WKWebView {
        if let webViewStorage {
            return webViewStorage
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        // A live stream is the page's whole purpose and it starts itself; the
        // platform default would leave a still frame behind a play button.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        // visionOS 26 gaze scrolling — web views must opt in. No-op unless the
        // viewer has enabled Look to Scroll in system Settings.
        configuration.preferences.isLookToScrollEnabled = true
        configuration.limitsNavigationsToAppBoundDomains = false

        // `.defaultClient`, matching `ChzzkChat.userScript` — the handler and
        // the script that posts to it have to be in the same world, and this is
        // the world every injection in this repo uses.
        configuration.userContentController.add(
            chatBridge,
            contentWorld: .defaultClient,
            name: ChzzkChat.channel
        )
        configuration.userContentController.add(
            playerBridge,
            contentWorld: .defaultClient,
            name: ChzzkPlayer.channel
        )
        configuration.userContentController.add(
            surfaceTapBridge,
            contentWorld: .defaultClient,
            name: ChzzkPlayer.surfaceChannel
        )
        if isPageTreatmentsEnabled {
            configuration.userContentController.addUserScript(ChzzkPageTreatments.userScript)
        }
        configuration.userContentController.addUserScript(ChzzkChat.userScript)
        configuration.userContentController.addUserScript(ChzzkPlayer.userScript)
        configuration.userContentController.addUserScript(ChzzkPlayer.surfaceTapUserScript)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
#if targetEnvironment(simulator)
        webView.scrollView.delaysContentTouches = false
#endif
        webView.allowsBackForwardNavigationGestures = false
        // A held pinch on a stream thumbnail would otherwise pop Safari's link
        // preview platter — the loudest browser tell there is.
        webView.allowsLinkPreview = false
        webView.scrollView.lookToScrollAxes = [.horizontal, .vertical]
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.alwaysBounceHorizontal = false

#if DEBUG
        webView.isInspectable = true
#endif

        webViewStorage = webView
        observeWebViewState(of: webView)
        didRequestStart = true
        startIfReady()
        return webView
    }

    func start() {
        didRequestStart = true
        startIfReady()
    }

    private func startIfReady() {
        guard didRequestStart, didStart == false, webViewStorage != nil else { return }

        let restoredURL = defaults.string(forKey: DefaultsKey.lastURL)
            .flatMap(URL.init(string:))
            .flatMap(ChzzkURLPolicy.restorationURL)
        let target = pendingURL ?? restoredURL ?? ChzzkURLPolicy.homeURL
        pendingURL = nil
        load(target)
    }

    func goHome() {
        load(ChzzkURLPolicy.homeURL)
    }

    func go(to destination: ChzzkDestination) {
        navigate(to: destination.url)
    }

    /// Search only navigates once there is something to search for: the bare
    /// results page has nothing to show.
    func search(for query: String) {
        guard let url = ChzzkURLPolicy.searchURL(for: query) else { return }
        load(url)
    }

    var searchQuery: String? {
        ChzzkURLPolicy.searchQuery(in: currentURL)
    }

    /// Reuses session history when the target section is already in it, the way
    /// the Netflix surface does: WebKit's page cache restores DOM and scroll
    /// position instantly, which reads like a native tab switch. A miss falls
    /// back to a normal load.
    ///
    /// Unlike the Netflix path there is no client-side-router fallback here.
    /// That one drives Netflix's own hidden header nav through an injected
    /// script; the equivalent for this site has not been measured, and a script
    /// that presses the wrong thing is worse than a reload.
    private func navigate(to url: URL) {
        guard let webView = webViewStorage, navigationFailure == nil else {
            load(url)
            return
        }

        // Matched on the exact path, not on "same section". `.category` also
        // matches `/category/GAME/League_of_Legends/lives`, so a section-level
        // match would send a tap on 카테고리 to whichever category detail
        // happened to be in history rather than to the index. Filtered pages
        // (`/lives?tags=lol`) are excluded for the same reason.
        let wanted = normalizedPath(of: url)
        let list = webView.backForwardList
        let candidates = Array(list.backList.reversed()) + list.forwardList
        if let item = candidates.first(where: { candidate in
            normalizedPath(of: candidate.url) == wanted && candidate.url.query == nil
        }), webView.go(to: item) != nil {
            didStart = true
            return
        }

        load(url)
    }

    private func normalizedPath(of url: URL) -> String {
        url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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
            load(ChzzkURLPolicy.homeURL)
        } else {
            webView.reload()
        }
    }

    func handleDeepLink(_ url: URL) {
        guard let target = ChzzkURLPolicy.chzzkURL(from: url) else { return }
        // On a cold launch the deep link can arrive before the web view
        // exists; buffer it so startIfReady honors it instead of the restored
        // page.
        if webViewStorage == nil {
            pendingURL = target
            didRequestStart = true
        } else {
            load(target)
        }
    }

    /// Clears the cookies that keep the viewer signed in, which for Chzzk are
    /// Naver's (`NID_AUT` / `NID_SES`) rather than the content host's — so the
    /// filter has to take both names or a "sign out" would leave the session
    /// intact.
    func resetSession() async {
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
        let owned = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("chzzk") || name.contains("naver")
        }
        await dataStore.removeData(ofTypes: dataTypes, for: owned)

        defaults.removeObject(forKey: DefaultsKey.lastURL)
        hasCommittedContent = false
        navigationFailure = nil
        load(ChzzkURLPolicy.homeURL)
    }

    func pauseMediaForBackground() async {
        guard let webViewStorage else { return }
        await webViewStorage.pauseAllMediaPlayback()
    }

    func takeExternalURL() -> URL? {
        defer { externalURL = nil }
        return externalURL
    }

    private func load(_ url: URL) {
        guard let webView = webViewStorage else { return }
        didStart = true
        navigationFailure = nil
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 60))
    }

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
        scheduleCatalogueReadIfNeeded()
        // Chat belongs to one stream, so it is keyed to that stream's path
        // rather than to "am I watching". Clearing only on leaving playback
        // would carry one room's conversation straight into the next stream,
        // since going stream-to-stream never leaves playback at all.
        let playingPath = isWatching ? currentURL?.path : nil
        if playingPath != chatStreamPath {
            chatStreamPath = playingPath
            clearChat()
            playerOptions = ChzzkPlayerSettings.Options()
            playbackRate = 1
            chatComposer = ChzzkChat.Composer()
            follow = ChzzkChannel.Follow()
            didRefuseSystemPlayer = false
            // A stream opens with the transport up and standing down on its own,
            // rather than with the viewer having to discover that the picture is
            // pressable.
            if playingPath != nil { revealTransport() }
            if playingPath != nil {
                // After the player has had time to build its menu; before that
                // the panes are empty and the read comes back with nothing.
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    await refreshPlayerOptions()
                    await refreshChatComposer()
                    await refreshFollow()
                }
            }
            // Leaving playback puts the dark room away too, but that has to
            // happen in the view: dismissing an immersive space is an
            // environment action and there is none in here.
#if DEBUG
            if playingPath != nil { Task { await probeChatInstall() } }
#endif
        }
    }

#if DEBUG
    /// Asks the page what the chat bridge actually sees. Exists because the
    /// bridge fails open: when it posts nothing, a stream with no chat and a
    /// script that never attached look identical from Swift.
    private func probeChatInstall() async {
        try? await Task.sleep(for: .seconds(6))
        guard let webView = webViewStorage else { return }
        let probe = """
        var bar = document.querySelector('.pzp-pc__bottom');
        var video = document.querySelector('\(ChzzkPlayer.videoSelector)');
        return JSON.stringify({
          installed: !!window.__apChzzkChat,
          handler: !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(ChzzkChat.channel)),
          panel: !!document.getElementById('aside-chatting'),
          rows: document.querySelectorAll('#aside-chatting button[aria-haspopup="true"]').length,
          route: document.documentElement.getAttribute('data-ap-route'),
          treatmentsRan: !!window.__apChzzkTreatmentsRan,
          treatmentsError: window.__apChzzkTreatmentsError || null,
          styleInjected: !!document.getElementById('__apChzzkTreatments'),
          styleLength: (document.getElementById('__apChzzkTreatments') || {}).textContent
            ? document.getElementById('__apChzzkTreatments').textContent.length : 0,
          path: location.pathname,
          // The site's own control bar renders only on real pointer activity,
          // which no script can fake — so its computed style is the only honest
          // way to tell whether the rule that hides it actually landed.
          controlBar: bar ? getComputedStyle(bar).display : 'absent',
          videoSize: video ? [video.videoWidth, video.videoHeight] : null
        })
        """
        let result = try? await webView.callAsyncJavaScript(
            probe, arguments: [:], in: nil, contentWorld: .defaultClient
        )
        catalogLog("chat probe: \(result as? String ?? "nil")")
    }
#endif

    private func persistCurrentURLIfSafe() {
        guard let url = ChzzkURLPolicy.restorationURL(from: currentURL) else { return }
        let value = url.absoluteString
        guard value != defaults.string(forKey: DefaultsKey.lastURL) else { return }
        defaults.set(value, forKey: DefaultsKey.lastURL)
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
        // Routine, not worth a full-screen overlay.
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 {
            return
        }

        navigationFailure = NavigationFailure(
            title: String(localized: "치지직을 불러오지 못했습니다"),
            message: error.localizedDescription,
            canRetry: true
        )
    }
}

extension ChzzkWebSession: WKNavigationDelegate {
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

        // No Simulator playback block here, deliberately. The Netflix session
        // refuses `/watch` on the Simulator because protected playback provably
        // cannot work there. Whether a Chzzk stream plays on the Simulator has
        // not been tested, and blocking it on a guess would hide the one place
        // it could be tested from.
        if ChzzkURLPolicy.allowsInApp(url), navigationAction.shouldPerformDownload == false {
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
            // A crash before the first commit leaves url nil, making reload()
            // a no-op that would strand the launch surface.
            if webView.url == nil {
                load(ChzzkURLPolicy.homeURL)
            } else {
                webView.reload()
            }
        } else {
            navigationFailure = NavigationFailure(
                title: String(localized: "치지직을 다시 불러와야 합니다"),
                message: String(localized: "웹 콘텐츠 프로세스가 반복해서 중단되었습니다. 다시 불러오면 복구됩니다."),
                canRetry: true
            )
        }
    }
}

extension ChzzkWebSession: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
            return nil
        }

        // window.open("about:blank") would replace the live page with an empty
        // one; popups only follow into this web view for real pages.
        if url.absoluteString == "about:blank" {
            return nil
        }

        if ChzzkURLPolicy.allowsInApp(url) {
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
