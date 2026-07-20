import SwiftUI

struct NewAndHotView: View {
    let catalog: Catalog

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                ForEach(newTitles) { title in
                    NewReleaseRow(title: title)
                }
            }
            .padding(46)
        }
        .scrollInputBehavior(.enabled, for: .look)
        .navigationTitle("New & Hot")
    }

    private var newTitles: [CatalogTitle] {
        catalog.allTitles.filter(\.isNew)
    }
}
