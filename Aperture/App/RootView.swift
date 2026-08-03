import SwiftUI

/// Chooses which service the window is showing, and holds the control that
/// switches between them.
///
/// The two surfaces are separate views rather than one parameterised view.
/// `NetflixExperienceView` is built around a catalogue the app reads and draws
/// itself; the Chzzk surface has none yet. Folding them together would mean a
/// single view carrying every branch of both, and would put this change inside
/// the file the Netflix work is still moving.
struct RootView: View {
    @Environment(NetflixWebSession.self) private var netflixSession
    @Environment(ChzzkWebSession.self) private var chzzkSession
    @Environment(YouTubeWebSession.self) private var youtubeSession
    @AppStorage(Self.serviceKey) private var storedServiceID = StreamingService.netflix.rawValue

    /// Persisted by raw value rather than by index: a stored ordinal would
    /// silently point at a different service the moment a case is inserted
    /// above it, and there is a second service being added in parallel.
    static let serviceKey = "app.selectedService"

    private var service: StreamingService {
        StreamingService(rawValue: storedServiceID) ?? .netflix
    }

    /// The switcher is furniture, and furniture comes down over a picture.
    private var isWatching: Bool {
        switch service {
        case .netflix:
            netflixSession.isWatching
        case .chzzk:
            chzzkSession.isWatching
        case .youtube:
            youtubeSession.isWatching
        }
    }

    /// Whether the window should have a back to it.
    ///
    /// `ApertureApp` asks for a plain window so the YouTube watching surface can
    /// decline one — it is separate panels carrying glass of their own, and the
    /// window's glass is what fills the gaps between them and makes three panels
    /// look like one divided pane. Everywhere else asks for it straight back.
    ///
    /// **Decided per service, never per surface.** It was computed from whether
    /// a video was up, which meant this modifier changed at the exact moment the
    /// surface underneath it was transitioning — and a modifier changing on an
    /// ancestor mid-transition is a good way to have no transition. The YouTube
    /// side draws its own glass on the surfaces that want it, where it can come
    /// and go *with* them.
    private var wantsWindowGlass: Bool {
        switch service {
        case .netflix, .chzzk: true
        case .youtube: false
        }
    }

    var body: some View {
        Group {
            switch service {
            case .netflix:
                NetflixExperienceView()
            case .chzzk:
                ChzzkExperienceView()
            case .youtube:
                YouTubeExperienceView()
            }
        }
        .frame(minWidth: 960, minHeight: 540)
        // The window's back, drawn here because `ApertureApp` asked for a plain
        // window. `.never` is not "no background" as a style choice — it is the
        // room showing through, which is the whole point of the watching
        // surface's four panels.
        .glassBackgroundEffect(displayMode: wantsWindowGlass ? .always : .never)
        // Above the window, not inside it. `.topTrailing`/`.topTrailing` aligns
        // the content's own top-right corner to the window's, which puts the
        // switcher *over* the page — measured on the Simulator, where it sat on
        // top of Chzzk's header and covered the sign-in control. Anchoring at
        // the top edge and aligning the content's bottom to it hangs the
        // switcher off the window instead, which is where a title-bar accessory
        // belongs and what the transport ornament does at the other edge.
        .ornament(
            visibility: isWatching ? .hidden : .visible,
            attachmentAnchor: .scene(.top),
            contentAlignment: .bottom
        ) {
            servicePicker
        }
        // A deep link names its own service, so it can arrive while the other
        // one is on screen — switch first, then hand it over. Without the
        // switch the link would load into a web view nobody is looking at.
        .onOpenURL { url in
            guard let resolved = StreamingService.resolvingDeepLink(url) else { return }
            if resolved.service != service {
                switchTo(resolved.service)
            }
            switch resolved.service {
            case .netflix:
                netflixSession.handleDeepLink(url)
            case .chzzk:
                chzzkSession.handleDeepLink(url)
            case .youtube:
                youtubeSession.handleDeepLink(url)
            }
        }
    }

    private var servicePicker: some View {
        HStack(spacing: 8) {
            ForEach(StreamingService.allCases) { candidate in
                Button(candidate.displayName) {
                    guard candidate != service else { return }
                    switchTo(candidate)
                }
                .buttonStyle(.borderless)
                .fontWeight(candidate == service ? .semibold : .regular)
                .foregroundStyle(candidate == service ? .primary : .secondary)
                .accessibilityAddTraits(candidate == service ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassBackgroundEffect()
    }

    /// The outgoing service keeps its web view — that is what makes coming back
    /// to it instant — so without this it would go on playing audio into the
    /// surface that replaced it.
    ///
    /// Which service to pause is captured *before* the selection moves. Reading
    /// it inside the task instead would race the write below and pause the
    /// service being switched to, leaving the one that is actually playing
    /// running.
    private func switchTo(_ next: StreamingService) {
        let outgoing = service
        storedServiceID = next.rawValue
        Task { await pauseMedia(for: outgoing) }
    }

    private func pauseMedia(for service: StreamingService) async {
        switch service {
        case .netflix:
            await netflixSession.pauseMediaForBackground()
        case .chzzk:
            await chzzkSession.pauseMediaForBackground()
        case .youtube:
            await youtubeSession.pauseMediaForBackground()
        }
    }
}
