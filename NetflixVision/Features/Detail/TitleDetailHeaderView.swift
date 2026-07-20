import SwiftUI

struct TitleDetailHeaderView: View {
    @Environment(AppSession.self) private var session
    let title: CatalogTitle

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 36) {
                poster
                details
            }
            .frame(minWidth: 760, alignment: .leading)

            VStack(alignment: .leading, spacing: 28) {
                poster
                details
            }
        }
    }

    private var poster: some View {
        PosterArtworkView(title: title)
            .aspectRatio(2 / 3, contentMode: .fit)
            .frame(maxWidth: 300)
            .clipShape(.rect(cornerRadius: 28))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let badge = title.badge {
                Text(badge)
                    .font(.subheadline.bold())
                    .foregroundStyle(DesignTokens.accent)
            }

            Text(title.name)
                .font(.largeTitle.bold())

            Text(title.subtitle)
                .font(.title2)
                .foregroundStyle(.secondary)

            if let progress = session.library.progress(for: title), progress.fraction > 0.01 {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: progress.fraction)
                        .tint(DesignTokens.accent)
                        .accessibilityLabel("Watched progress")
                        .accessibilityValue(Text(progress.fraction, format: .percent))
                    Text("\(Int(progress.fraction * 100))% watched")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 360)
            }
        }
        .padding(.bottom, 16)
        .frame(maxWidth: 520, alignment: .leading)
    }
}
