import SwiftUI

struct FeaturedTitleView: View {
    @Environment(AppSession.self) private var session
    let title: CatalogTitle

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(hex: title.poster.primaryHex), Color(hex: title.poster.secondaryHex)],
                startPoint: .leading,
                endPoint: .trailing
            )

            Image(systemName: title.poster.symbolName)
                .font(.system(.largeTitle, design: .rounded).scaled(by: 4))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(0.12))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, 120)
                .accessibilityHidden(true)

            LinearGradient(
                colors: [.black.opacity(0.72), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(alignment: .leading, spacing: 18) {
                if let badge = title.badge {
                    Text(badge)
                        .font(.subheadline.bold())
                        .foregroundStyle(DesignTokens.accent)
                }

                Text(title.name)
                    .font(.largeTitle.bold())

                Text(title.subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)

                Text(title.synopsis)
                    .font(.body)
                    .lineLimit(3)
                    .frame(maxWidth: 570, alignment: .leading)

                HStack(spacing: 14) {
                    Button(playLabel, systemImage: "play.fill", action: play)
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)

                    NavigationLink(value: title) {
                        Label("More Info", systemImage: "info.circle")
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .padding(46)
        }
        .frame(minHeight: 430, idealHeight: 470)
        .clipShape(.rect(cornerRadius: 34))
        .accessibilityElement(children: .contain)
    }

    private var playLabel: String {
        if let progress = session.library.progress(for: title), progress.position > 5, progress.isCompleted == false {
            return String(localized: "Resume")
        }
        return String(localized: "Play")
    }

    private func play() {
        session.play(title)
    }
}
