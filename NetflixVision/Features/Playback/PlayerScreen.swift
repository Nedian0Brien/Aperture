import SwiftUI

struct PlayerScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
                .ignoresSafeArea()

            SystemPlayerView(model: session.playback)
                .ignoresSafeArea()

            if session.playback.needsFallbackDismissButton {
                Button("Close player", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .padding(28)
                    .accessibilityHint("Returns to the title details")
            }

            if let errorMessage = session.playback.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
                    .frame(maxWidth: 520)
                    .padding(.top, 28)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .task {
            await session.playback.enterExpandedExperience()
        }
        .onChange(of: session.playback.didReturnFromExpandedExperience) { _, didReturn in
            guard didReturn else { return }
            close()
        }
        .onChange(of: session.playback.didRequestDismissal) { _, didRequestDismissal in
            guard didRequestDismissal else { return }
            close()
        }
        .onChange(of: scenePhase) { _, newPhase in
            Task {
                switch newPhase {
                case .background:
                    await session.playback.handleBackgrounding()
                case .inactive:
                    await session.checkpointPlayback()
                case .active:
                    break
                @unknown default:
                    await session.checkpointPlayback()
                }
            }
        }
    }

    private func close() {
        Task {
            await session.stopPlayback()
        }
    }
}
