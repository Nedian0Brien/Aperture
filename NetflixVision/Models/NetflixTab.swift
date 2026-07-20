import Foundation

enum NetflixTab: Hashable {
    case search
    case destination(NetflixDestination)

    init?(matching url: URL?) {
        guard let url, NetflixURLPolicy.allowsInApp(url) else { return nil }

        let path = url.path.lowercased()
        if path == "/search" || path.hasPrefix("/search/") {
            self = .search
            return
        }

        guard let destination = NetflixDestination.allCases.first(where: { $0.matches(url) }) else {
            return nil
        }
        self = .destination(destination)
    }
}
