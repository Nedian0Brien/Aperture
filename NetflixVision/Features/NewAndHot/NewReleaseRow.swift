import SwiftUI

struct NewReleaseRow: View {
    let title: CatalogTitle

    var body: some View {
        NavigationLink(value: title) {
            HStack(spacing: 28) {
                PosterArtworkView(title: title, compact: true)
                    .frame(width: 260, height: 170)
                    .clipShape(.rect(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 12) {
                    if let badge = title.badge {
                        Text(badge)
                            .font(.subheadline.bold())
                            .foregroundStyle(DesignTokens.accent)
                    }
                    Text(title.name)
                        .font(.title2.bold())
                    Text(title.synopsis)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Text(title.genres.joined(separator: " • "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 20)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect()
        .accessibilityLabel(title.name)
        .accessibilityHint("Opens title details")
    }
}
