import Foundation

/// The browsing surfaces in Chzzk's own top navigation.
///
/// **Measured signed out on 2026-08-02**, by rendering the page in a WKWebView
/// and reading `header a[href]` — not transcribed from anywhere. What the nav
/// actually served:
///
/// | Label | Path |
/// |---|---|
/// | 치지직 (홈) | `/` |
/// | 전체 방송 | `/lives` |
/// | 인기 클립 | `/clips` |
/// | 카테고리 | `/category` |
/// | 편성표 | `/schedule` |
/// | 팔로잉 | `/following` |
///
/// Search is `/search?query=<encoded>`, established by typing into the real
/// field and submitting it rather than by guessing the parameter name — the
/// input carries no `name` attribute, so the form was the only way to find out.
///
/// Four themed homes (`/home/game/HOME`, `/home/esports/League_of_Legends`,
/// `/home/sports/HOME`, `/home/enterplus/HOME`) and several side routes
/// (`/cheezefarm`, `/partner`, `/lounge`, `/watchparty`) are deliberately left
/// out: they are editorial surfaces rather than ways to browse what is on.
enum ChzzkDestination: String, CaseIterable, Identifiable, Sendable {
    case home
    case lives
    case clips
    case category
    case schedule
    case following

    var id: Self { self }

    var title: String {
        switch self {
        case .home:
            String(localized: "홈")
        case .lives:
            String(localized: "전체 방송")
        case .clips:
            String(localized: "인기 클립")
        case .category:
            String(localized: "카테고리")
        case .schedule:
            String(localized: "편성표")
        case .following:
            String(localized: "팔로잉")
        }
    }

    var systemImage: String {
        switch self {
        case .home:
            "house"
        case .lives:
            "dot.radiowaves.left.and.right"
        case .clips:
            "scissors"
        case .category:
            "square.grid.2x2"
        case .schedule:
            "calendar"
        case .following:
            "heart"
        }
    }

    var path: String {
        switch self {
        case .home:
            "/"
        case .lives:
            "/lives"
        case .clips:
            "/clips"
        case .category:
            "/category"
        case .schedule:
            "/schedule"
        case .following:
            "/following"
        }
    }

    var url: URL {
        ChzzkURLPolicy.makeURL(path: path)
    }

    /// Matches the section rather than the exact page, so a tag filter
    /// (`/lives?tags=lol`) or a category detail
    /// (`/category/GAME/League_of_Legends/lives`) keeps its own tab selected
    /// instead of dropping the selection on a detour.
    func matches(_ url: URL?) -> Bool {
        guard let url, ChzzkURLPolicy.isContentURL(url) else { return false }
        let path = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch self {
        case .home:
            return path.isEmpty
        case .lives:
            return path == "lives"
        case .clips:
            return path == "clips"
        case .category:
            return path == "category" || path.hasPrefix("category/")
        case .schedule:
            return path == "schedule"
        case .following:
            return path == "following"
        }
    }
}
