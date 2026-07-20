import SwiftUI

struct PlaybackInfoView: View {
    let title: CatalogTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title.name)
                .font(.title.bold())

            Text(title.synopsis)
                .font(.body)
                .foregroundStyle(.secondary)

            Text(title.genres.joined(separator: "  •  "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
    }
}
