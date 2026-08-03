import Foundation

/// Which chzzk.naver.com URLs belong in the window, and what each one is.
///
/// Two things make this shaped differently from `NetflixURLPolicy`:
///
/// 1. **Sign-in is on another host.** Netflix authenticates on netflix.com, so
///    one host answers every question. Chzzk delegates to Naver's account
///    system on `nid.naver.com` — the host that issues the `NID_AUT` /
///    `NID_SES` cookies the service reads. A single-host allowlist would cancel
///    the navigation mid-login and strand the viewer on a blank page, so the
///    allowlist here is a set.
/// 2. **Signed out is a normal state.** Chzzk streams play without an account,
///    so unlike Netflix there is no welcome wall and no "signed out" surface to
///    route around. Sign-in is somewhere the viewer chooses to go, not
///    somewhere the app sends them.
///
/// ## Provenance
///
/// The three playback routes are transcribed from the `@pluginmatcher` regexes
/// in Streamlink's `chzzk` plugin, which is maintained against the live service
/// and covered by its own tests:
///
/// ```
/// https?://chzzk\.naver\.com/live/(?P<channel_id>[^/?]+)
/// https?://chzzk\.naver\.com/video/(?P<video_id>[^/?]+)
/// https?://chzzk\.naver\.com/clips/(?P<clip_id>[^/?]+)
/// ```
///
/// Channel pages sit at the root under a 32-character hex channel id
/// (`chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683`), which is the same id
/// that appears in `/live/<id>` while that channel is on air. Confirmed against
/// the rendered page: the home grid links channels at the root and streams under
/// `/live/`, using the same id for both.
///
/// The browse routes are in `ChzzkDestination`, measured the same day.
///
/// **Not every root path is a channel id.** The rendered home also linked
/// `/xD87zAlt` — eight non-hex characters at the root. So `isChannelURL` is a
/// sufficient test, not an exhaustive one: it recognises the 32-hex form and
/// says nothing about whatever else the service puts there.
struct ChzzkURLPolicy: Sendable {
    static let homeURL = makeURL(path: "/")

    /// Where the service's own pages live.
    static let contentHost = "chzzk.naver.com"

    /// Naver's account host. Chzzk has no credential form of its own; pressing
    /// its login control leaves for this host and comes back with cookies.
    /// Allowing it is what keeps sign-in in the window, where visionOS Password
    /// AutoFill can offer a saved naver.com password.
    static let signInHost = "nid.naver.com"

    /// Only these two. `naver.com` is a portal — mail, cafés, news, shopping —
    /// and admitting the whole domain would turn a stray link into a browser
    /// session inside a video app. Everything else naver goes to Safari.
    private static let inAppHosts: Set<String> = [contentHost, signInHost]

    /// The first path component of every route that plays video.
    private static let playbackRoots: Set<String> = ["live", "video", "clips"]

