import SwiftUI
import WebKit

struct NetflixExperienceView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = NetflixTab.destination(.home)
    @State private var isShowingSettings = false
    @State private var isShowingSignOutConfirmation = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    /// TabView writes selection through this binding so a tap always
    /// navigates — including re-tapping the highlighted tab after the web
    /// view has wandered to a page no tab represents (/account, a genre…).
    /// Selection is never nil: the web view lives inside the selected
    /// tab's content, so an empty selection would leave it unhosted and
    /// the window black.
    private var tabSelection: Binding<NetflixTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                selectedTab = tab
                navigate(to: tab)
            }
        )
    }

    /// The width the viewer last chose for themselves, remembered so a viewing
    /// can change the window's *shape* without also changing its size. Only
    /// sampled off a watch route, or the first reshape would become the base
    /// for the next one and the window would walk.
    @State private var browseWidth: CGFloat = 1440

    /// What the window should be while a viewing is on: the viewer's own width,
    /// at the picture's aspect ratio. `nil` the rest of the time, which leaves
    /// the window free.
    private var idealSize: CGSize? {
        guard let aspect = session.videoAspectRatio, aspect > 0 else { return nil }
        return CGSize(width: browseWidth, height: browseWidth / aspect)
    }

    var body: some View {
        TabView(selection: tabSelection) {
            ForEach(NetflixDestination.allCases) { destination in
                Tab(destination.title, systemImage: destination.systemImage, value: NetflixTab.destination(destination)) {
                    NetflixWebContentView(tab: .destination(destination), selectedTab: selectedTab)
                }
            }

            Tab("Search", systemImage: "magnifyingglass", value: NetflixTab.search, role: .search) {
                NetflixWebContentView(tab: .search, selectedTab: selectedTab)
            }
        }
        .toolbarVisibility(hidesChrome ? .hidden : .automatic, for: .tabBar)
        .frame(idealWidth: idealSize?.width, idealHeight: idealSize?.height)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            guard session.isWatching == false, width > 100 else { return }
            browseWidth = width
        }
        .preferredSurroundingsEffect(
            session.isWatching && session.isDimmingSurroundings ? .dark : nil
        )
        // The transport, in the place the window can actually put it. While
        // playback was fullscreen this could not exist: WebKit presents
        // fullscreen outside the window, and ornaments went with it.
        //
        // Which is also why they go away again once the picture is docked —
        // the system player is presented outside this window too, so an
        // ornament left up would be furniture around a window nobody is
        // looking at.
        //
        // **The straddle comes from `contentAlignment`, never from a positional
        // offset.** An ornament clips to its own backing region, so content
        // pushed outside it with `offset(y:)` is cut off there — which is what
        // took the bottom half of this bar. `.center` puts the content's middle
        // on the window's bottom edge instead, which is the placement a native
        // player has, and nothing leaves the frame.
        //
        // `offset(z:)` was suspected of the same thing and is not guilty:
        // this renders correctly with it in place. It stays because depth is
        // the one axis an ornament does not clip on.
        //
        // The alignment does mean the ornament's height must not change —
        // growing it moves the centre, and the bar would jump mid-drag. So the
        // scrub preview lives in the window instead. See `scrubPreview`.
        .ornament(
            visibility: hostsTransport ? .visible : .hidden,
            attachmentAnchor: .scene(.bottom),
            contentAlignment: .center
        ) {
            NativePlayerControlsView()
                .offset(z: 32)
                .transportChrome(shown: session.isTransportVisible)
        }
        // Its own ornament, so its size can change without moving the bar —
        // and, the reason it is not simply drawn in the window: a SwiftUI
        // overlay inside the window did not appear over the picture at all.
        // Frames were arriving and decoding the whole time. Ornaments are
        // presented outside the window and do not have that problem.
        .ornament(
            visibility: session.previewFrame == nil ? .hidden : .visible,
            attachmentAnchor: .scene(.bottom),
            contentAlignment: .bottom
        ) {
            scrubPreview
        }
        // `.topLeading` on both, so the content's top-left corner lands on the
        // window's top-left corner and the buttons sit *inside* the picture.
        // `.bottomLeading` put them above the window entirely, detached from
        // anything, which is what they looked like.
        .ornament(
            visibility: hostsTransport ? .visible : .hidden,
            attachmentAnchor: .scene(.topLeading),
            contentAlignment: .topLeading
        ) {
            PlayerViewingControlsView()
                .padding(.leading, 28)
                .padding(.top, 26)
                .transportChrome(shown: session.isTransportVisible)
        }
        // What is playing, alongside the transport and gone with it. Netflix
        // says the same things on its own pause card, which is why that card
        // is now hidden — see `NetflixInlinePlayer`.
        // **Not on the bottom edge.** The transport is already anchored there,
        // and a block sharing that edge was cut off at the top every time —
        // the badges first, since they sit furthest from the anchor. Moving it
        // to the leading edge gives it an edge of its own and nothing is
        // clipped: `.topLeading` puts the block's top-left at the middle of
        // that edge, so it reads down the lower half of the picture.
        .ornament(
            visibility: hostsTransport ? .visible : .hidden,
            attachmentAnchor: .scene(.leading),
            contentAlignment: .topLeading
        ) {
            // A plain fade, not the transport's fade-and-scale: this is
            // information appearing, not a control arriving.
            NowPlayingCardView()
                .opacity(session.isTransportVisible ? 1 : 0)
                .animation(.easeOut(duration: 0.28), value: session.isTransportVisible)
        }
        .ornament(
            visibility: .visible,
            attachmentAnchor: .scene(.topTrailing),
            contentAlignment: .bottomTrailing
        ) {
            accountMenu
                .opacity(hidesChrome ? 0 : 1)
                .allowsHitTesting(hidesChrome == false)
                .animation(.easeInOut(duration: 0.25), value: hidesChrome)
        }
        .ornament(
            visibility: showsSearchField ? .visible : .hidden,
            attachmentAnchor: .scene(.top),
            contentAlignment: .bottom
        ) {
            searchField
        }
        .task {
            session.start()
        }
        .onOpenURL(perform: session.handleDeepLink)
        .onChange(of: session.currentURL) { _, url in
            // Follow the page when a tab represents it; on detour pages
            // (genres, account) the nearest tab stays selected and hosting.
            if let tab = NetflixTab(matching: url) {
                selectedTab = tab
            }
        }
        .onChange(of: selectedTab) { _, tab in
            // Landing on Search focuses the field; the query drives the load.
            isSearchFocused = (tab == .search)
        }
        .onChange(of: session.externalURL) { _, _ in
            openPendingExternalURL()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            Task {
                await session.pauseMediaForBackground()
            }
        }
        .confirmationDialog(
            "Sign out of Netflix?",
            isPresented: $isShowingSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                Task { await session.signOut() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll need to sign in again the next time you watch on this Apple Vision Pro.")
        }
        .sheet(isPresented: $isShowingSettings) {
            NetflixSettingsView()
        }
        // Netflix's own tile handler never runs (see NetflixTitlePresentation),
        // so the detail surface is the app's, presented as a real visionOS
        // sheet: it sits in front of the window and pushes the catalogue back,
        // which is what a detail-of-this-thing should do here.
        .sheet(item: presentedTitle) { title in
            NetflixTitleDetailView(titleID: title.id)
        }
        // The native detail, read out of Netflix's modal without ever showing
        // it. Dismissing closes that modal in the page too.
        .sheet(item: nativeTitleDetail) { detail in
            NativeTitleDetailView(detail: detail)
        }
    }

    /// The frame under the thumb, over the picture, while a scrub is in
    /// progress.
    ///
    /// **Follows the thumb.** The thumb's position is measured inside the
    /// transport bar, which is a different ornament — but both hang off
    /// `.scene(.bottom)`, so both are centred on the same point and a distance
    /// from that centre means the same thing in each.
    ///
    /// **Padded, never offset.** An ornament clips to its own frame, and this
    /// file has lost the bottom half of a control bar and a whole preview to
    /// that already. Padding grows the frame instead, so nothing is cut — the
    /// bottom padding lifts the preview clear of the transport straddling the
    /// same edge, and the asymmetric horizontal padding walks it sideways.
    /// Padding one side by `d` moves a centred frame by `d/2`, hence the
    /// doubling.
    @ViewBuilder
    private var scrubPreview: some View {
        if let frame = session.previewFrame {
            let shift = session.previewOffsetX
            Image(uiImage: frame.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 320)
                .clipShape(.rect(cornerRadius: 12))
                .padding(10)
                // visionOS's glass is `glassBackgroundEffect`, not the
                // `glassEffect` the other platforms got in 26 — that one is
                // marked unavailable here and the compiler says so. Same
                // material the transport sits on.
                .glassBackgroundEffect(in: .rect(cornerRadius: 22))
                .padding(.leading, max(0, shift * 2))
                .padding(.trailing, max(0, -shift * 2))
                .padding(.bottom, 118)
                .allowsHitTesting(false)
                // **Never animated.** The preview is not following the thumb,
                // it *is* at the thumb — the same drag sets both, in the same
                // frame. An earlier version put a spring on this and the
                // result was exactly what a spring does: the picture arrived
                // a beat after the hand. Nulled explicitly rather than merely
                // omitted, because the reveal is animated from the session and
                // an ambient transaction would otherwise be inherited here.
                .animation(nil, value: shift)
        }
    }

    private var nativeTitleDetail: Binding<NetflixCatalogReader.TitleDetail?> {
        Binding(
            get: { session.titleDetail },
            set: { if $0 == nil { session.closeTitleDetail() } }
        )
    }

    /// `sheet(item:)` wants an Identifiable, and the id is the identity.
    private struct PresentedTitle: Identifiable, Equatable {
        let id: String
    }

    private var presentedTitle: Binding<PresentedTitle?> {
        Binding(
            get: { session.presentedTitleID.map(PresentedTitle.init(id:)) },
            set: { session.presentedTitleID = $0?.id }
        )
    }

    /// Tabs and the account menu belong to the signed-in browse experience;
    /// playback and the signed-out flow both run without them.
    private var hidesChrome: Bool {
        session.isWatching || session.isSignedOut
    }

    /// Whether the transport ornaments exist at all — which is *not* the same
    /// as whether they are on screen.
    ///
    /// An ornament's `visibility` cannot be animated: `.transition` has no
    /// effect on it and an ambient transaction does not reach it. So the
    /// ornament is mounted for the whole viewing and a tap animates its
    /// content instead, which is the one part that does animate. See
    /// `transportChrome`.
    private var hostsTransport: Bool {
        session.isWatching && session.playbackSurface == .window
    }

    private var accountMenu: some View {
        Menu {
            Button("Account", systemImage: "person.crop.circle") {
                session.openAccount()
            }

            Button("Manage Profiles", systemImage: "person.2") {
                session.manageProfiles()
            }

            Divider()

            Button("Settings…", systemImage: "gearshape") {
                isShowingSettings = true
            }

            Divider()

            Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                isShowingSignOutConfirmation = true
            }
        } label: {
            Image(systemName: "person.crop.circle")
                .font(.title3)
                .frame(width: 60, height: 60)
        }
        .buttonStyle(.borderless)
        .contentShape(.hoverEffect, .circle)
        .accessibilityLabel("Account")
        .glassBackgroundEffect(in: .circle)
    }

    private var showsSearchField: Bool {
        selectedTab == .search && hidesChrome == false
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Search films, series, and genres", text: $searchText)
                .textFieldStyle(.plain)
                .frame(width: 380)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .onSubmit(runSearch)

            if searchText.isEmpty == false {
                Button {
                    searchText = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
        .glassBackgroundEffect(in: .capsule)
    }

    private func runSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty == false else { return }
        session.search(for: query)
    }

    private func navigate(to tab: NetflixTab) {
        // Search is query-driven — selecting the tab focuses the field
        // (handled in onChange) rather than loading a blank results page.
        guard case .destination(let destination) = tab else { return }
        guard NetflixTab(matching: session.currentURL) != tab else { return }
        session.go(to: destination)
    }

    private func openPendingExternalURL() {
        guard let url = session.takeExternalURL() else { return }
        openURL(url)
    }
}

