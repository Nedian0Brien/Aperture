import SwiftUI

@main
struct NetflixVisionApp: App {
    @State private var netflixSession = NetflixWebSession()

    var body: some Scene {
        Window("Netflix", id: "main") {
            RootView()
                .environment(netflixSession)
        }
        .defaultSize(width: 1440, height: 810)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload Page", systemImage: "arrow.clockwise") {
                    netflixSession.reload()
                }
                .keyboardShortcut("r")

                Button("Search", systemImage: "magnifyingglass") {
                    netflixSession.openSearch()
                }
                .keyboardShortcut("f")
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
    }
}
