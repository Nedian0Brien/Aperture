import Foundation

struct DeepLink: Equatable, Sendable {
    let titleID: String

    init?(url: URL) {
        guard url.scheme == "netflixvision", url.host == "title" else { return nil }
        let identifier = url.pathComponents.dropFirst().first ?? ""
        guard identifier.isEmpty == false else { return nil }
        titleID = identifier
    }
}
