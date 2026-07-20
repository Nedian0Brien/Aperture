struct Catalog: Sendable {
    let featured: CatalogTitle
    let sections: [CatalogSection]

    var allTitles: [CatalogTitle] {
        var seen = Set<String>()
        return ([featured] + sections.flatMap(\.titles)).filter { seen.insert($0.id).inserted }
    }

    func title(id: String) -> CatalogTitle? {
        allTitles.first { $0.id == id }
    }
}
