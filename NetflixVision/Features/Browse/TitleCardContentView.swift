import SwiftUI

struct TitleCardContentView: View {
    let title: CatalogTitle
    let progress: PlaybackProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PosterArtworkView(title: title, compact: true)
                .frame(width: DesignTokens.posterWidth, height: DesignTokens.posterHeight)
                .clipShape(.rect(cornerRadius: DesignTokens.cardCornerRadius))
                .overlay(alignment: .bottom) {
                    if let progress, progress.fraction > 0.01 {
                        ProgressView(value: progress.fraction)
                            .tint(DesignTokens.accent)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                            .accessibilityLabel("Watched progress")
                            .accessibilityValue(Text(progress.fraction, format: .percent))
                    }
                }

            Text(title.name)
                .font(.headline)
                .lineLimit(1)

            Text(title.genres.prefix(2).joined(separator: " • "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: DesignTokens.posterWidth, alignment: .leading)
    }
}
