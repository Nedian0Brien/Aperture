import Foundation

/// The browsing surfaces the native feed draws.
///
/// Four routes, and they are **not one markup**. Measured signed in on
/// 2026-08-02, counting what `ytInitialData` actually served:
///
/// | Route | Container | Item |
/// |---|---|---|
/// | `/` | `richGridRenderer` | `lockupViewModel` ×22 |
/// | `/feed/subscriptions` | `richGridRenderer` | `lockupViewModel` ×100 |
/// | `/feed/history` | `sectionListRenderer` | `lockupViewModel` ×98 + `shortsLockupViewModel` ×99 |
/// | `/playlist?list=WL` | `sectionListRenderer` | `playlistVideoRenderer` ×100 |
///
/// Three shapes across four routes, which is the same trap Netflix set with
/// three list markups across six tabs. `YouTubeCatalogReader` therefore tries
/// each in turn rather than choosing by path — which serves which is YouTube's
/// to change, and it is visibly mid-migration from Polymer `ytd-*` renderers to
/// Lit `*ViewModel` ones.
enum YouTubeDestination: String, CaseIterable, Identifiable, Sendable {
    case home
    case subscriptions
    case shorts
    case history
    case watchLater

    var id: Self { self }

    var title: String {
        switch self {
        case .home:
            String(localized: "홈")
        case .subscriptions:
            String(localized: "구독")
        case .shorts:
            String(localized: "Shorts")
        case .history:
            String(localized: "시청 기록")
        case .watchLater:
            String(localized: "나중에 볼 동영상")
        }
    }

    var systemImage: String {
        switch self {
        case .home:
            "house"
        case .subscriptions:
            "rectangle.stack.badge.play"
        case .shorts:
            "rectangle.portrait.on.rectangle.portrait"
        case .history:
            "clock.arrow.circlepath"
        case .watchLater:
            "bookmark"
        }
    }

    var url: URL {
        switch self {
        case .home:
            YouTubeURLPolicy.homeURL
        case .subscriptions:
            YouTubeURLPolicy.subscriptionsURL
        case .shorts:
            // YouTube's own Shorts route. It is a vertical pager rather than a
            // grid, so the feed reader treats what it finds there the same way
            // it treats a Shorts shelf on the home page.
            YouTubeURLPolicy.makeURL(path: "/shorts")
        case .history:
            YouTubeURLPolicy.historyURL
        case .watchLater:
            YouTubeURLPolicy.watchLaterURL
        }
    }

    /// Whether the route's tiles are Shorts. The grid draws these portrait —
    /// measured 720×1280 on a Shorts player against 720×404 landscape artwork
    /// on a feed tile — and one tile shape will not do, exactly as it did not
    /// for Netflix's ranked rows.
    var isShortsOnly: Bool { self == .shorts }

    func matches(_ url: URL?) -> Bool {
        guard let url, YouTubeURLPolicy.allowsInApp(url) else { return false }
        let path = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch self {
        case .home:
            return path.isEmpty
        case .subscriptions:
            return path == "feed/subscriptions"
        case .shorts:
            return path == "shorts"
        case .history:
            return path == "feed/history"
        case .watchLater:
            return path == "playlist" && YouTubeURLPolicy.playlistID(from: url) == "WL"
        }
    }
}
