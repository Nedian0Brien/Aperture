struct CatalogSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let titles: [CatalogTitle]
}