private struct NetflixWebContentView: View {
    @Environment(NetflixWebSession.self) private var session

    let tab: NetflixTab
    let selectedTab: NetflixTab

    /// The Search tab before any query has run: show a native prompt rather
    /// than the browse page the shared web view is still displaying.
    private var isSearchTabIdle: Bool {
        tab == .search
            && selectedTab == .search
            && session.searchQuery == nil
            && session.isShowingWelcome == false
            && session.isShowingLaunchSurface == false
            && session.navigationFailure == nil
    }

    /// Whether this tab is one the native browse UI owns at all.
    ///
    /// Fails open in every direction: the switch off, playback, the
    /// signed-out surfaces, a failure — any of them and the page is what the
    /// viewer gets, exactly as before this existed.
    private var wantsNativeRows: Bool {
        session.isNativeRowsEnabled
            && tab == selectedTab
            && session.isWatching == false
            && session.isShowingWelcome == false
            && session.isShowingLaunchSurface == false
            && session.navigationFailure == nil
            && isSearchTabIdle == false
    }

    /// The catalogue to draw, once there is one.
    ///
    /// Deliberately not gated on the modal. Removing this view while Netflix's
    /// modal is up threw away the ScrollView along with it, so every title
    /// opened put the catalogue back at the top; it stays mounted and is
    /// hidden instead.
    private var nativeCatalogue: NetflixCatalogReader.Catalogue? {
        guard wantsNativeRows, let catalogue = session.catalogue, catalogue.isUsable else {
            return nil
        }
        return catalogue
    }

