import SwiftUI

@main
struct NetflixVisionApp: App {
    @State private var netflixSession = NetflixWebSession()

    var body: some Scene {
        Window("Netflix", id: "main") {
            RootView()
                .environment(netflixSession)
        }
        .defaultSize(width: 1420, height: 900)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)
    }
}
