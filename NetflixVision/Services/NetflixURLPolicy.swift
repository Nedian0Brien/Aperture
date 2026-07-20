import Foundation

struct NetflixURLPolicy: Sendable {
    static let homeURL = makeURL(path: "/browse")
    static let searchLandingURL = makeURL(path: "/search")
    static let accountURL = makeURL(path: "/account")
    static let manageProfilesURL = makeURL(path: "/profiles/manage")
    static let signOutURL = makeURL(path: "/logout")
    static let loginURL = makeURL(path: "/login")

    private static let authRoutes: Set<String> = [
        "login", "loginhelp", "password", "signup", "simplesetpassword"
    ]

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

    /// Signed-out Netflix surfaces (marketing root, login, signup) are
    /// locale-prefixed ("/gb/login", "/it-en/signup"); signed-in pages
    /// ("/browse", "/search", "/title", "/watch") never are.
    static func isSignedOutURL(_ url: URL) -> Bool {
        isMarketingURL(url) || isAuthenticationURL(url)
    }

    static func isMarketingURL(_ url: URL) -> Bool {
        allowsInApp(url) && canonicalFirstComponent(of: url).isEmpty
    }

    static func isAuthenticationURL(_ url: URL) -> Bool {
        allowsInApp(url) && authRoutes.contains(canonicalFirstComponent(of: url))
    }

    /// First meaningful path component with any leading locale code removed.
    private static func canonicalFirstComponent(of url: URL) -> String {
        var parts = url.path.lowercased().split(separator: "/")
        if let first = parts.first, isLocaleCode(String(first)) {
            parts.removeFirst()
        }
        return parts.first.map(String.init) ?? ""
    }

    private static func isLocaleCode(_ component: String) -> Bool {
        let pieces = component.split(separator: "-")
        guard (1...2).contains(pieces.count),
              pieces[0].count == 2,
              pieces.allSatisfy({ $0.allSatisfy(\.isLetter) }) else {
            return false
        }
        return pieces.count == 1 || (2...3).contains(pieces[1].count)
    }

    static func restorationURL(from url: URL?) -> URL? {
        guard let url, allowsInApp(url), isSignedOutURL(url) == false else { return nil }

        let path = url.path.lowercased()
        guard sensitiveRestorationPrefixes.contains(where: path.hasPrefix) == false else {
            return nil
        }
        // A search page is only meaningful with its query, which is stripped
        // below; restore the results-less landing would just bounce to browse.
        guard path != "/search" else { return nil }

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
            return searchURL(for: query) ?? searchLandingURL
        case "watch":
            let titleID = deepLink.pathComponents.dropFirst().first ?? ""
            guard titleID.isEmpty == false, titleID.allSatisfy(\.isNumber) else { return nil }
            return makeURL(path: "/watch/\(titleID)")
        default:
            return nil
        }
    }
}
