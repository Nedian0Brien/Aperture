import SwiftUI

struct ContentRowView: View {
    let section: CatalogSection

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(section.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: DesignTokens.cardSpacing) {
                    ForEach(section.titles) { title in
                        TitleCardView(title: title)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollInputBehavior(.enabled, for: .look)
        }
    }
}
