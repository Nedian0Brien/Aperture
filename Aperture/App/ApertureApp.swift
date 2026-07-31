import SwiftUI

@main
struct ApertureApp: App {
    /// Named once, here, because the view that opens it and the view that
    /// dismisses it are not the same view.
    static let cinemaSpaceID = "cinema"

    @State private var netflixSession = NetflixWebSession()

    var body: some Scene {
        Window("Aperture", id: "main") {
            RootView()
                .environment(netflixSession)
        }
        .defaultSize(width: 1440, height: 810)
        // The window takes the video's shape for the length of a viewing, so
        // there is nothing to letterbox, and goes back to being freely sized
        // the moment one ends. `.contentSize` is what lets the content drive
        // the window at all; the ideal size it follows is declared in
        // `NetflixExperienceView`, which is the only place that knows both the
        // width the viewer chose and the shape the picture wants.
        .windowResizability(netflixSession.videoAspectRatio == nil ? .contentMinSize : .contentSize)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload Page", systemImage: "arrow.clockwise") {
                    netflixSession.reload()
                }
                .keyboardShortcut("r")
            }
            CommandMenu("History") {
                Button("Back") {
                    netflixSession.goBack()
                }
                .keyboardShortcut("[")
                .disabled(netflixSession.canGoBack == false)

                Button("Forward") {
                    netflixSession.goForward()
                }
                .keyboardShortcut("]")
                .disabled(netflixSession.canGoForward == false)
            }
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
}
