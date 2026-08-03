import Foundation

enum ChzzkTab: Hashable {
    case search
    case destination(ChzzkDestination)

    init?(matching url: URL?) {
        guard let url, ChzzkURLPolicy.isContentURL(url) else { return nil }

        if url.path.lowercased() == "/search" {
            self = .search
            return
        }

        guard let destination = ChzzkDestination.allCases.first(where: { $0.matches(url) }) else {
            return nil
        }
        self = .destination(destination)
    }
}
