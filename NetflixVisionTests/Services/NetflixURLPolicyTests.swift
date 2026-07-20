import Foundation
import Testing
@testable import NetflixVision

struct NetflixURLPolicyTests {
    @Test
    func allowsNetflixHTTPSHostsOnly() {
        #expect(NetflixURLPolicy.allowsInApp(URL(string: "https://www.netflix.com/browse")!))
        #expect(NetflixURLPolicy.allowsInApp(URL(string: "https://account.netflix.com/account")!))
        #expect(NetflixURLPolicy.allowsInApp(URL(string: "http://www.netflix.com/browse")!) == false)
        #expect(NetflixURLPolicy.allowsInApp(URL(string: "https://netflix.com.example.org/browse")!) == false)
    }

    @Test(arguments: [
        "https://www.netflix.com/watch",
        "https://www.netflix.com/watch/81234567",
        "https://netflix.com/watch/81234567?trackId=123"
    ])
    func identifiesNetflixWatchPlaybackRoutes(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(NetflixURLPolicy.isWatchPlaybackURL(url))
    }

    @Test(arguments: [
        "https://www.netflix.com/browse",
        "https://www.netflix.com/watching/81234567",
        "https://example.com/watch/81234567",
        "http://www.netflix.com/watch/81234567"
    ])
    func doesNotMistakeOtherRoutesForNetflixPlayback(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(NetflixURLPolicy.isWatchPlaybackURL(url) == false)
    }

    @Test
    func restorationStripsQueriesAndRejectsSensitiveRoutes() {
        let browse = URL(string: "https://www.netflix.com/browse?jbv=123#details")!
        #expect(NetflixURLPolicy.restorationURL(from: browse)?.absoluteString == "https://www.netflix.com/browse")

        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/login")!) == nil)
        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/account")!) == nil)
        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/watch/81234567")!) == nil)
        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/gb/login")!) == nil)
        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/it-en/signup")!) == nil)
        #expect(NetflixURLPolicy.restorationURL(from: URL(string: "https://www.netflix.com/gb/")!) == nil)
    }

    @Test(arguments: [
        "https://www.netflix.com/",
        "https://www.netflix.com/gb/",
        "https://www.netflix.com/it-en",
        "https://www.netflix.com/login",
        "https://www.netflix.com/gb/login",
        "https://www.netflix.com/gb/LoginHelp",
        "https://www.netflix.com/it-en/signup",
        "https://www.netflix.com/signup/planform"
    ])
    func identifiesSignedOutSurfaces(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(NetflixURLPolicy.isSignedOutURL(url))
    }

    @Test(arguments: [
        "https://www.netflix.com/browse",
        "https://www.netflix.com/search?q=alien",
        "https://www.netflix.com/latest",
        "https://www.netflix.com/title/81234567",
        "https://www.netflix.com/watch/81234567",
        "https://www.netflix.com/browse/my-list",
        "https://example.com/gb/login"
    ])
    func doesNotMistakeSignedInSurfacesForSignedOut(_ urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(NetflixURLPolicy.isSignedOutURL(url) == false)
    }

    @Test
    func distinguishesMarketingFromAuthenticationSurfaces() {
        #expect(NetflixURLPolicy.isMarketingURL(URL(string: "https://www.netflix.com/gb/")!))
        #expect(NetflixURLPolicy.isMarketingURL(URL(string: "https://www.netflix.com/gb/login")!) == false)
        #expect(NetflixURLPolicy.isAuthenticationURL(URL(string: "https://www.netflix.com/gb/login")!))
        #expect(NetflixURLPolicy.isAuthenticationURL(URL(string: "https://www.netflix.com/gb/")!) == false)
    }

    @Test
    func buildsEncodedSearchURLs() {
        let url = NetflixURLPolicy.searchURL(for: "  science fiction & fantasy  ")
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        #expect(components?.path == "/search")
        #expect(components?.queryItems?.first?.value == "science fiction & fantasy")
        #expect(NetflixURLPolicy.searchURL(for: "   ") == nil)
    }

    @Test
    func mapsSafeDeepLinks() {
        #expect(
            NetflixURLPolicy.netflixURL(from: URL(string: "netflixvision://my-list")!)
                == NetflixDestination.myList.url
        )
        #expect(
            NetflixURLPolicy.netflixURL(from: URL(string: "netflixvision://watch/81234567")!)?.path
                == "/watch/81234567"
        )
        #expect(NetflixURLPolicy.netflixURL(from: URL(string: "netflixvision://watch/not-a-title")!) == nil)
        #expect(
            NetflixURLPolicy.netflixURL(from: URL(string: "netflixvision://search")!)
                == NetflixURLPolicy.searchLandingURL
        )
        #expect(
            NetflixURLPolicy.netflixURL(from: URL(string: "netflixvision://search?q=alien")!)?.query()
                == "q=alien"
        )
    }
}
