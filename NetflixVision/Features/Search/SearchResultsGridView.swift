import SwiftUI

struct SearchResultsGridView: View {
    let titles: [CatalogTitle]

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: DesignTokens.cardSpacing)],
                alignment: .leading,
                spacing: 28
            ) {
                ForEach(titles) { title in
                    TitleCardView(title: title)
                }
            }
            .padding(46)
        }
        .scrollInputBehavior(.enabled, for: .look)
    }
}
