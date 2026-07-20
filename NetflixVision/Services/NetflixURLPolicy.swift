import Foundation

struct NetflixURLPolicy: Sendable {
    static let homeURL = makeURL(path: "/browse")
    static let searchLandingURL = makeURL(path: "/search")
    static let accountURL = makeURL(path: "/account")
    static let manageProfilesURL = makeURL(path: "/profiles/manage")
    static let signOutURL = makeURL(path: "/logout")

    private static let sensitiveRestorationPrefixes = [
        "/account",
        "/billing",
        "/clearcookies",
        "/login",
        "/logout",
        "/password",
        "/payment",
        "/signup",
        "/verify",
        "/watch"
    ]

    static func makeURL(path: String, queryItems: [URLQueryItem] = []) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.netflix.com"
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url!
    }

    static func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return makeURL(path: "/search", queryItems: [URLQueryItem(name: "q", value: trimmed)])
    }

    static func allowsInApp(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return url.absoluteString == "about:blank"
        }

        return host == "netflix.com" || host.hasSuffix(".netflix.com")
    }

    static func isWatchPlaybackURL(_ url: URL) -> Bool {
        guard allowsInApp(url) else { return false }

        let path = url.path.lowercased()
        return path == "/watch" || path.hasPrefix("/watch/")
    }

    static func restorationURL(from url: URL?) -> URL? {
        guard let url, allowsInApp(url) else { return nil }

        let path = url.path.lowercased()
        guard sensitiveRestorationPrefixes.contains(where: path.hasPrefix) == false else {
            return nil
        }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    static func netflixURL(from deepLink: URL) -> URL? {
        guard deepLink.scheme?.lowercased() == "netflixvision" else { return nil }

        let route = deepLink.host?.lowercased() ?? ""
        switch route {
        case "home":
            return NetflixDestination.home.url
        case "tv", "television":
            return NetflixDestination.television.url
        case "movies":
            return NetflixDestination.movies.url
        case "latest":
            return NetflixDestination.latest.url
        case "my-list":
            return NetflixDestination.myList.url
        case "search":
            let components = URLComponents(url: deepLink, resolvingAgainstBaseURL: false)
            let query = components?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            return searchURL(for: query)
        case "watch":
            let titleID = deepLink.pathComponents.dropFirst().first ?? ""
            guard titleID.isEmpty == false, titleID.allSatisfy(\.isNumber) else { return nil }
            return makeURL(path: "/watch/\(titleID)")
        default:
            return nil
        }
    }
}
