import Foundation

/// The seam between the app's shell and the site it is wrapping.
///
/// Aperture's shell — one persistent `WKWebView`, the navigation policy around
/// it, restoration, deep links — is not Netflix-specific. Everything that *is*
/// Netflix-specific (its catalogue reader, its profile chooser, its player
/// bridge) stays behind `NetflixURLPolicy` and friends; this enum only carries
/// the handful of questions the shell has to ask before it knows whether a URL
/// belongs in the window at all.
///
/// **Adding a service:** add a case, add a `<Name>URLPolicy` next to
/// `ChzzkURLPolicy`, and answer the switches below. Nothing else in the shell
/// should need to know the case exists. The switches are deliberately
/// exhaustive (no `default:`) so a new case fails to compile until every
/// question is answered.
enum StreamingService: String, CaseIterable, Identifiable, Sendable {
    case netflix
    case chzzk
    case youtube

    var id: Self { self }

    var displayName: String {
        switch self {
        case .netflix:
            "Netflix"
        case .chzzk:
            // The service brands itself in Hangul everywhere including its own
            // logotype; "Chzzk" is the romanisation used in its URL only.
            "치지직"
        case .youtube:
            "YouTube"
        }
    }

    /// Where a session for this service starts when there is nothing to restore.
    var homeURL: URL {
        switch self {
        case .netflix:
            NetflixURLPolicy.homeURL
        case .chzzk:
            ChzzkURLPolicy.homeURL
        case .youtube:
            YouTubeURLPolicy.homeURL
        }
    }

    /// Whether a main-frame navigation to `url` stays in the window. Anything
    /// that answers `false` is handed to Safari instead.
    func allowsInApp(_ url: URL) -> Bool {
        switch self {
        case .netflix:
            NetflixURLPolicy.allowsInApp(url)
        case .chzzk:
            ChzzkURLPolicy.allowsInApp(url)
        case .youtube:
            YouTubeURLPolicy.allowsInApp(url)
        }
    }

    /// Whether `url` is a page that plays video, which is what hides the app's
    /// chrome and lets the window take the picture's shape.
    func isPlaybackURL(_ url: URL) -> Bool {
        switch self {
        case .netflix:
            NetflixURLPolicy.isWatchPlaybackURL(url)
        case .chzzk:
            ChzzkURLPolicy.isPlaybackURL(url)
        case .youtube:
            YouTubeURLPolicy.isPlaybackURL(url)
        }
    }

    /// Whether `url` is the service's own credential form. The app never
    /// handles credentials: these pages are shown as the site rendered them so
    /// Password AutoFill can offer a saved password for that domain.
    func isSignInURL(_ url: URL) -> Bool {
        switch self {
        case .netflix:
            NetflixURLPolicy.isAuthenticationURL(url)
        case .chzzk:
            ChzzkURLPolicy.isSignInURL(url)
        case .youtube:
            YouTubeURLPolicy.isSignInURL(url)
        }
    }

    /// The URL worth reopening on next launch, or nil when the current page is
    /// one a viewer should not be dropped back into — a credential form, or a
    /// video that would start playing itself.
    func restorationURL(from url: URL?) -> URL? {
        switch self {
        case .netflix:
            NetflixURLPolicy.restorationURL(from: url)
        case .chzzk:
            ChzzkURLPolicy.restorationURL(from: url)
        case .youtube:
            YouTubeURLPolicy.restorationURL(from: url)
        }
    }

    /// Resolves an `aperture://` deep link, or nil when it is not this
    /// service's link. Netflix owns the unprefixed routes (`aperture://home`)
    /// that shipped before there was more than one service; every service
    /// added since is namespaced (`aperture://chzzk/live/<id>`).
    func deepLinkURL(from deepLink: URL) -> URL? {
        switch self {
        case .netflix:
            NetflixURLPolicy.netflixURL(from: deepLink)
        case .chzzk:
            ChzzkURLPolicy.chzzkURL(from: deepLink)
        case .youtube:
            YouTubeURLPolicy.youtubeURL(from: deepLink)
        }
    }

    /// The service a URL belongs to, or nil when no service claims it — which
    /// is the shell's cue to hand it to Safari.
    static func owning(_ url: URL) -> StreamingService? {
        allCases.first { $0.allowsInApp(url) }
    }

    /// The service a deep link addresses, or nil when none recognises it.
    static func resolvingDeepLink(_ deepLink: URL) -> (service: StreamingService, url: URL)? {
        for service in allCases {
            if let url = service.deepLinkURL(from: deepLink) {
                return (service, url)
            }
        }
        return nil
    }
}
