import SwiftUI

struct TitleSynopsisView: View {
    let title: CatalogTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title.synopsis)
                .font(.title3)
            Text(title.genres.joined(separator: "  •  "))
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }
}