    /// The rows stay up while the detail sheet is open — a sheet is meant to
    /// sit in front of what it came from, and Netflix's own modal behind it
    /// is never shown at all.
    ///
    /// They do **not** stay up during a viewing. The catalogue is drawn over
    /// the web view rather than instead of it, and the web view is now where
    /// the picture is; leaving the rows up would draw them over the film. This
    /// did not matter while playback was fullscreen, because fullscreen was
    /// presented outside this window and nothing in it could be in the way.
    private var isNativeVisible: Bool {
        nativeCatalogue != nil && session.isWatching == false
    }

    private var isWaitingForCatalogue: Bool {
        wantsNativeRows
            && session.catalogue == nil
            && session.didAttemptCatalogue == false
            && session.hasCommittedContent
    }
    var body: some View {
        ZStack {
            // Nothing opaque behind the page: the window's own visionOS
            // glass is the app's background. Color.clear still sizes the
            // stack to the full window the way an opaque fill did.
            Color.clear

            PersistentNetflixWebView(session: session, isActive: tab == selectedTab)
                // Kept in the hierarchy at full size while the native rows
                // are up — it has to stay laid out to keep hydrating rows and
                // to remain the thing that plays — but drawn at zero. A
                // material alone was not enough: the billboard autoplays a
                // trailer, and the motion read straight through it.
                // Also hidden while the reader works, or the loading surface
                // would be a translucent material over a playing trailer and
                // the motion would show straight through it.
                .opacity(isNativeVisible || isWaitingForCatalogue ? 0 : 1)

            // The native rows sit *over* the web view rather than replacing
            // it. The vertical sweep the reader drives happens behind this,
            // where nobody sees it.
            if let catalogue = nativeCatalogue {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    NativeCatalogView(catalogue: catalogue)
                }
                // Hidden rather than removed: taking it out of the hierarchy
                // discards the ScrollView's position, and the catalogue
                // jumped back to the top every time a title was opened.
                .opacity(isNativeVisible ? 1 : 0)
                .allowsHitTesting(isNativeVisible)
                .animation(.easeInOut(duration: 0.25), value: isNativeVisible)
            }

            if isWaitingForCatalogue {
                NativeCatalogLoadingView()
                    .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }


            if session.isLoading, session.hasCommittedContent {
                VStack {
                    ProgressView(value: session.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(DesignTokens.accent)
                        .animation(.linear(duration: 0.25), value: session.estimatedProgress)
                        .padding(.horizontal, 28)
                        .padding(.top, 6)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }

            if isSearchTabIdle {
                NetflixSearchIdleView()
                    .transition(.opacity)
            }

            if session.isShowingWelcome, session.navigationFailure == nil {
                NetflixWelcomeView {
                    session.signIn()
                }
                .transition(.opacity)
            }

            if session.isShowingLaunchSurface {
                NetflixWebLaunchView(progress: session.estimatedProgress)
                    .transition(.opacity)
            }

            if let failure = session.navigationFailure {
                NetflixWebFailureView(failure: failure) {
                    session.reload()
                } returnHome: {
                    session.go(to: .home)
                }
                .transition(.opacity)
            }

#if targetEnvironment(simulator)
            if session.isShowingSimulatorPlaybackNotice {
                SimulatorPlaybackNoticeView {
                    session.go(to: .home)
                } continueBrowsing: {
                    session.dismissSimulatorPlaybackNotice()
                }
                .transition(.opacity)
            }
#endif
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: session.isShowingLaunchSurface)
        .animation(.easeInOut(duration: 0.3), value: session.isShowingWelcome)
        .animation(.easeInOut(duration: 0.3), value: session.navigationFailure)
    }
}

private struct NetflixSearchIdleView: View {
    var body: some View {
        ZStack {
            // These surfaces sit on top of a live page, so they still need
            // to hide it — a material does that without reintroducing the
            // flat black the glass background exists to remove.
            Rectangle().fill(.regularMaterial)
            ContentUnavailableView(
                "Search Netflix",
                systemImage: "magnifyingglass",
                description: Text("Find films, series, and genres by title, person, or keyword.")
            )
        }
    }
}

private struct NetflixWelcomeView: View {
    let signIn: () -> Void

    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            VStack(spacing: 28) {
                BrandMarkView()
                    .accessibilityHidden(true)

                Text("Sign in with your Netflix account to start watching.")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                Button("Sign In", action: signIn)
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTokens.accent)
                    .controlSize(.extraLarge)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NetflixSettingsView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingClearConfirmation = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(
                        "Streamlined Web View",
                        systemImage: "wand.and.stars",
                        isOn: Binding(
                            get: { session.isPageTreatmentsEnabled },
                            set: { session.setPageTreatmentsEnabled($0) }
                        )
                    )
                } footer: {
                    Text("Hides Netflix's duplicate website menu and other browser leftovers on browse pages. Turn off if a page ever looks wrong.")
                }

