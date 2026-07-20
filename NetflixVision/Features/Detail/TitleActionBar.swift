import SwiftUI

struct TitleActionBar: View {
    @Environment(AppSession.self) private var session
    let title: CatalogTitle

    var body: some View {
        HStack(spacing: 14) {
            Button(playLabel, systemImage: "play.fill", action: play)
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)

            Button(listLabel, systemImage: listSymbol, action: toggleList)
                .buttonStyle(.bordered)
        }
        .controlSize(.large)
    }

    private var playLabel: String {
        if let progress = session.library.progress(for: title), progress.position > 5, progress.isCompleted == false {
            return String(localized: "Resume")
        }
        return String(localized: "Play")
    }

    private var listLabel: String {
        session.library.contains(title) ? String(localized: "In My List") : String(localized: "My List")
    }

    private var listSymbol: String {
        session.library.contains(title) ? "checkmark" : "plus"
    }

    private func play() {
        session.play(title)
    }

    private func toggleList() {
        Task {
            await session.library.toggle(title)
        }
    }
}
