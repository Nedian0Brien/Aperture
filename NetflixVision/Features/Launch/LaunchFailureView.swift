import SwiftUI

struct LaunchFailureView: View {
    @Environment(AppSession.self) private var session
    let message: String

    var body: some View {
        VStack(spacing: 22) {
            ContentUnavailableView(
                "Unable to Open Netflix",
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )

            Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.borderedProminent)
        }
    }

    private func retry() {
        Task {
            await session.start()
        }
    }
}
