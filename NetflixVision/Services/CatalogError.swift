import Foundation

enum CatalogError: LocalizedError {
    case invalidSampleURL

    var errorDescription: String? {
        switch self {
        case .invalidSampleURL:
            "The sample video stream could not be prepared."
        }
    }
}
