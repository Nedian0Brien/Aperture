import SwiftUI

struct TitleCardView: View {
    @Environment(AppSession.self) private var session
    let title: CatalogTitle

    var body: some View {
        let progress = session.library.progress(for: title)
        let isInMyList = session.library.contains(title)

        NavigationLink(value: title) {
            TitleCardContentView(title: title, progress: progress)
        }
        .buttonStyle(.plain)
        .hoverEffect()
        .accessibilityLabel(title.name)
        .accessibilityValue(accessibilityValue(for: progress))
        .accessibilityHint("Opens title details")
        .accessibilityAction(named: isInMyList ? "Remove from My List" : "Add to My List") {
            Task {
                await session.library.toggle(title)
            }
        }
    }

    private func accessibilityValue(for progress: PlaybackProgress?) -> String {
        guard let progress, progress.fraction > 0.01 else {
            return title.genres.joined(separator: ", ")
        }
        return "\(Int(progress.fraction * 100)) percent watched"
    }
}
