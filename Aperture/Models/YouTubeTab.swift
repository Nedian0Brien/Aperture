import Foundation

/// Which tab a URL puts the app on, so a route the page reached on its own —
/// a channel, a video, a search — can light the right one or none at all.
///
/// The same shape `NetflixTab` and `ChzzkTab` have. This surface had been
/// built on a `NavigationSplitView` with a `List` sidebar instead, which on
/// visionOS draws an iPad sidebar *inside* the window rather than the platform's
/// own tab ornament beside it.
enum YouTubeTab: Hashable {
    case search
    case destination(YouTubeDestination)

    init?(matching url: URL?) {
        guard let url, YouTubeURLPolicy.allowsInApp(url) else { return nil }

        if url.path.lowercased() == "/results" {
            self = .search
            return
        }

        guard let destination = YouTubeDestination.allCases.first(where: { $0.matches(url) }) else {
            return nil
        }
        self = .destination(destination)
    }
}
