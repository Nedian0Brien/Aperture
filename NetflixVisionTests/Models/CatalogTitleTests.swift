import Foundation
import Testing
@testable import NetflixVision

struct CatalogTitleTests {
    @Test func searchMatchesTitlesGenresAndDescriptions() async throws {
        let catalog = try await MockCatalogRepository().fetchCatalog()
        let title = try #require(catalog.title(id: "northstar"))

        #expect(title.matches("northstar"))
        #expect(title.matches("SCI-FI"))
        #expect(title.matches("saturn"))
        #expect(title.matches("cooking") == false)
    }

    @Test(arguments: [
        (minutes: 48, expected: "48m"),
        (minutes: 60, expected: "1h 0m"),
        (minutes: 128, expected: "2h 8m")
    ])
    func durationFormatting(values: (minutes: Int, expected: String)) throws {
        let stream = try #require(URL(string: "https://example.com/sample.m3u8"))
        let title = CatalogTitle(
            id: "duration-test",
            name: "Test",
            subtitle: "Test",
            synopsis: "Test",
            year: 2026,
            maturityRating: "PG",
            durationMinutes: values.minutes,
            genres: [],
            badge: nil,
            isNew: false,
            isSpatial: false,
            poster: PosterStyle(primaryHex: "000000", secondaryHex: "FFFFFF", symbolName: "play"),
            streamURL: stream
        )

        #expect(title.formattedDuration == values.expected)
    }
}
