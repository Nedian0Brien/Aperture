import Spatial
import SwiftUI

/// The Chzzk surface: the site in the window, under the system tab bar.
///
/// The tab bar is real — its six sections were read off the live nav rather than
/// guessed. What is still the site's own is everything *inside* a section: there
/// is no native grid yet. That is the next piece, and the card DOM it needs has
/// been measured; see `HANDOFF.md`.
///
/// The app contributes the tab bar, search, history, and the launch and failure
/// surfaces that keep a blank page from reading as a crash.
struct ChzzkExperienceView: View {
    @Environment(ChzzkWebSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = ChzzkTab.destination(.home)
    @State private var searchText = ""

    /// The width the viewer last chose for themselves, so a stream can change
    /// the window's *shape* without also changing its size. Sampled only off a
    /// stream, or the first reshape would become the base for the next one and
    /// the window would walk across the room.
    @State private var browseWidth: CGFloat = 1440

    /// What the window should be while a stream is up: the viewer's own width at
    /// the picture's aspect. Nil the rest of the time, which leaves the window
    /// free.
    /// **The window keeps the width the viewer gave it.** An earlier theatre
    /// mode widened it to 2200pt, which made a resize the one visible effect of
    /// a button that was supposed to be about the room. The Netflix surface
    /// never resized for its own theatre either; a window on this platform is
    /// the viewer's to size, and the corner handle already does it.
    private var idealSize: CGSize? {
        guard let aspect = session.videoAspectRatio, aspect > 0 else { return nil }
        return CGSize(width: browseWidth, height: browseWidth / aspect)
    }

    /// Writes selection through a binding so a tap always navigates, including
    /// a re-tap of the highlighted tab after the page has wandered somewhere no
    /// tab represents (a channel, a stream).
    private var tabSelection: Binding<ChzzkTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                selectedTab = tab
                switch tab {
                case .destination(let destination):
                    session.go(to: destination)
                case .search:
                    // The results page needs a query; the field drives it.
                    break
                }
            }
        )
    }

    var body: some View {
        TabView(selection: tabSelection) {
            ForEach(ChzzkDestination.allCases) { destination in
                Tab(destination.title, systemImage: destination.systemImage, value: ChzzkTab.destination(destination)) {
                    surface(isActive: selectedTab == .destination(destination))
                }
            }

            Tab("검색", systemImage: "magnifyingglass", value: ChzzkTab.search, role: .search) {
                surface(isActive: selectedTab == .search)
            }
        }
        // Hidden during playback, the way the Netflix tab bar is: the picture
        // gets the window to itself. The history bar below stays up, so there
        // is still something of the app's to press.
        .toolbarVisibility(session.isWatching ? .hidden : .automatic, for: .tabBar)
        .frame(idealWidth: idealSize?.width, idealHeight: idealSize?.height)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            guard session.isWatching == false, width > 100 else { return }
            browseWidth = width
        }
        // Placed here, ahead of the ornaments, because that is where the
        // Netflix surface puts it and that surface's dimming is the one known
        // to work on a device.
        .preferredSurroundingsEffect(
            session.isWatching && session.isDimmingSurroundings ? .dark : nil
        )
        .searchable(text: $searchText, prompt: "채널, 라이브, 동영상 검색")
        .onSubmit(of: .search) {
            session.search(for: searchText)
            selectedTab = .search
        }
        // **Stays up during playback, unlike the tab bar.** The Netflix surface
        // can hide its chrome because a transport ornament takes its place;
        // there is no native transport here, so hiding everything would leave a
        // viewer inside a stream with nothing of the app's left and no way back.
        .ornament(
            visibility: .visible,
            attachmentAnchor: .scene(.bottom),
            contentAlignment: .center
        ) {
            // The transport replaces the history bar while a stream is up
            // rather than joining it: two bars stacked at the same edge is
            // furniture, and everything the history bar offers during playback
            // is reachable from the transport's own leave button.
            if session.isWatching {
                NativeChzzkTransportView(
                    player: session.player,
                    togglePlayPause: revealing { session.togglePlayPause() },
                    seek: revealing { session.seek(to: $0) },
                    nudge: revealing { session.nudge(by: $0) },
                    setVolume: revealing { session.setVolume($0) },
                    toggleMute: revealing { session.setMuted(session.player.isMuted == false) },
                    leave: { session.goBack() },
                    options: session.playerOptions,
                    rate: session.playbackRate,
                    selectQuality: revealing { session.selectQuality($0) },
                    selectSubtitle: revealing { session.selectSubtitle($0) },
                    setRate: revealing { session.setPlaybackRate($0) },
                    isDimming: session.isDimmingSurroundings,
                    toggleDimming: revealing {
                        session.setDimmingSurroundings(session.isDimmingSurroundings == false)
                    },
                    enterFocusMode: { session.dockIntoEnvironment() },
                    didRefuseFocusMode: session.didRefuseSystemPlayer,
                    follow: session.follow,
                    toggleFollow: revealing { session.toggleFollow() }
                )
                // The motion, not the ornament. `visibility` is not animatable
                // and nothing reaches it; the content is the one thing that
                // does. Shared with the Netflix surface, which worked this out.
                .transportChrome(shown: session.isTransportVisible)
            } else {
                navigationBar
            }
        }
        // Chat as its own surface off the trailing edge, standing apart from the
        // picture rather than framed into it. `.leading` alignment puts the
        // content's leading edge on the window's trailing edge; the padding
        // before the panel is what opens the gap, and it is padding rather than
        // an offset because an ornament clips to its own backing region and
        // anything pushed outside with `offset(x:)` is cut off there.
        .ornament(
            visibility: session.isWatching && session.isChatDetached == false ? .visible : .hidden,
            attachmentAnchor: .scene(.trailing),
            contentAlignment: .leading
        ) {
            NativeChzzkChatView(
                messages: session.chatMessages,
                toggleDetached: { session.setChatDetached(true) },
                composer: session.chatComposer,
                sendMessage: { session.sendChat($0) }
            )
            .frame(height: 620)
            // Turned a little toward the viewer, the way a second display on a
            // desk is angled rather than left parallel to the first.
            //
            // **`Rotation3D`, not the `Angle`-and-axis overload.** That one is
            // the 2D projection SwiftUI has always had: it fakes depth by
            // skewing pixels in the plane, and on this platform the panel is a
            // real object in the room — a glass surface skewed in its own plane
            // reads as no rotation at all, which is exactly how it looked. This
            // overload turns the surface itself.
            //
            // **The outer edge comes toward the viewer, not away.** The panel
            // hangs to the right of the window and the viewer sits in front of
            // the window, so the way to point it at them is the way the outer
            // screen of a curved three-monitor desk is turned: its far side
            // pulled *in*. Rotating the other way — far side receding — turns
            // the panel further from the viewer, which is what it did at first.
            //
            // Negative about +y is that direction. The anchor is the leading
            // edge, the one nearest the window, so the gap beside the picture
            // stays put while the outer side swings round.
            .rotation3DEffect(
                Rotation3D(angle: .degrees(-14), axis: .y),
                anchor: .leading
            )
            .padding(.leading, 32)
            // Depth is the one axis an ornament does not clip on, so a little
            // of it separates the two surfaces without costing any width.
            .offset(z: 16)
        }
        .task { session.start() }
        // The detached window is opened and closed from here because this view
        // is the one that knows whether a stream is on.
        .onChange(of: session.isChatDetached) { _, detached in
            syncDetachedChatWindow(detached: detached, watching: session.isWatching)
        }
        .onChange(of: session.isWatching) { _, watching in
            syncDetachedChatWindow(detached: session.isChatDetached, watching: watching)
        }
        .onDisappear {
            // Switching to another service leaves this view; the chat window
            // should not outlive the surface it belongs to.
            dismissWindow(id: ApertureApp.chzzkChatWindowID)
        }
        .onChange(of: session.currentURL) { _, url in
            // Follow the page when a tab represents it; on detours (a channel,
            // a stream) the nearest tab stays selected and hosting.
            if let tab = ChzzkTab(matching: url) {
                selectedTab = tab
            }
            searchText = session.searchQuery ?? searchText
        }
        .onChange(of: session.externalURL) { _, url in
            guard url != nil, let outgoing = session.takeExternalURL() else { return }
            openURL(outgoing)
        }
        .onChange(of: scenePhase) { _, phase in
            // Only a real background: on visionOS a scene turns .inactive
            // whenever another app's window takes focus, and pausing there
            // would break side-by-side viewing.
            guard phase == .background else { return }
            Task { await session.pauseMediaForBackground() }
        }
    }

    /// Wraps a transport control so pressing it keeps the bar up.
    ///
    /// Without this the bar would stand down four seconds after it appeared no
    /// matter what the viewer was doing — press play at 3.9 seconds and watch
    /// the transport leave. The Netflix surface calls `revealTransport()` inside
    /// each of its buttons; these controls take their actions by injection, so
    /// the wrapping happens here instead. Two overloads cover every shape the
    /// transport uses.
    private func revealing(_ action: @escaping () -> Void) -> () -> Void {
        { session.revealTransport(); action() }
    }

    private func revealing<T>(_ action: @escaping (T) -> Void) -> (T) -> Void {
        { value in session.revealTransport(); action(value) }
    }

    /// The detached window exists only while a stream is on and chat has been
    /// pulled off. Leaving playback puts it away and drops the detached mode, so
    /// the next stream opens with chat back beside the picture rather than in
    /// whatever corner it was left in.
    private func syncDetachedChatWindow(detached: Bool, watching: Bool) {
        if detached, watching {
            openWindow(id: ApertureApp.chzzkChatWindowID)
        } else {
            dismissWindow(id: ApertureApp.chzzkChatWindowID)
            if watching == false, detached {
                session.setChatDetached(false)
            }
        }
    }

    /// True when the app is drawing the grid itself and the page underneath
    /// should not show through.
    private var isShowingNativeGrid: Bool {
        guard let catalogue = session.catalogue else { return false }
        return session.isNativeGridEnabled && catalogue.isUsable && session.isWatching == false
    }

    /// True while a browsable route is loading or being read, before its grid
    /// exists.
    ///
    /// **This is what keeps Chzzk's own UI off screen during a tab switch.**
    /// Moving between sections loads a new page and clears the catalogue, and
    /// for the second or two until the next read lands there is nothing native
    /// to draw — so the site's own grid came through, which is exactly the tell
    /// this app exists to remove. Covering it is the same rule the Netflix
    /// surface follows: on a route the app draws, the page is never revealed.
    /// Held only until the read gives up. Without that last clause a route the
    /// reader can never answer — a redirect nobody measured, a page shape that
    /// changed — would sit under this cover forever rather than falling back to
    /// the page, which is the failure mode this surface is supposed to avoid.
    private var isWaitingForGrid: Bool {
        session.isNativeGridEnabled
            && session.isWatching == false
            && session.isOnBrowsableRoute
            && isShowingNativeGrid == false
            && session.didAttemptCatalogue == false
    }

    /// Everything that should stand between the viewer and the web view.
    private var coversWebView: Bool {
        session.isShowingLaunchSurface || isShowingNativeGrid || isWaitingForGrid
    }

    /// One web view, re-parented into whichever tab is selected.
    ///
    /// While a stream is up the web view shares the window with the native chat
    /// panel: the page's own chat is hidden by `ChzzkPageTreatments`, so the
    /// video has the full width of what is left rather than being squeezed
    /// beside a panel the app is already drawing.
    private func surface(isActive: Bool) -> some View {
        ZStack {
            PersistentWebView(session: session, isActive: isActive)
                .opacity(coversWebView ? 0 : 1)
                .accessibilityHidden(coversWebView)

            if isShowingNativeGrid, let catalogue = session.catalogue {
                NativeChzzkGridView(
                    catalogue: catalogue,
                    open: { session.open($0) },
                    loadMore: { Task { await session.loadMoreCatalogue() } },
                    isLoadingMore: session.isLoadingMoreCatalogue,
                    hasMore: session.hasMoreCatalogue
                )
            }

            if session.isShowingLaunchSurface || isWaitingForGrid {
                ChzzkLaunchView(progress: session.estimatedProgress)
            }

            if let failure = session.navigationFailure {
                ChzzkFailureView(
                    failure: failure,
                    retry: { session.reload() },
                    returnHome: { session.goHome() }
                )
            }
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 16) {
            Button("뒤로", systemImage: "chevron.backward") { session.goBack() }
                .disabled(session.canGoBack == false)

            Button("앞으로", systemImage: "chevron.forward") { session.goForward() }
                .disabled(session.canGoForward == false)

            Button("홈", systemImage: "house") { session.goHome() }

            Button("새로 고침", systemImage: "arrow.clockwise") { session.reload() }

            if session.isSigningIn {
                // Naver's form is the one page here the app deliberately does
                // not dress up: it is where a saved naver.com password gets
                // offered, and it has to look like what it is.
                Label("네이버 로그인", systemImage: "lock")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassBackgroundEffect()
    }
}

private struct ChzzkLaunchView: View {
    let progress: Double

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [ChzzkDesignTokens.accent.opacity(0.18), .clear],
                center: .center,
                startRadius: 0,
                endRadius: 460
            )
            VStack(spacing: 24) {
                ChzzkWordmarkView()

                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(ChzzkDesignTokens.accent)
                    .animation(.linear(duration: 0.25), value: progress)
                    .frame(width: 210)
                    .accessibilityLabel("치지직 불러오는 중")
            }
        }
    }
}

