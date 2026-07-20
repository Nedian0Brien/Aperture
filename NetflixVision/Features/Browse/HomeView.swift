import SwiftUI

struct HomeView: View {
    let catalog: Catalog

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DesignTokens.sectionSpacing) {
                FeaturedTitleView(title: catalog.featured)

                ForEach(catalog.sections) { section in
                    ContentRowView(section: section)
                }
            }
            .padding(.horizontal, DesignTokens.horizontalContentPadding)
            .padding(.vertical, 34)
        }
        .scrollInputBehavior(.enabled, for: .look)
        .navigationTitle("Home")
        .toolbarTitleDisplayMode(.inline)
    }
}
