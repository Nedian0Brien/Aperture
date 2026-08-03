import Foundation
import Testing
@testable import Aperture

struct ChzzkDestinationTests {
    /// The paths measured off the live nav on 2026-08-02. If one of these
    /// changes, this is where it shows up.
    @Test
    func destinationsPointAtTheMeasuredPaths() {
        #expect(ChzzkDestination.home.url.absoluteString == "https://chzzk.naver.com/")
        #expect(ChzzkDestination.lives.url.absoluteString == "https://chzzk.naver.com/lives")
        #expect(ChzzkDestination.clips.url.absoluteString == "https://chzzk.naver.com/clips")
        #expect(ChzzkDestination.category.url.absoluteString == "https://chzzk.naver.com/category")
        #expect(ChzzkDestination.schedule.url.absoluteString == "https://chzzk.naver.com/schedule")
        #expect(ChzzkDestination.following.url.absoluteString == "https://chzzk.naver.com/following")
    }

    @Test(arguments: ChzzkDestination.allCases)
    func eachDestinationMatchesItsOwnURL(_ destination: ChzzkDestination) {
        #expect(destination.matches(destination.url))
        let others = ChzzkDestination.allCases.filter { $0 != destination }
        #expect(others.allSatisfy { $0.matches(destination.url) == false })
    }

    /// A tag filter and a category detail are still that section, so the tab
    /// stays selected rather than dropping out on a detour.
    @Test
    func staysSelectedThroughFiltersAndDetails() throws {
        let categoryDetail = try #require(URL(string: "https://chzzk.naver.com/category/GAME/League_of_Legends/lives"))
        #expect(ChzzkDestination.category.matches(categoryDetail))
        #expect(ChzzkDestination.lives.matches(categoryDetail) == false)

        // `/lives?tags=lol` is the lives section with a filter on it.
        let tagged = try #require(URL(string: "https://chzzk.naver.com/lives?tags=lol"))
        #expect(ChzzkDestination.lives.matches(tagged))
    }

    /// A stream and a channel page belong to no section — the nearest tab keeps
    /// hosting instead.
    @Test(arguments: [
        "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683",
        "https://chzzk.naver.com/fd91ae67d83bd43ea9ea3322eb055683",
        "https://chzzk.naver.com/cheezefarm",
        "https://nid.naver.com/nidlogin.login"
    ])
    func detoursMatchNoDestination(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(ChzzkDestination.allCases.allSatisfy { $0.matches(url) == false })
        #expect(ChzzkTab(matching: url) == nil)
    }

    @Test
    func tabsResolveFromURLs() throws {
        #expect(ChzzkTab(matching: ChzzkDestination.lives.url) == .destination(.lives))
        #expect(ChzzkTab(matching: URL(string: "https://chzzk.naver.com/search?query=%EB%A1%A4")) == .search)
        #expect(ChzzkTab(matching: nil) == nil)
    }

    // MARK: - Search
    //
    // `query` was established by typing into the real field and submitting it:
    // the input carries no `name` attribute, so the form was the only source.

    @Test
    func buildsEncodedSearchURLs() {
        let url = ChzzkURLPolicy.searchURL(for: "  롤  ")
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        #expect(components?.path == "/search")
        #expect(components?.queryItems?.first?.name == "query")
        #expect(components?.queryItems?.first?.value == "롤")
        #expect(url?.absoluteString == "https://chzzk.naver.com/search?query=%EB%A1%A4")
        #expect(ChzzkURLPolicy.searchURL(for: "   ") == nil)
    }

    @Test
    func readsBackTheQueryItIsShowing() throws {
        let results = try #require(URL(string: "https://chzzk.naver.com/search?query=%EB%A1%A4"))
        #expect(ChzzkURLPolicy.searchQuery(in: results) == "롤")
        #expect(ChzzkURLPolicy.searchQuery(in: URL(string: "https://chzzk.naver.com/search")) == nil)
        #expect(ChzzkURLPolicy.searchQuery(in: ChzzkDestination.lives.url) == nil)
        #expect(ChzzkURLPolicy.searchQuery(in: nil) == nil)
    }

    /// Restoring a results page without its query would show an empty search
    /// for something nobody asked again.
    @Test
    func doesNotRestoreSearchResults() throws {
        let results = try #require(URL(string: "https://chzzk.naver.com/search?query=%EB%A1%A4"))
        #expect(ChzzkURLPolicy.restorationURL(from: results) == nil)
        // A browse section is worth coming back to.
        #expect(ChzzkURLPolicy.restorationURL(from: ChzzkDestination.lives.url) == ChzzkDestination.lives.url)
    }
}
