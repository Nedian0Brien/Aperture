import SwiftUI

struct PosterArtworkView: View {
    let title: CatalogTitle
    var compact = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: title.poster.primaryHex), Color(hex: title.poster.secondaryHex)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(.white.opacity(0.08))
                .frame(width: compact ? 160 : 240)
                .offset(x: compact ? 58 : 90, y: compact ? -90 : -140)
                .accessibilityHidden(true)

            VStack(spacing: 18) {
                Image(systemName: title.poster.symbolName)
                    .font(.largeTitle)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white.opacity(0.88))
                    .accessibilityHidden(true)

                Text(title.name.uppercased())
                    .font(compact ? .headline.bold() : .title2.bold())
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .minimumScaleFactor(0.7)

                if compact == false {
                    Text(title.subtitle)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.secondary)
                        .padding(.horizontal, 20)
                }
            }

            if let badge = title.badge {
                Text(badge)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DesignTokens.accent)
                    .clipShape(.capsule)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.name)
    }
}
