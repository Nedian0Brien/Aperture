protocol CatalogRepository: Sendable {
    func fetchCatalog() async throws -> Catalog
}
