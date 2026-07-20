import SwiftUI

struct TitleMetadataView: View {
    let title: CatalogTitle

    var body: some View {
        HStack(spacing: 14) {
            Text(title.year, format: .number.grouping(.never))
            Text(title.maturityRating)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.secondary.opacity(0.18))
                .clipShape(.rect(cornerRadius: 6))
            Text(title.formattedDuration)
            if title.isSpatial {
                Label("3D sample", systemImage: "view.3d")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}