                Section {
                    Toggle(
                        "Native Rows",
                        systemImage: "rectangle.grid.3x2",
                        isOn: Binding(
                            get: { session.isNativeRowsEnabled },
                            set: { session.setNativeRowsEnabled($0) }
                        )
                    )
                } footer: {
                    Text("Draws the catalogue itself instead of showing Netflix's carousel, so rows scroll properly and a tap opens what you were looking at. Netflix's page still runs behind it and still plays. Turn this off to browse the website directly.")
                }

                Section {
                    Toggle(
                        "Scrollable Rows",
                        systemImage: "arrow.left.and.right",
                        isOn: Binding(
                            get: { session.isRowScrollingEnabled },
                            set: { session.setRowScrollingEnabled($0) }
                        )
                    )
                } footer: {
                    Text("Netflix's rows step one screen at a time for a mouse. This rebuilds them as real scroll views, which also stops a tap on a tile from paging the row. Netflix keeps about fourteen titles in a row at once, so the arrows still fetch the next batch.")
                }

                Section("Troubleshooting") {
                    NavigationLink {
                        WebCompatibilityView()
                    } label: {
                        Label("Web Compatibility", systemImage: "stethoscope")
                    }

#if DEBUG
                    NavigationLink {
                        CatalogHarvestView()
                    } label: {
                        Label("Dump Catalog", systemImage: "square.grid.3x2")
                    }
#endif

                    Button("Reload Page", systemImage: "arrow.clockwise") {
                        session.reload()
                        dismiss()
                    }

                    Button("Open Current Page in Safari", systemImage: "safari") {
                        guard let url = session.currentURL else { return }
                        openURL(url)
                    }
                    .disabled(session.currentURL == nil)

                    Button("Clear Sign-In Data…", systemImage: "trash", role: .destructive) {
                        isShowingClearConfirmation = true
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Clear sign-in data?",
                isPresented: $isShowingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear and Sign Out", role: .destructive) {
                    Task {
                        await session.resetNetflixSession()
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This signs you out and removes saved Netflix data from this app. Your Netflix account and other devices aren't affected.")
            }
        }
    }
}

