import Foundation
import Testing
@testable import Aperture

struct StreamingServiceTests {
    /// The point of the seam: no two services may claim the same URL, or
    /// `owning(_:)` would resolve by declaration order and a link would open in
    /// whichever case happened to be listed first.
    @Test(arguments: [
        "https://www.netflix.com/browse",
        "https://www.netflix.com/watch/81234567",
        "https://chzzk.naver.com/live/fd91ae67d83bd43ea9ea3322eb055683",
        "https://nid.naver.com/nidlogin.login"
    ])
    func exactlyOneServiceClaimsEachURL(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        let claimants = StreamingService.allCases.filter { $0.allowsInApp(url) }
        #expect(claimants.count == 1)
    }

    @Test
    func routesURLsToTheirOwnService() throws {
        #expect(StreamingService.owning(URL(string: "https://www.netflix.com/browse")!) == .netflix)
        #expect(StreamingService.owning(URL(string: "https://chzzk.naver.com/")!) == .chzzk)
        #expect(StreamingService.owning(URL(string: "https://nid.naver.com/nidlogin.login")!) == .chzzk)
        #expect(StreamingService.owning(URL(string: "https://example.com/")!) == nil)
    }

    @Test
    func readsPlaybackRoutesThroughEachServicesOwnPolicy() {
        #expect(StreamingService.netflix.isPlaybackURL(URL(string: "https://www.netflix.com/watch/81234567")!))
        #expect(StreamingService.netflix.isPlaybackURL(URL(string: "https://chzzk.naver.com/live/abc")!) == false)
        #expect(StreamingService.chzzk.isPlaybackURL(URL(string: "https://chzzk.naver.com/video/1234567")!))
        #expect(StreamingService.chzzk.isPlaybackURL(URL(string: "https://www.netflix.com/watch/81234567")!) == false)
    }

    @Test
    func resolvesDeepLinksToTheServiceThatOwnsThem() throws {
        let netflix = try #require(StreamingService.resolvingDeepLink(URL(string: "aperture://my-list")!))
        #expect(netflix.service == .netflix)
        #expect(netflix.url == NetflixDestination.myList.url)

        let chzzk = try #require(
            StreamingService.resolvingDeepLink(URL(string: "aperture://chzzk/live/fd91ae67d83bd43ea9ea3322eb055683")!)
        )
        #expect(chzzk.service == .chzzk)
        #expect(chzzk.url.path == "/live/fd91ae67d83bd43ea9ea3322eb055683")

        #expect(StreamingService.resolvingDeepLink(URL(string: "aperture://nonsense")!) == nil)
        #expect(StreamingService.resolvingDeepLink(URL(string: "https://chzzk.naver.com/")!) == nil)
    }

    /// Each service's home has to be a URL that service will actually admit —
    /// otherwise the session's first navigation is cancelled by its own policy
    /// and the window never commits a page.
    @Test(arguments: StreamingService.allCases)
    func eachHomeIsAdmittedByItsOwnService(_ service: StreamingService) {
        #expect(service.allowsInApp(service.homeURL))
        #expect(service.isPlaybackURL(service.homeURL) == false)
    }

    /// Raw values are the persistence key for the selected service, so they are
    /// part of the app's stored state and may not be renamed casually.
    @Test
    func rawValuesAreStable() {
        #expect(StreamingService.netflix.rawValue == "netflix")
        #expect(StreamingService.chzzk.rawValue == "chzzk")
        #expect(StreamingService.youtube.rawValue == "youtube")
        #expect(StreamingService(rawValue: "netflix") == .netflix)
        #expect(StreamingService(rawValue: "youtube") == .youtube)
        // A stored value from a build that had a service this one does not
        // falls back rather than crashing — `RootView` reads it with a
        // `?? .netflix`. Named after nothing, so adding a real service cannot
        // turn this assertion stale the way "youtube" did.
        #expect(StreamingService(rawValue: "notaservice") == nil)
    }
}
