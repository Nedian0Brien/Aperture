import SwiftUI

struct SearchView: View {
    let catalog: Catalog
    @State private var query = ""

    var body: some View {
        Group {
            if query.isEmpty {
                SearchSuggestionsView(query: $query)
            } else if results.isEmpty {
                ContentUnavailableView.search
            } else {
                SearchResultsGridView(titles: results)
            }
        }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Titles, people and genres")
        .searchToolbarBehavior(.minimize)
    }

    private var results: [CatalogTitle] {
        catalog.allTitles.filter { $0.matches(query) }
    }

}
