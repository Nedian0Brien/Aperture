import Foundation

struct MockCatalogRepository: CatalogRepository {
    func fetchCatalog() async throws -> Catalog {
        try Task.checkCancellation()

        guard let defaultStream = URL(
            string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8"
        ), let lightweightStream = URL(
            string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8"
        ), let spatialStream = URL(
            string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/historic_planet_content_2023-10-26-3d-video/main.m3u8"
        ) else {
            throw CatalogError.invalidSampleURL
        }

        let northstar = CatalogTitle(
            id: "northstar",
            name: "NORTHSTAR",
            subtitle: "A Netflix Vision Preview",
            synopsis: "When a silent signal appears beyond Saturn, a mission specialist must decide whether it is a warning or an invitation.",
            year: 2026,
            maturityRating: "12",
            durationMinutes: 128,
            genres: ["Sci-Fi", "Drama", "Mystery"],
            badge: "VISION PREVIEW",
            isNew: true,
            isSpatial: false,
            poster: PosterStyle(primaryHex: "040711", secondaryHex: "3256A8", symbolName: "sparkles"),
            streamURL: defaultStream,
            playbackFeatures: PlaybackFeatures(
                introEndSeconds: 30,
                supportsSpatialAudio: true
            )
        )

        let titles = [
            northstar,
            CatalogTitle(
                id: "glass-horizon",
                name: "Glass Horizon",
                subtitle: "The future is closer than it appears",
                synopsis: "A climate architect discovers that the city she designed is hiding an impossible second skyline.",
                year: 2026,
                maturityRating: "15",
                durationMinutes: 114,
                genres: ["Sci-Fi", "Thriller"],
                badge: "NEW",
                isNew: true,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "112B35", secondaryHex: "4BC6B9", symbolName: "building.2.crop.circle"),
                streamURL: defaultStream,
                playbackFeatures: PlaybackFeatures(supportsSpatialAudio: true)
            ),
            CatalogTitle(
                id: "blue-hour",
                name: "Blue Hour",
                subtitle: "Every city has one honest minute",
                synopsis: "Four strangers cross paths in London during the brief hour when every secret seems ready to surface.",
                year: 2025,
                maturityRating: "12",
                durationMinutes: 101,
                genres: ["Drama", "Romance"],
                badge: "TOP 10",
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "082E4D", secondaryHex: "4F93CE", symbolName: "moon.stars.fill"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "last-signal",
                name: "The Last Signal",
                subtitle: "Some messages arrive too late",
                synopsis: "An isolated radio operator receives tomorrow's emergency broadcasts and has one night to change their outcome.",
                year: 2026,
                maturityRating: "15",
                durationMinutes: 118,
                genres: ["Thriller", "Mystery"],
                badge: "NEW",
                isNew: true,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "180B16", secondaryHex: "A13756", symbolName: "waveform.path.ecg"),
                streamURL: defaultStream,
                playbackFeatures: PlaybackFeatures(supportsSpatialAudio: true)
            ),
            CatalogTitle(
                id: "quiet-atlas",
                name: "The Quiet Atlas",
                subtitle: "A journey measured in memories",
                synopsis: "A cartographer follows a hand-drawn map through communities that have disappeared from every official record.",
                year: 2024,
                maturityRating: "PG",
                durationMinutes: 96,
                genres: ["Documentary", "Travel"],
                badge: nil,
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "20352A", secondaryHex: "C79254", symbolName: "map.fill"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "red-room",
                name: "The Red Room",
                subtitle: "Nothing stays off the record",
                synopsis: "A political interviewer enters a studio where every answer subtly changes the world outside.",
                year: 2025,
                maturityRating: "15",
                durationMinutes: 52,
                genres: ["Drama", "Limited Series"],
                badge: "6 EPISODES",
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "210202", secondaryHex: "C71F37", symbolName: "record.circle"),
                streamURL: defaultStream,
                playbackFeatures: PlaybackFeatures(supportsSpatialAudio: true)
            ),
            CatalogTitle(
                id: "wild-current",
                name: "Wild Current",
                subtitle: "Follow the water home",
                synopsis: "A sweeping natural-history series follows one current across oceans, weather systems and generations of wildlife.",
                year: 2026,
                maturityRating: "PG",
                durationMinutes: 48,
                genres: ["Nature", "Documentary"],
                badge: "SPATIAL SAMPLE",
                isNew: true,
                isSpatial: true,
                poster: PosterStyle(primaryHex: "062A34", secondaryHex: "2A94A6", symbolName: "water.waves"),
                streamURL: spatialStream
            ),
            CatalogTitle(
                id: "afterlight",
                name: "Afterlight",
                subtitle: "The night remembers",
                synopsis: "A photographer begins finding images of places she has never visited, all taken one day in the future.",
                year: 2025,
                maturityRating: "12",
                durationMinutes: 109,
                genres: ["Mystery", "Drama"],
                badge: nil,
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "281B36", secondaryHex: "A774C4", symbolName: "camera.aperture"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "parallel-kitchen",
                name: "The Parallel Kitchen",
                subtitle: "Every recipe opens another door",
                synopsis: "Two chefs in different decades discover that their kitchens share the same midnight service.",
                year: 2026,
                maturityRating: "PG",
                durationMinutes: 42,
                genres: ["Comedy", "Food", "Series"],
                badge: "NEW EPISODE",
                isNew: true,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "3D1D0D", secondaryHex: "E59045", symbolName: "fork.knife"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "zero-daylight",
                name: "Zero Daylight",
                subtitle: "The longest night starts now",
                synopsis: "An orbital engineer races a cascading systems failure as the station enters permanent eclipse.",
                year: 2025,
                maturityRating: "15",
                durationMinutes: 121,
                genres: ["Sci-Fi", "Action"],
                badge: "TOP 10",
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "090909", secondaryHex: "C84224", symbolName: "sun.horizon.fill"),
                streamURL: defaultStream,
                playbackFeatures: PlaybackFeatures(supportsSpatialAudio: true)
            ),
            CatalogTitle(
                id: "tiny-giants",
                name: "Tiny Giants",
                subtitle: "Small lives. Vast worlds.",
                synopsis: "Macro photography reveals the ingenious daily lives of the smallest creatures in the forest.",
                year: 2024,
                maturityRating: "U",
                durationMinutes: 44,
                genres: ["Nature", "Family", "Documentary"],
                badge: nil,
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "183518", secondaryHex: "9CB858", symbolName: "leaf.fill"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "paper-cities",
                name: "Paper Cities",
                subtitle: "Build somewhere impossible",
                synopsis: "The world's most inventive paper artists construct a city that comes alive after the gallery closes.",
                year: 2026,
                maturityRating: "U",
                durationMinutes: 88,
                genres: ["Family", "Animation"],
                badge: "NEW",
                isNew: true,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "21324A", secondaryHex: "E6C35C", symbolName: "building.columns.fill"),
                streamURL: lightweightStream
            ),
            CatalogTitle(
                id: "second-orbit",
                name: "Second Orbit",
                subtitle: "Home looks different from here",
                synopsis: "A veteran astronaut returns to orbit to solve the mystery that ended her first mission.",
                year: 2024,
                maturityRating: "12",
                durationMinutes: 132,
                genres: ["Sci-Fi", "Adventure"],
                badge: nil,
                isNew: false,
                isSpatial: false,
                poster: PosterStyle(primaryHex: "070E21", secondaryHex: "596EBD", symbolName: "globe.americas.fill"),
                streamURL: defaultStream,
                playbackFeatures: PlaybackFeatures(supportsSpatialAudio: true)
            )
        ]

        let titleByID = Dictionary(uniqueKeysWithValues: titles.map { ($0.id, $0) })

        func selectedTitles(withIDs ids: [String]) -> [CatalogTitle] {
            ids.compactMap { titleByID[$0] }
        }

        return Catalog(
            featured: northstar,
            sections: [
                CatalogSection(
                    id: "trending",
                    title: "Trending Now",
                    titles: selectedTitles(withIDs: ["glass-horizon", "blue-hour", "last-signal", "red-room", "zero-daylight", "parallel-kitchen"])
                ),
                CatalogSection(
                    id: "vision",
                    title: "Made for a Bigger Screen",
                    titles: selectedTitles(withIDs: ["northstar", "wild-current", "second-orbit", "tiny-giants", "paper-cities"])
                ),
                CatalogSection(
                    id: "acclaimed",
                    title: "Critically Acclaimed",
                    titles: selectedTitles(withIDs: ["quiet-atlas", "afterlight", "blue-hour", "tiny-giants", "glass-horizon"])
                ),
                CatalogSection(
                    id: "scifi",
                    title: "Science Fiction",
                    titles: selectedTitles(withIDs: ["northstar", "glass-horizon", "zero-daylight", "second-orbit", "last-signal"])
                )
            ]
        )
    }
}
