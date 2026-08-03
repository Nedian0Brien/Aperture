import SwiftUI

/// The YouTube side of Aperture: YouTube's own routes as tabs, the native feed,
/// and the watching surface.
///
/// The web view lives underneath the whole time and is never shown on a
/// browsing route — same rule as the Netflix experience. It is revealed in two
/// places only: inside `NativeYouTubeWatchView`, where the picture *is* the
/// page, and for the credential flow, where the app must not be the thing
/// holding the form.
struct YouTubeExperienceView: View {
    /// Held by the app rather than by this view, so switching services keeps
    /// the web view — and therefore the feed — alive. It is not created until
    /// this surface is first shown, so an unused YouTube side costs nothing.
    @Environment(YouTubeWebSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var selectedTab = YouTubeTab.destination(.home)
    /// The video whose picture is currently in flight from its tile, and the
    /// still that is flying. Nil except for the length of one opening.
    @State private var flight: Flight?
    /// False while the flying still is at the tile, true once it has been told
    /// to go to the picture. The change is what SwiftUI animates.
    @State private var flightArrived = false

    private struct Flight: Equatable {
        let videoID: String
        let artwork: URL?
    }

    /// Which of the three surfaces is up. What the transition animates on —
    /// keying it on the video id instead would replay the whole swap when a
    /// related tile moves from one video straight to another.
    private enum Surface: Equatable {
        case browsing
        case watching
        case short
    }

    private var surface: Surface {
        if session.short != nil { return .short }
        if session.watching != nil, session.watchPresentation == .full { return .watching }
        return .browsing
    }

    /// Whether something is playing that the viewer has stepped away from. The
    /// grid is fully live; the video is still running in the other pane.
    private var isPlayingInBackground: Bool {
        session.watching != nil && session.watchPresentation == .background
    }

    /// **A video comes toward the viewer; the grid goes back behind it.**
    ///
    /// The depth is the whole idea. On a flat display a cross-fade is all there
    /// is, but here the two surfaces can occupy the same place at different
    /// distances, and moving them along that axis is what says one replaced the
    /// other rather than that the content changed.
    ///
    /// **Real depth, not scale standing in for it.** This was a `.scale`
    /// transition first, which is how you fake distance on a flat screen — and
    /// it read as the picture sliding in diagonally from the lower left. That
    /// is what a centre-anchored scale looks like for anything that is not at
    /// the centre: the video panel sits in the upper left of the layout, so
    /// growing it about the window's middle walks it up and to the left.
    /// `offset(z:)` moves the surface along the axis it was meant to move
    /// along, and nothing travels sideways at all.
    ///
    /// Asymmetric on purpose: opening comes straight forward, and leaving goes
    /// *down* as well as back — the direction the swipe-to-dismiss gesture
    /// pulls. A surface that flew away upward after being dragged down would be
    /// arguing with the hand that dismissed it.
    private static let arriving = AnyTransition.asymmetric(
        insertion: .modifier(
            active: DepthShift(z: -90, y: 0, opacity: 0),
            identity: DepthShift(z: 0, y: 0, opacity: 1)
        ),
        // **A plain fade going out.**
        //
        // It fell away downward and backward, which was right while leaving a
        // video meant leaving it. It does not any more: pulling the picture
        // down hands it to the corner, and the morph is what carries it there.
        // The two together played as two separate animations of the same
        // gesture — the panel dropping while the picture flew to the corner.
        removal: .opacity
    )

    /// Somewhere along the depth axis, and optionally down.
    ///
    /// `AnyTransition` has no z-offset of its own, so the two ends are
    /// described as a modifier and interpolated between.
    private struct DepthShift: ViewModifier {
        let z: CGFloat
        let y: CGFloat
        let opacity: Double

        func body(content: Content) -> some View {
            content
                .offset(y: y)
                .offset(z: z)
                .opacity(opacity)
        }
    }

    /// Springy rather than timed, so it settles the way the platform's own
    /// presentations do — and plain when the viewer has asked for less motion,
    /// which on this platform is a comfort setting rather than a preference.
    private var motion: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// Writes selection through a binding so a tap always navigates, including
    /// a re-tap of the highlighted tab after the page has wandered somewhere no
    /// tab represents — a channel, a video.
    ///
    /// The same shape `NetflixExperienceView` and `ChzzkExperienceView` use.
    /// This surface was built on a `NavigationSplitView` with a `List` sidebar
    /// instead, which draws an iPad sidebar *inside* the window rather than
    /// visionOS's own tab ornament beside it.
    private var tabSelection: Binding<YouTubeTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                selectedTab = tab
                switch tab {
                case .destination(let destination):
                    session.select(destination)
                case .search:
                    // The results page needs a query; the field drives it.
                    break
                }
            }
        )
    }

    var body: some View {
        browsing
            // The window's own back, drawn here rather than in `RootView`.
            // On an ancestor it changed at the moment the surface swapped, and
            // a modifier changing on an ancestor mid-transition is a good way
            // to have no transition.
            .glassBackgroundEffect()
            // **The grid recedes; it is not removed.**
            //
            // Swapping it out was why there was no transition at all. `browsing`
            // is a `TabView`, and a `TabView` on this platform owns a
            // scene-level tab ornament — taking it out of the hierarchy tears
            // that ornament down, which is not an animatable change, so the
            // whole swap happened in one frame however it was wrapped.
            //
            // `NetflixExperienceView` and `ChzzkExperienceView` never did this:
            // both keep their `TabView` mounted for the whole viewing and hide
            // only the bar. This is the same shape, arrived at the hard way.
            //
            // Backwards along the depth axis rather than scaled up. Scaling it
            // moved the grid diagonally — everything away from the window's
            // centre travels outward — which read as the layout sliding rather
            // than as the grid stepping back behind the picture.
            .offset(z: surface == .browsing ? 0 : -70)
            .opacity(surface == .browsing ? 1 : 0)
            .allowsHitTesting(surface == .browsing)
            // The bar comes down for a viewing; the TabView underneath stays.
            .toolbarVisibility(surface == .browsing ? .automatic : .hidden, for: .tabBar)
            .overlay {
                playbackSurface
            }
            // What is playing, while the viewer looks at something else. Its
            // own ornament rather than something drawn in the window: it
            // belongs to the app rather than to the grid, and it should sit on
            // the window's edge the way a transport does.
            .ornament(
                visibility: isPlayingInBackground ? .visible : .hidden,
                attachmentAnchor: .scene(.bottom),
                contentAlignment: .center
            ) {
                YouTubeNowPlayingBar(session: session)
                    .offset(z: 24)
            }
            // Keyed on which surface is up rather than on a bare `.animation()`,
            // which would also animate every scroll and menu change underneath.
            .animation(motion, value: surface)
            // **The flight, drawn above everything and laid out by nobody.**
            //
            // See `YouTubeHero` for why this is not `matchedGeometryEffect`:
            // that one is a layout modifier, and using it here re-laid out the
            // whole grid on every frame of the animation.
            .overlayPreferenceValue(YouTubeHeroAnchors.self) { anchors in
                GeometryReader { proxy in
                    if let flight, let rect = flightRect(flight, anchors, proxy) {
                        YouTubeHeroImage(
                            url: flight.artwork,
                            cornerRadius: flightArrived ? 28 : 14
                        )
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    }
                }
                .allowsHitTesting(false)
            }
            .onChange(of: session.watching?.videoID) { previous, current in
                startFlightIfNeeded(from: previous, to: current)
            }
            .task {
                // Builds the web view and starts the first load. Doing it here
                // rather than lazily means the feed read is already in flight
                // by the time the grid asks for it.
                _ = session.obtainWebViewForRepresentable()
            }
            // Follows the page rather than the last tap: YouTube routes on its
            // own, and a tab left lit on a route the app has since left says
            // the app is somewhere it is not.
            .onChange(of: session.currentURL) { _, url in
                if let tab = YouTubeTab(matching: url) { selectedTab = tab }
            }
            .sheet(isPresented: Binding(
                get: { session.isPresentingSignIn },
                set: { if $0 == false { session.dismissSignIn() } }
            )) {
                YouTubeSignInSheet(session: session)
            }
            .sheet(isPresented: Binding(
                get: { session.externalURL != nil },
                set: { if $0 == false { session.clearExternalURL() } }
            )) {
                externalNotice
            }
    }

    // MARK: - The flight

    /// Where the flying still should be right now.
    ///
    /// The tile until it has been told to go, the picture afterwards. Nil if
    /// the tile it came from is not on screen — a video opened from a deep link
    /// or from the related list has nowhere to fly from, and no flight is
    /// better than one that starts from a guess.
    private func flightRect(
        _ flight: Flight,
        _ anchors: [YouTubeHeroKey: Anchor<CGRect>],
        _ proxy: GeometryProxy
    ) -> CGRect? {
        let tile = anchors[YouTubeHeroKey(role: .tile, videoID: flight.videoID)].map { proxy[$0] }
        let stage = anchors[YouTubeHeroKey(role: .stage, videoID: flight.videoID)].map { proxy[$0] }
        guard let tile else { return nil }
        // Falls back to the tile until the watching surface has laid out and
        // said where it is, which is usually one pass later.
        return flightArrived ? (stage ?? tile) : tile
    }

    /// Starts one when a video opens from the grid, and only then.
    private func startFlightIfNeeded(from previous: String?, to current: String?) {
        guard let current, previous == nil else {
            flight = nil
            flightArrived = false
            return
        }
        flight = Flight(videoID: current, artwork: session.watchArtwork)
        flightArrived = false
        Task {
            // One pass at the tile's frame first, or there is nothing to
            // animate away from.
            await Task.yield()
            withAnimation(motion) { flightArrived = true }
            // Long enough to land. The picture is behind it by then, so this
            // simply stops drawing rather than fading out.
            try? await Task.sleep(for: .milliseconds(520))
            flight = nil
            flightArrived = false
        }
    }

    /// Whatever is playing, over the grid.
    ///
    /// An overlay rather than a branch, so the thing underneath keeps its
    /// place — see the note on `body` for why that turned out to be the whole
    /// difference between a transition and an instant cut.
    /// **Driven by `surface`, not by whether a video exists.**
    ///
    /// This asked `session.watching != nil`, which is still true once the
    /// picture has gone to the corner — so minimising left the whole watching
    /// surface mounted over the grid with the miniplayer on top of it. The grid
    /// never came back because it was never uncovered.
    ///
    /// `surface` already answers this exact question and is what every other
    /// modifier here reads; there was no reason for this one to ask a different
    /// one.
    @ViewBuilder
    private var playbackSurface: some View {
        switch surface {
        case .short:
            // One full-bleed picture, so there are no gaps for the room to
            // show through and it wants a back like any other surface.
            NativeYouTubeShortsView(session: session)
                .glassBackgroundEffect()
                .transition(Self.arriving)
        case .watching:
            NativeYouTubeWatchView(session: session)
                .transition(Self.arriving)
        case .browsing:
            EmptyView()
        }
    }

    // MARK: - Browsing

    private var browsing: some View {
        TabView(selection: tabSelection) {
            ForEach(YouTubeDestination.allCases) { destination in
                Tab(
                    destination.title,
                    systemImage: destination.systemImage,
                    value: YouTubeTab.destination(destination)
                ) {
                    surface(isActive: selectedTab == .destination(destination))
                }
            }

            Tab("검색", systemImage: "magnifyingglass", value: YouTubeTab.search, role: .search) {
                surface(isActive: selectedTab == .search)
            }
        }
        .searchable(text: $searchText, prompt: "YouTube 검색")
        .onSubmit(of: .search) {
            session.search(searchText)
            selectedTab = .search
        }
        // Top-right, where the Netflix account menu is, so the two services put
        // the same control in the same place.
        //
        // Gone for a viewing. The grid it belongs to is still mounted behind
        // the picture now, and an ornament is presented outside the window —
        // so it does not fade out with its host and has to be told.
        .ornament(
            visibility: surface == .browsing ? .visible : .hidden,
            attachmentAnchor: .scene(.topTrailing),
            contentAlignment: .bottom
        ) {
            accountMenu
        }
    }

    /// One surface behind every tab. The web view is a single instance and the
    /// grid is drawn from whatever it last read, so there is nothing per-tab to
    /// keep — the tabs are a way of naming a route, not of holding state.
    ///
    /// **`isActive` is what stops six tabs fighting over one web view.** It was
    /// passed as a constant `true` from every tab and from the watch and Shorts
    /// surfaces at once, so whichever container updated last stole the web view
    /// into itself. On the device that meant the watch surface attached the
    /// picture and an off-screen tab took it straight back: the video was
    /// invisible and `document.visibilityState` went `hidden`, which the feed
    /// reader duly reported. Only the surface actually on screen may claim it.
    private func surface(isActive: Bool) -> some View {
        ZStack {
            // Behind the native grid, never revealed on a browsing route. It has
            // to stay in the hierarchy: YouTube renders nothing into a document
            // it considers hidden, and the feed is read from what it rendered.
            // **Always claimed, even while something is playing.** The picture
            // has a page of its own now, so the grid never has to hand this one
            // over — which is what lets a video keep playing while the viewer
            // browses.
            PersistentYouTubeWebView(session: session, isActive: isActive, pane: .browse)
                .opacity(0.001)
                .allowsHitTesting(false)

            // The playing page, kept in the hierarchy so it goes on playing.
            //
            // **Detached is not the same as hidden.** YouTube renders nothing
            // into a document it considers gone, so a web view taken out of the
            // view tree would take the video with it. It sits behind the grid
            // instead, at a size nobody sees — and being invisible is what
            // makes the relayout free: resizing a `WKWebView` relays its page,
            // which is exactly what could not be hidden when this was a corner
            // miniplayer.
            if isPlayingInBackground {
                PersistentYouTubeWebView(
                    session: session,
                    isActive: isActive,
                    pane: .playback,
                    isInteractive: false
                )
                .frame(width: 480, height: 270)
                .opacity(0.001)
                .allowsHitTesting(false)
            }

            if session.isSignedOut {
                signedOut
            } else {
                NativeYouTubeFeedView(session: session)
            }
        }
    }

    // MARK: - Account

    private var accountMenu: some View {
        Menu {
            // **Sign-in is always here, whatever the app believes about the
            // account.** It used to appear only when the page had confirmed
            // nobody was signed in — and when that detection failed, the menu
            // offered account settings instead, which is a universal link that
            // opens the YouTube app. Three rounds of "I cannot sign in" were
            // that: there was no sign-in control on screen at all.
            Button("Google 계정으로 로그인", systemImage: "person.crop.circle.badge.plus") {
                session.signIn()
            }

            if session.isSignedOut == false {
                Divider()

                // YouTube's own account pages have no native equivalent. They
                // are a universal link, so on a headset with the YouTube app
                // installed this hands the viewer to that app — which is said
                // plainly rather than dressed up as "open in Safari".
                Button("YouTube 앱에서 계정 열기", systemImage: "arrow.up.forward.app") {
                    session.openAccount()
                }
            }
        } label: {
            Image(systemName: session.isSignedOut ? "person.crop.circle" : "person.crop.circle.fill")
                .font(.title3)
                .padding(12)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .contentShape(.hoverEffect, .circle)
        .hoverEffect(.highlight)
        .glassBackgroundEffect(in: .circle)
        .accessibilityLabel(session.isSignedOut ? "로그인" : "계정")
    }

    // MARK: - Signed out

    /// What the feed says when nobody is signed in.
    ///
    /// **This surface exists because its absence was a dead end.** A signed-out
    /// home page reads as a feed with no tiles, so the grid sat on "피드를 읽는
    /// 중" and there was nothing anywhere to press.
    private var signedOut: some View {
        ContentUnavailableView {
            Label("로그인이 필요합니다", systemImage: "person.crop.circle")
        } description: {
            Text("구독, 시청 기록, 나중에 볼 동영상은 로그인한 뒤에 보입니다.")
        } actions: {
            Button("Google 계정으로 로그인") {
                session.signIn()
            }
            .buttonStyle(.borderedProminent)
            .hoverEffect(.highlight)

            // The verdict behind this surface is partly a guess — an empty feed
            // the page could not explain. Someone who is already signed in has
            // to be able to say so, or the only control here asks them to do a
            // thing they have already done.
            Button("다시 시도") {
                session.retryFeed()
            }
            .hoverEffect(.highlight)
        }
    }

    private var externalNotice: some View {
        VStack(spacing: 20) {
            Image(systemName: "safari")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("이 페이지는 Safari에서 엽니다")
                .font(.title3.weight(.semibold))
            Text("계정 설정은 앱이 다루지 않습니다.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let url = session.externalURL {
                Link("Safari에서 열기", destination: url)
                    .buttonStyle(.borderedProminent)
                    .hoverEffect(.highlight)
            }
            Button("취소") { session.clearExternalURL() }
                .hoverEffect(.highlight)
        }
        .padding(40)
    }
}
