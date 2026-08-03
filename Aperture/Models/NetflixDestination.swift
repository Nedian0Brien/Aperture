import Foundation

enum NetflixDestination: String, CaseIterable, Identifiable, Sendable {
    case home
    case television
    case movies
    case latest
    case myList
    case originalAudio

    var id: Self { self }

    var title: String {
        switch self {
        case .home:
            String(localized: "Home")
        case .television:
            String(localized: "Series")
        case .movies:
            String(localized: "Films")
        case .latest:
            String(localized: "New & Popular")
        case .myList:
            String(localized: "My List")
        case .originalAudio:
            String(localized: "Browse by Language")
        }
    }

    var systemImage: String {
        switch self {
        case .home:
            "house"
        case .television:
            "tv"
        case .movies:
            "film"
        case .latest:
            "flame"
        case .myList:
            "checkmark.rectangle.stack"
        case .originalAudio:
            "globe"
        }
    }

    var url: URL {
        switch self {
        case .home:
            NetflixURLPolicy.makeURL(path: "/browse")
        case .television:
            NetflixURLPolicy.makeURL(path: "/browse/genre/83")
        case .movies:
            NetflixURLPolicy.makeURL(path: "/browse/genre/34399")
        case .latest:
            NetflixURLPolicy.makeURL(path: "/latest")
        case .myList:
            NetflixURLPolicy.makeURL(path: "/browse/my-list")
        // In Netflix's own nav as "언어별로 찾아보기" and reachable from
        // nowhere in this app until now.
        case .originalAudio:
            NetflixURLPolicy.makeURL(path: "/browse/original-audio")
        }
    }

    func matches(_ url: URL?) -> Bool {
        guard let url, NetflixURLPolicy.allowsInApp(url) else { return false }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch self {
        case .home:
            return path == "browse" || path.isEmpty
        case .television:
            return path == "browse/genre/83"
        case .movies:
            return path == "browse/genre/34399"
        case .latest:
            return path == "latest"
        case .myList:
            return path == "browse/my-list"
        case .originalAudio:
            return path == "browse/original-audio"
        }
    }
}