    static func makeURL(path: String, queryItems: [URLQueryItem] = []) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = contentHost
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url!
    }

    /// The parameter name was measured, not guessed: the search field carries no
    /// `name` attribute, so typing into the real input and submitting it was the
    /// only way to see what the app routes to. It produced
    /// `/search?query=%EB%A1%A4` for "롤".
    static func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return makeURL(path: "/search", queryItems: [URLQueryItem(name: "query", value: trimmed)])
    }

    /// The query a results page is showing, or nil when this is not one — which
    /// is what lets a search surface tell "no results" from "nothing asked yet".
    static func searchQuery(in url: URL?) -> String? {
        guard let url,
              isContentURL(url),
              url.path.lowercased() == "/search",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let query = items.first(where: { $0.name == "query" })?.value,
              query.isEmpty == false else {
            return nil
        }
        return query
    }

    static func allowsInApp(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return url.absoluteString == "about:blank"
        }
        return inAppHosts.contains(host)
    }

    /// Pages on the service's own host — everything except the detour through
    /// Naver's login.
    static func isContentURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == contentHost
    }

    static func isSignInURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == signInHost
    }

    /// A live stream, a VOD, or a clip. All three carry a non-empty id: bare
    /// `/live` is a route that plays nothing, and treating it as playback would
    /// hide the app's chrome over a page that has no video on it.
    static func isPlaybackURL(_ url: URL) -> Bool {
        guard isContentURL(url) else { return false }
        let parts = pathComponents(of: url)
        guard parts.count >= 2 else { return false }
        return playbackRoots.contains(parts[0])
    }

    /// A channel's own page: a bare 32-character hex id at the root. Anything
    /// else at the root is one of the site's named routes.
    static func isChannelURL(_ url: URL) -> Bool {
        guard isContentURL(url) else { return false }
        let parts = pathComponents(of: url)
        return parts.count == 1 && isChannelID(parts[0])
    }

    static func liveURL(channelID: String) -> URL? {
        guard isChannelID(channelID) else { return nil }
        return makeURL(path: "/live/\(channelID)")
    }

    static func videoURL(videoID: String) -> URL? {
        guard isContentID(videoID) else { return nil }
        return makeURL(path: "/video/\(videoID)")
    }

    static func clipURL(clipID: String) -> URL? {
        guard isContentID(clipID) else { return nil }
        return makeURL(path: "/clips/\(clipID)")
    }

    static func channelURL(channelID: String) -> URL? {
        guard isChannelID(channelID) else { return nil }
        return makeURL(path: "/\(channelID)")
    }

    /// Restoring a page means reopening it unattended on next launch, so two
    /// kinds are refused: Naver's login form, and anything that plays. A
    /// restored live stream would start talking to an empty room.
    static func restorationURL(from url: URL?) -> URL? {
        guard let url,
              isContentURL(url),
              isPlaybackURL(url) == false else {
            return nil
        }
        // A results page is only meaningful with its query, and the query is
        // stripped below — restoring the bare landing would show an empty
        // search for something the viewer never asked again.
        guard url.path.lowercased() != "/search" else { return nil }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    /// `aperture://chzzk`, `aperture://chzzk/live/<id>`, `/video/<id>`,
    /// `/clips/<id>`, `/channel/<id>`.
    ///
    /// Namespaced under a `chzzk` host so it cannot collide with the
    /// unprefixed Netflix routes that shipped first, or with whatever the next
    /// service claims. Ids are validated rather than interpolated: a deep link
    /// is attacker-reachable through Shortcuts and any other app, and an
    /// unchecked component would let it point the window somewhere else on the
    /// host.
    static func chzzkURL(from deepLink: URL) -> URL? {
        guard deepLink.scheme?.lowercased() == "aperture",
              deepLink.host?.lowercased() == "chzzk" else {
            return nil
        }

        let parts = Array(deepLink.pathComponents.dropFirst())
        guard let route = parts.first else { return homeURL }

        let identifier = parts.count > 1 ? parts[1] : ""
        switch route.lowercased() {
        case "live":
            return liveURL(channelID: identifier)
        case "video":
            return videoURL(videoID: identifier)
        case "clips", "clip":
            return clipURL(clipID: identifier)
        case "channel":
            return channelURL(channelID: identifier)
        default:
            return nil
        }
    }

    /// 32 hex characters, lowercase as the service writes them.
    private static func isChannelID(_ value: String) -> Bool {
        value.count == 32 && value.allSatisfy(\.isHexDigit)
    }

    /// Video and clip ids are short and opaque. Rather than pin a format that
    /// has not been measured, this only rejects what could change the URL's
    /// meaning — separators, escapes, traversal — and bounds the length.
    private static func isContentID(_ value: String) -> Bool {
        (1...64).contains(value.count)
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func pathComponents(of url: URL) -> [String] {
        url.path.lowercased().split(separator: "/").map(String.init)
    }
}
