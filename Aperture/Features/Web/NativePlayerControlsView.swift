import SwiftUI

/// The app's own transport for Netflix's video.
///
/// The system player refuses Media Source Extensions an interactive timeline,
/// so its scrubber and skip buttons are inert no matter how healthy the
/// element is. Driving the element ourselves has no such limit — a device
/// probe confirmed a scripted seek lands and the video survives it — so these
/// controls do what that player would not.
///
/// It sits as an ornament rather than over the picture: the video keeps the
/// whole window, and Netflix's own subtitles and Skip Intro stay visible
/// because nothing was taken out of the page.
struct NativePlayerControlsView: View {
    @Environment(NetflixWebSession.self) private var session

    /// While a drag is in progress the scrubber follows the finger rather
    /// than the page, or every state report would fight the gesture.
    @State private var scrubbing: Double?

    private var state: NetflixInlinePlayer.State { session.playerState }

    private var position: Double {
        scrubbing ?? state.currentTime
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Button {
                    session.nudgePlayer(by: -10)
                } label: {
                    Image(systemName: "gobackward.10").font(.title2)
                }
                .accessibilityLabel("10초 뒤로")

                Button {
                    session.togglePlayPause()
                } label: {
                    Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                        .font(.title)
                        .frame(width: 44)
                }
                .accessibilityLabel(state.isPaused ? "재생" : "일시정지")

                Button {
                    session.nudgePlayer(by: 10)
                } label: {
                    Image(systemName: "goforward.10").font(.title2)
                }
                .accessibilityLabel("10초 앞으로")
            }
            .buttonStyle(.plain)

            if state.hasTimeline {
                HStack(spacing: 12) {
                    Text(timecode(position))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Slider(
                        value: Binding(
                            get: { position },
                            set: { scrubbing = $0 }
                        ),
                        in: 0...max(state.duration, 1)
                    ) { editing in
                        // Commit on release: seeking on every sample would
                        // ask Netflix to rebuild its buffer continuously.
                        if editing == false, let target = scrubbing {
                            session.seekPlayer(to: target)
                            scrubbing = nil
                        }
                    }
                    .frame(width: 460)
                    .disabled(state.isSeekable == false)

                    Text("-" + timecode(max(0, state.duration - position)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
        .glassBackgroundEffect(in: .capsule)
    }

    private func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