private struct ChzzkFailureView: View {
    let failure: ChzzkWebSession.NavigationFailure
    let retry: () -> Void
    let returnHome: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(failure.title, systemImage: "wifi.exclamationmark")
        } description: {
            Text(failure.message)
        } actions: {
            HStack {
                if failure.canRetry {
                    Button("다시 시도", action: retry)
                        .buttonStyle(.borderedProminent)
                        .tint(ChzzkDesignTokens.accent)
                }
                Button("홈", action: returnHome)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}

/// The service's own wordmark.
///
/// **Loaded from the asset the site serves, not redrawn.** The letterforms are
/// a custom cut of Hangul — sheared verticals, a clipped ㅈ — and nothing in the
/// system font stack is close. Setting `치지직` in a rounded heavy face, which is
/// what stood here before, was a placeholder that read as a different mark
/// entirely. Approximating someone's logotype by eye is guessing; see
/// `AGENTS.md`.
///
/// Fails open to that same text: an unreachable CDN leaves the launch surface
/// naming the service rather than blank.
private struct ChzzkWordmarkView: View {
    @Environment(\.colorScheme) private var colorScheme

    /// Measured 2026-08-03 off the live header: `<a href="/">` carries this
    /// image at 85×27 with `<span class="blind">치지직</span>` beside it, and the
    /// asset itself is 170×54 — a plain @2x wordmark on transparency.
    ///
    /// Two variants, named for the ink rather than for the theme: `light` is
    /// white (measured `#FFFFFF`) and `dark` is near-black (`#00000B`). So the
    /// light one belongs on a dark background, which is the opposite of how the
    /// names read.
    ///
    /// Chosen by `colorScheme`, which on this platform means the white one
    /// almost always. Glass takes its brightness from the room rather than from
    /// the scheme, so this is a judgement rather than a measurement — but it is
    /// the same one `NativeChzzkChatView` already makes when it lightens dark
    /// author colours toward white, and photographed on the launch surface the
    /// white mark holds against the glass.
    ///
    /// It is a 250-frame GIF, and every frame carries the finished wordmark —
    /// the animation is a slow jitter, not a build-up. That is why one decoded
    /// frame is enough, and why `AsyncImage`, which takes the first, is not
    /// showing half a logo.
    private var url: URL? {
        URL(string: "https://ssl.pstatic.net/static/nng/glive/gif/"
            + (colorScheme == .dark ? "logo_light" : "logo_dark") + ".gif")
    }

    private static let size = CGSize(width: 200, height: 200 * 54 / 170)

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Text("치지직")
                .font(.system(size: 40, weight: .heavy, design: .rounded))
                .foregroundStyle(ChzzkDesignTokens.accent)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityLabel("치지직")
    }
}

/// Kept beside the surface rather than in `DesignTokens`, which holds the one
/// accent the app had when it wrapped one service. A second accent in there
/// would need a name that says which service it belongs to, and that rename
/// touches every call site in the Netflix views.
enum ChzzkDesignTokens {
    /// The service's own green.
    static let accent = Color(red: 0.0, green: 0.90, blue: 0.55)
}
