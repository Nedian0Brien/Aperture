import Foundation

struct CatalogTitle: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let synopsis: String
    let year: Int
    let maturityRating: String
    let durationMinutes: Int
    let genres: [String]
    let badge: String?
    let isNew: Bool
    let isSpatial: Bool
    let poster: PosterStyle
    let streamURL: URL
    var playbackFeatures = PlaybackFeatures()

    var formattedDuration: String {
        let hours = durationMinutes / 60
        let minutes = durationMinutes % 60
        return hours == 0 ? "\(minutes)m" : "\(hours)h \(minutes)m"
    }

    func matches(_ query: String) -> Bool {
        let searchableText = ([name, subtitle, synopsis] + genres).joined(separator: " ")
        return searchableText.localizedStandardContains(query)
    }
}
