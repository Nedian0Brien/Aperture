import SwiftUI

struct NetflixExperienceView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowingResetConfirmation = false

    var body: some View {
        ZStack {
            Color.black

            PersistentNetflixWebView(session: session)

            if session.isLoading, session.hasCommittedContent {
                VStack {
                    ProgressView(value: session.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(DesignTokens.accent)
                    Spacer()
                }
                .allowsHitTesting(false)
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
        .background(.black)
        .ornament(
            visibility: .visible,
            attachmentAnchor: .scene(.leading),
            contentAlignment: .trailing
        ) {
            NetflixNavigationRail(
                selection: session.selectedDestination,
                select: session.go(to:),
                resetSession: { isShowingResetConfirmation = true }
            )
            .offset(x: -16)
        }
        .toolbar { browserToolbar }
        .task {
            session.start()
        }
        .onOpenURL(perform: session.handleDeepLink)
        .onChange(of: session.externalURL) { _, _ in
            openPendingExternalURL()
        }
        .onChange(of: scenePhase) { _, phase in
            Task {
                await session.scenePhaseChanged(isActive: phase == .active)
            }
        }
        .confirmationDialog(
            "Reset Netflix session?",
            isPresented: $isShowingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset and Sign Out", role: .destructive) {
                Task { await session.resetNetflixSession() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes Netflix cookies and website data stored by this app. It does not change your Netflix account or sign out other devices.")
        }
    }

    private func openPendingExternalURL() {
        guard let url = session.takeExternalURL() else { return }
        openURL(url)
    }

    @ToolbarContentBuilder
    private var browserToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Back", systemImage: "chevron.backward") {
                session.goBack()
            }
            .disabled(session.canGoBack == false)

            Button("Forward", systemImage: "chevron.forward") {
                session.goForward()
            }
            .disabled(session.canGoForward == false)

            Button("Reload", systemImage: "arrow.clockwise") {
                session.reload()
            }
        }

    }
}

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
        .background(.black.opacity(0.94))
    }
}
#endif

private struct NetflixNavigationRail: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.openURL) private var openURL
    @FocusState private var isSearchFocused: Bool
    @State private var searchQuery = ""
    @State private var isPresentingSearch = false

    let selection: NetflixDestination?
    let select: (NetflixDestination) -> Void
    let resetSession: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            BrandMarkView(compact: true)
                .font(.title2.bold())
                .frame(height: 44)
                .accessibilityHidden(true)

            Divider()
                .overlay(.white.opacity(0.12))

            Button {
                isPresentingSearch = true
            } label: {
                railIcon(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .help("Search Netflix")
            .accessibilityLabel("Search Netflix")
            .popover(
                isPresented: $isPresentingSearch,
                attachmentAnchor: .rect(.bounds),
                arrowEdge: .leading
            ) {
                searchPopover
            }

            ForEach(NetflixDestination.allCases) { destination in
                Button {
                    select(destination)
                } label: {
                    railIcon(
                        systemName: destination.systemImage,
                        isSelected: selection == destination
                    )
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(destination.title)
                .accessibilityLabel(destination.title)
                .accessibilityAddTraits(selection == destination ? .isSelected : [])
            }

            Spacer(minLength: 0)

            accountMenu
        }
        .padding(10)
        .frame(width: 68, height: 500)
        .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func railIcon(systemName: String, isSelected: Bool = false) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 46, height: 46)
            .foregroundStyle(isSelected ? .white : .primary)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(DesignTokens.accent)
                }
            }
            .contentShape(.rect)
    }

    private var searchPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Search Netflix")
                .font(.headline)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Titles, people, genres", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
                    .onSubmit {
                        submitSearch()
                    }

                if searchQuery.isEmpty == false {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        searchQuery = ""
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Button("Search", systemImage: "magnifyingglass", action: submitSearch)
                .buttonStyle(.borderedProminent)
                .tint(DesignTokens.accent)
                .disabled(trimmedSearchQuery.isEmpty)
        }
        .padding(20)
        .frame(width: 390)
        .onAppear {
            isSearchFocused = true
        }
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

            Button("Open Current Page in Safari", systemImage: "safari") {
                guard let url = session.currentURL else { return }
                openURL(url)
            }
            .disabled(session.currentURL == nil)

            Button("Sign Out on This Headset", systemImage: "rectangle.portrait.and.arrow.right") {
                Task { await session.signOutOnThisHeadset() }
            }

            Divider()

            Button("Reset Netflix Session…", systemImage: "arrow.counterclockwise", role: .destructive) {
                resetSession()
            }
        } label: {
            railIcon(systemName: "person.crop.circle")
        }
        .buttonStyle(.plain)
        .help("Netflix account and session")
        .accessibilityLabel("Netflix account and session")
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submitSearch() {
        guard trimmedSearchQuery.isEmpty == false else { return }
        session.search(for: trimmedSearchQuery)
        isPresentingSearch = false
    }
}

private struct NetflixWebLaunchView: View {
    let progress: Double

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 24) {
                BrandMarkView(compact: false)
                    .frame(width: 102, height: 150)
                    .accessibilityHidden(true)

                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(DesignTokens.accent)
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
        .background(.black.opacity(0.94))
    }
}
