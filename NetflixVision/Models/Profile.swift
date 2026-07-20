import Foundation

struct Profile: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let initials: String
    let primaryHex: String
    let secondaryHex: String
    let isKids: Bool
}
