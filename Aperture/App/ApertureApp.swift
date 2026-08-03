import SwiftUI

@main
struct ApertureApp: App {
    /// Named once, here, because the view that opens it and the view that
    /// dismisses it are not the same view.
    static let cinemaSpaceID = "cinema"
    /// Named here because the view that opens it and the view that dismisses it
    /// are not the same view.
    static let chzzkChatWindowID = "chzzk-chat"

    @State private var netflixSession = NetflixWebSession()
    /// Held here beside the Netflix one so switching services keeps both web
    /// views alive — coming back to a service should be instant, not a reload.
    /// Neither session creates its web view until its surface is first shown,
    /// so the unused one costs nothing.
    @State private var chzzkSession = ChzzkWebSession()
    @State private var youtubeSession = YouTubeWebSession()

    /// The same key `RootView` writes. Read here so the window's shape and the
    /// History commands follow the service on screen rather than Netflix.
    @AppStorage(RootView.serviceKey) private var storedServiceID = StreamingService.netflix.rawValue

    private var service: StreamingService {
        StreamingService(rawValue: storedServiceID) ?? .netflix
    }

    /// The shape the picture wants, from whichever service is showing. Nil
    /// outside a viewing, which is when the window is freely sized again.
    private var videoAspectRatio: Double? {
        switch service {
        case .netflix: netflixSession.videoAspectRatio
        case .chzzk: chzzkSession.videoAspectRatio
        case .youtube: youtubeSession.videoAspectRatio
        }
    }

    var body: some Scene {
        Window("Aperture", id: "main") {
            RootView()
                .environment(netflixSession)
                .environment(chzzkSession)
                .environment(youtubeSession)
        }
        .defaultSize(width: 1440, height: 810)
        // **No glass from the system; `RootView` draws the window's back.**
        //
        // The YouTube watching surface is four separate panels, and the space
        // between them has to be the room the viewer is sitting in. With the
        // default window style it is not — the system's glass runs behind the
        // whole scene, so the gaps between the panels are filled with window,
        // and four panels on one pane read as one pane with lines on it.
        //
        // `.plain` hands the background to the content. Every other surface
        // asks for it straight back, so they look exactly as they did; only the
        // watching surface declines it. See `RootView.wantsWindowGlass`.
        .windowStyle(.plain)
        // Which service is on screen, read from the same key `RootView` writes.
        // The window's shape and the History menu both have to follow the
        // service the viewer is actually looking at; before this they followed
        // Netflix whatever was showing.
        // The window takes the video's shape for the length of a viewing, so
        // there is nothing to letterbox, and goes back to being freely sized
        // the moment one ends. `.contentSize` is what lets the content drive
        // the window at all; the ideal size it follows is declared in
        // `NetflixExperienceView`, which is the only place that knows both the
        // width the viewer chose and the shape the picture wants.
        .windowResizability(videoAspectRatio == nil ? .contentMinSize : .contentSize)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload Page", systemImage: "arrow.clockwise") {
                    reload()
                }
                .keyboardShortcut("r")
            }
            CommandMenu("History") {
                Button("Back") {
                    goBack()
                }
                .keyboardShortcut("[")
                .disabled(canGoBack == false)

                Button("Forward") {
                    goForward()
                }
                .keyboardShortcut("]")
                .disabled(canGoForward == false)
            }
        }

        // Chat as a surface of its own rather than a column inside the player
        // window. A column keeps chat welded to the video — it cannot be pushed
        // away, pulled closer, or left behind when the picture goes wide. This
        // opens beside the stream and can then be put wherever the viewer wants
        // it.
        Window("채팅", id: Self.chzzkChatWindowID) {
            ChzzkChatWindowView()
                .environment(chzzkSession)
        }
        .defaultSize(width: 360, height: 760)
        .windowResizability(.contentSize)
        // **The system's own placement, which is the only one that puts the
        // whole window where the viewer can see it.**
        //
        // All four visionOS offers were photographed in the simulator against a
        // 1440pt player, and three of them are why pressing 분리 read as "chat
        // disappeared":
        //
        // | placement | where it landed |
        // |---|---|
        // | `.trailing(main)` | past the right edge of the field of view |
        // | `.above(main)` | past the top of it |
        // | `.utilityPanel` | over the picture, running off the bottom |
        // | system default | in front of the viewer, whole and in view |
        //
        // `.trailing` reads best on paper — it is where the ornament already
        // hangs — and that is exactly what makes it wrong twice over: beside a
        // player this wide it is out of sight, and even when it is not, it puts
        // the window precisely where the panel already was, so the button
        // appears to have done nothing.
        //
        // Detaching is the mode for putting chat somewhere of the viewer's
        // choosing, so it opens where they will see it and gets dragged from
        // there; the system remembers that spot for next time.
        .defaultWindowPlacement { _, _ in
            WindowPlacement(nil)
        }

        // The app's own theatre, which unlike docking keeps the window — and
        // therefore keeps the transport. Progressive rather than full so the
        // Digital Crown can dial the room back without leaving it, which is
        // how every other Environment on this platform behaves.
        ImmersiveSpace(id: Self.cinemaSpaceID) {
            CinemaSpaceView()
                .environment(netflixSession)
        }
        .immersionStyle(selection: .constant(.progressive), in: .progressive)
    }

    // The menu commands route to whichever service is on screen. Written as
    // exhaustive switches rather than a protocol for the same reason
    // `StreamingService` is: a new service should fail to compile until every
    // question is answered, and there are only three questions here.
    private var canGoBack: Bool {
        switch service {
        case .netflix: netflixSession.canGoBack
        case .chzzk: chzzkSession.canGoBack
        case .youtube: youtubeSession.canGoBack
        }
    }

    private var canGoForward: Bool {
        switch service {
        case .netflix: netflixSession.canGoForward
        case .chzzk: chzzkSession.canGoForward
        case .youtube: youtubeSession.canGoForward
        }
    }

    private func reload() {
        switch service {
        case .netflix: netflixSession.reload()
        case .chzzk: chzzkSession.reload()
        case .youtube: youtubeSession.reload()
        }
    }

    private func goBack() {
        switch service {
        case .netflix: netflixSession.goBack()
        case .chzzk: chzzkSession.goBack()
        case .youtube: youtubeSession.goBack()
        }
    }

    private func goForward() {
        switch service {
        case .netflix: netflixSession.goForward()
        case .chzzk: chzzkSession.goForward()
        case .youtube: youtubeSession.goForward()
        }
    }
}