/// Reports whether the DOM hooks the page treatments depend on still match
/// anything. Netflix can rename its member UI at any time, and because every
/// treatment fails open, the app keeps working while its native touches
/// quietly stop happening — this is how that becomes visible.
private struct WebCompatibilityView: View {
    @Environment(NetflixWebSession.self) private var session
    @State private var results: [NetflixWebSession.SelectorHealth] = []
    @State private var checkedPath = ""

    private var missing: [NetflixWebSession.SelectorHealth] {
        results.filter { $0.isHealthy == false }
    }

    var body: some View {
        List {
            Section {
                ForEach(results) { result in
                    LabeledContent {
                        switch result.matches {
                        case .none:
                            Image(systemName: "questionmark.circle")
                                .foregroundStyle(.secondary)
                        case .some(let count) where count > 0:
                            Label("\(count)", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        default:
                            Label("0", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.hook.feature)
                            Text(result.hook.selector)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(headerText)
            } footer: {
                Text(footerText)
            }
        }
        .navigationTitle("Web Compatibility")
        .task { await check() }
        .toolbar {
            Button("Check Again", systemImage: "arrow.clockwise") {
                Task { await check() }
            }
        }
    }

    private var headerText: String {
        checkedPath.isEmpty ? "Checking…" : "Measured on \(checkedPath)"
    }

    private var footerText: String {
        guard results.isEmpty == false else { return "" }
        if missing.isEmpty {
            return "Every hook the app relies on is still present. Run this on a browse page — a watch or sign-in page legitimately has none of them."
        }
        return "\(missing.count) of \(results.count) hooks matched nothing. If you ran this on a browse page, Netflix has changed its markup and those features are silently inactive until the selectors are updated."
    }

    private func check() async {
        checkedPath = session.currentURL?.path ?? ""
        results = await session.checkSelectorHealth()
    }
}

#if DEBUG
/// Runs the native-row viability probe against the page on screen and reports
/// what it found. The detail lands in a file; this is the glance version, so
/// the survey can be judged without pulling the container off the device.
private struct CatalogHarvestView: View {
    @Environment(NetflixWebSession.self) private var session
    @State private var summary: NetflixCatalogHarvest.Summary?
    @State private var isRunning = false
    @State private var didRun = false

    var body: some View {
        List {
            if let summary {
                Section {
                    LabeledContent("Rows", value: "\(summary.rows)")
                    LabeledContent("Tiles", value: "\(summary.tiles)")
                    LabeledContent("With artwork", value: "\(summary.withArtwork)")
                    LabeledContent("With a title string", value: "\(summary.withName)")
                    LabeledContent("Rows with a title", value: "\(summary.titledRows)")
                } header: {
                    Text("Measured on \(summary.path)")
                } footer: {
                    Text(summary.verdict)
                }

                Section("Written to") {
                    Text(summary.fileURL?.lastPathComponent ?? "nowhere — the file could not be created")
                        .font(.caption.monospaced())
                }
            } else if didRun {
                ContentUnavailableView(
                    "Nothing to survey",
                    systemImage: "square.grid.3x2",
                    description: Text("The page did not answer. Run this on a signed-in browse page.")
                )
            }
        }
        .navigationTitle("Dump Catalog")
        .task { await run() }
        .toolbar {
            Button("Run Again", systemImage: "arrow.clockwise") {
                Task { await run() }
            }
            .disabled(isRunning)
        }
    }

    private func run() async {
        isRunning = true
        summary = await session.dumpCatalog()
        didRun = true
        isRunning = false
    }
}
#endif

#if targetEnvironment(simulator)
private struct SimulatorPlaybackNoticeView: View {
    let returnHome: () -> Void
    let continueBrowsing: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Playback requires Apple Vision Pro", systemImage: "play.slash")
        } description: {
            Text("Netflix protected video cannot play in the visionOS Simulator. Browse and sign in here, then watch on a physical Apple Vision Pro.")
        } actions: {
            HStack {
                Button("Return Home", action: returnHome)
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTokens.accent)

                Button("Continue Browsing", action: continueBrowsing)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}
#endif

private struct NetflixWebLaunchView: View {
    let progress: Double

    var body: some View {
        ZStack {
            // The launch surface shows before anything has committed, so
            // there is no page to hide — the glass stays visible and this
            // is only a brand-tinted glow on top of it.
            RadialGradient(
                colors: [DesignTokens.accent.opacity(0.18), .clear],
                center: .center,
                startRadius: 0,
                endRadius: 460
            )
            VStack(spacing: 24) {
                BrandMarkView()
                    .accessibilityHidden(true)

                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(DesignTokens.accent)
                    .animation(.linear(duration: 0.25), value: progress)
                    .frame(width: 210)
                    .accessibilityLabel("Loading Netflix")
            }
        }
    }
}

private struct NetflixWebFailureView: View {
    let failure: NetflixWebSession.NavigationFailure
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
                    Button("Reload", action: retry)
                        .buttonStyle(.borderedProminent)
                        .tint(DesignTokens.accent)
                }
                Button("Home", action: returnHome)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}


/// The title sheet: Netflix's own `/title/<id>` page in a web view of its
/// own, sharing the session's cookies through `WKWebsiteDataStore.default()`.
/// Nothing plays here — a press on play is caught in the page and handed to
/// the main window, which owns the player.
private struct NetflixTitleDetailView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let titleID: String

    var body: some View {
        NavigationStack {
            NetflixTitleWebView(session: session, titleID: titleID)
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .frame(minWidth: 900, minHeight: 620)
    }
}

private struct NetflixTitleWebView: UIViewRepresentable {
    let session: NetflixWebSession
    let titleID: String

    func makeUIView(context: Context) -> WKWebView {
        session.makeTitleDetailWebView(titleID: titleID)
    }

    // The sheet is rebuilt for each title, so there is nothing to update.
    func updateUIView(_ webView: WKWebView, context: Context) {}
}
