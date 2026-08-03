import Foundation

/// Which YouTube URLs the app is willing to hold in its own window.
///
/// The same shape as `NetflixURLPolicy` and for the same reason: the web view
/// owns the session, so anything that is not a browsing surface — account
/// settings, Google's sign-in, payment — leaves for Safari rather than being
/// wrapped in native chrome that cannot represent it.
///
/// YouTube spreads itself over more hosts than Netflix does. `youtu.be` is the
/// share link, `m.youtube.com` is the mobile site, and `youtube-nocookie.com`
/// is the embed host; all three are accepted and normalised, because a link
/// pasted from anywhere else in the system arrives as one of them.
struct YouTubeURLPolicy: Sendable {
    static let homeURL = makeURL(path: "/")
    static let subscriptionsURL = makeURL(path: "/feed/subscriptions")
    static let historyURL = makeURL(path: "/feed/history")
    static let watchLaterURL = makeURL(path: "/playlist", queryItems: [
        URLQueryItem(name: "list", value: "WL")
    ])
    static let searchLandingURL = makeURL(path: "/results")
    static let accountURL = makeURL(path: "/account")
    /// Google's credential form, entered directly.
    ///
    /// **Not `youtube.com/signin`.** That route is a universal link, and
    /// `WKWebView` hands universal links to an installed app — so on a headset
    /// with YouTube installed, loading it opened the YouTube app instead of the
    /// form, wherever it was loaded from. Starting on `accounts.google.com`
    /// skips the redirector that carries the association.
    ///
    /// `continue` is what brings the flow back to YouTube once Google is done,
    /// which is also the signal the sheet closes on.
    static let signInURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = signInHost
        components.path = "/ServiceLogin"
        components.queryItems = [
            URLQueryItem(name: "service", value: "youtube"),
            URLQueryItem(name: "continue", value: homeURL.absoluteString)
        ]
        return components.url!
    }()

    /// Hosts whose pages the app will render. `youtube-nocookie.com` is here
    /// because an embed can redirect to it, not because the app embeds.
    private static let contentHosts: Set<String> = [
        "youtube.com", "youtu.be", "youtube-nocookie.com"
    ]

    /// Google's account host. YouTube has no credential form of its own —
    /// pressing its sign-in control leaves for this host and comes back with
    /// cookies — so admitting it is what keeps sign-in in the window, where
    /// visionOS Password AutoFill can offer a saved google.com password.
    ///
    /// **This was the bug.** Sign-in used to be sent to Safari, and on a device
    /// with the YouTube app installed the handoff never reached Safari at all:
    /// `https://www.youtube.com/signin` is a universal link, so the system gave
    /// it to the YouTube app and the viewer could not sign in to *this* one.
    /// `ChzzkURLPolicy` had already answered the same question with
    /// `nid.naver.com`; this file went the other way for no reason.
    static let signInHost = "accounts.google.com"

    /// Only these. `google.com` is a whole company — mail, drive, search — and
    /// admitting the domain would turn a stray link into a browser session
    /// inside a video app.
    private static let hosts: Set<String> = contentHosts.union([signInHost])

    /// Routes that have no native equivalent and no business being wrapped.
    ///
    /// Sign-in is deliberately **not** here: the app never handles credentials,
    /// and the way to keep that true is to show the service's own form rather
    /// than to send the viewer somewhere the app cannot see.
    private static let externalPrefixes = [
        "/account",
        "/paid_memberships",
        "/premium",
        "/reporthistory",
        "/upload",
        "/create"
    ]

    static func makeURL(path: String, queryItems: [URLQueryItem] = []) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url!
    }

    /// A viewing, optionally inside the queue the tile came from.
    ///
    /// `playlistID` is what keeps a mix a mix. YouTube writes a mix tile's link
    /// as `/watch?v=<first video>&list=<mix>`, and opening it with the video id
    /// alone plays that one video with nothing behind it.
    static func watchURL(id: String, playlistID: String = "") -> URL {
        var items = [URLQueryItem(name: "v", value: id)]
        if playlistID.isEmpty == false {
            items.append(URLQueryItem(name: "list", value: playlistID))
        }
        return makeURL(path: "/watch", queryItems: items)
    }

    static func shortsURL(id: String) -> URL {
        makeURL(path: "/shorts/\(id)")
    }

    static func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return makeURL(path: "/results", queryItems: [
            URLQueryItem(name: "search_query", value: trimmed)
        ])
    }

    static func allowsInApp(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return url.absoluteString == "about:blank"
        }
        return hosts.contains(host) || hosts.contains(where: { host.hasSuffix(".\($0)") })
    }

    static func opensExternally(_ url: URL) -> Bool {
        guard allowsInApp(url) else { return true }
        let path = url.path.lowercased()
        return externalPrefixes.contains(where: path.hasPrefix)
    }

    static func isWatchURL(_ url: URL) -> Bool {
        guard allowsInApp(url) else { return false }
        return url.path.lowercased() == "/watch" || isShortsURL(url)
    }

    /// What `StreamingService.isPlaybackURL` asks: a page that plays video, and
    /// therefore one that hides the app's chrome.
    static func isPlaybackURL(_ url: URL) -> Bool { isWatchURL(url) }

    /// The credential flow, wherever it currently is.
    ///
    /// Two places: YouTube's own `/signin` route, which is a redirector, and
    /// Google's account host, which is where the form actually lives. The app
    /// never fills either — they are shown as the site rendered them so
    /// Password AutoFill can offer a saved password for that domain.
    static func isSignInURL(_ url: URL) -> Bool {
        guard allowsInApp(url) else { return false }
        if let host = url.host?.lowercased(),
           host == signInHost || host.hasSuffix(".\(signInHost)") {
            return true
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/signin") || path.hasPrefix("/logout")
    }

    /// Resolves an `aperture://youtube/...` deep link.
    ///
    /// Namespaced, like every service added after Netflix — Netflix owns the
    /// unprefixed routes that shipped before there was more than one.
    static func youtubeURL(from deepLink: URL) -> URL? {
        guard deepLink.scheme?.lowercased() == "aperture",
              deepLink.host?.lowercased() == "youtube" else { return nil }

        let parts = Array(deepLink.pathComponents.dropFirst())
        switch parts.first?.lowercased() {
        case nil, "", "home":
            return homeURL
        case "subscriptions":
            return subscriptionsURL
        case "history":
            return historyURL
        case "later", "watch-later":
            return watchLaterURL
        case "watch":
            guard let id = parts.dropFirst().first.flatMap(validVideoID) else { return nil }
            return watchURL(id: id)
        case "shorts":
            guard let id = parts.dropFirst().first.flatMap(validVideoID) else { return nil }
            return shortsURL(id: id)
        case "search":
            let components = URLComponents(url: deepLink, resolvingAgainstBaseURL: false)
            let query = components?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            return searchURL(for: query) ?? searchLandingURL
        default:
            return nil
        }
    }

    static func isShortsURL(_ url: URL) -> Bool {
        guard allowsInApp(url) else { return false }
        return url.path.lowercased().hasPrefix("/shorts/")
    }

    /// The video id a URL addresses, in whichever of the three shapes YouTube
    /// writes it: `/watch?v=`, `/shorts/<id>`, and `youtu.be/<id>`.
    ///
    /// Ids are eleven characters of `[A-Za-z0-9_-]`. That is worth checking
    /// rather than trusting, because a tile's own id is read out of a class
    /// name — see `YouTubeCatalogReader` — and a mix shelf puts a *playlist* id
    /// there instead. Measured: 6 of 267 home tiles carried a 13-character
    /// playlist id where a video id was expected.
    static func videoID(from url: URL) -> String? {
        guard allowsInApp(url) else { return nil }

        if url.host?.lowercased().hasSuffix("youtu.be") == true {
            return validVideoID(url.lastPathComponent)
        }
        if isShortsURL(url) {
            return validVideoID(url.lastPathComponent)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let value = components?.queryItems?.first(where: { $0.name == "v" })?.value ?? ""
        return validVideoID(value)
    }

    static func validVideoID(_ candidate: String) -> String? {
        guard candidate.count == 11 else { return nil }
        let allowed = candidate.allSatisfy {
            $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "_" || $0 == "-"
        }
        return allowed ? candidate : nil
    }

    /// The playlist a URL addresses, when it addresses one. Watch Later is
    /// `WL`, a channel upload list starts `UU`, a mix starts `RD` — the app
    /// does not distinguish, it just carries the id back to YouTube.
    static func playlistID(from url: URL) -> String? {
        guard allowsInApp(url) else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let value = components?.queryItems?.first(where: { $0.name == "list" })?.value,
              value.isEmpty == false else { return nil }
        return value
    }

    static func restorationURL(from url: URL?) -> URL? {
        guard let url, allowsInApp(url), opensExternally(url) == false else { return nil }
        // A viewing is not a place to be put back: restoring one starts
        // playback nobody asked for, and on YouTube that also means an ad.
        guard isWatchURL(url) == false else { return nil }
        // Nor a half-finished sign-in. Reopening the app into someone's
        // credential form is not where they left off.
        guard isSignInURL(url) == false else { return nil }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        components?.fragment = nil
        return components?.url
    }
}
