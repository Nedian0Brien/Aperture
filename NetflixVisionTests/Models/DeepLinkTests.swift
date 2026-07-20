import Foundation
import Testing
@testable import NetflixVision

struct DeepLinkTests {
    @Test func titleURLParsesIdentifier() throws {
        let url = try #require(URL(string: "netflixvision://title/northstar"))
        let deepLink = try #require(DeepLink(url: url))

        #expect(deepLink.titleID == "northstar")
    }

    @Test(arguments: [
        "https://example.com/title/northstar",
        "netflixvision://profile/boris",
        "netflixvision://title/"
    ])
    func unrelatedURLsAreRejected(value: String) throws {
        let url = try #require(URL(string: value))
        #expect(DeepLink(url: url) == nil)
    }
}
