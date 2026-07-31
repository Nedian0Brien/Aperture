import SwiftUI

/// The app's transport. **Currently unreachable, and kept deliberately.**
///
/// It was written for a window-mode player that no longer exists: playback now
/// goes straight to fullscreen and leaving fullscreen ends the viewing, so
/// there is no state in which this could be drawn. It is not dead by mistake.
///
/// What keeps it is an unfinished measurement. Markers placed in the window's
/// own view hierarchy — overlays and the app's own ornaments alike — vanish
/// the moment the web view goes fullscreen, because WebKit presents fullscreen
/// outside our window. The system tab bar does *not* vanish. Something the
/// scene owns therefore survives what the window does not, and if a tab-bar
/// accessory survives too, this is what belongs in it: the app's transport,
/// present in the one place watching actually happens.
///
/// Everything here drives the `<video>` element directly, which is why it can
/// have a working scrubber at all. A device probe landed a scripted seek and
/// the element survived it. The *system* player is the thing that cannot
/// scrub Netflix, and this never goes near it — see `NetflixFullscreen` for
/// why that is so and why it cannot be fixed from here.
struct NativePlayerControlsView: View {
    @Environment(NetflixWebSession.self) private var session

    /// While a drag is in progress the scrubber follows the finger rather
    /// than the page, or every state report would fight the gesture.
    @State private var scrubbing: Double?

    /// Apple's own players skip by fifteen, and the glyphs exist for it.
    private let skip: Double = 15

    private var state: NetflixInlinePlayer.State { session.playerState }
    private var position: Double { scrubbing ?? state.currentTime }

    var body: some View {
        VStack {
            HStack(spacing: 10) {
                environmentButton
                Spacer()
            }

            Spacer()

            transport
        }
        .padding(34)
    }

    /// Fullscreen is the only route to an Environment, and it costs these
    /// controls for the duration — Netflix's own take over there. So it is a
    /// deliberate press rather than something playback does on its own. An
    /// earlier version entered automatically and had to arm a one-shot
    /// listener to satisfy WebKit's gesture rule, which threw the viewer into
    /// fullscreen on their first tap anywhere.
    private var environmentButton: some View {
        Button {
            session.enterFullscreen()
        } label: {
            Image(systemName: "mountain.2.fill")
                .font(.title3)
                .frame(width: 54, height: 54)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .glassBackgroundEffect(in: .circle)
        .accessibilityLabel("환경에서 보기")
    }

    private var transport: some View {
        HStack(spacing: 8) {
            button("gobackward.15", label: "15초 뒤로") {
                session.nudgePlayer(by: -skip)
            }

            button(state.isPaused ? "play.fill" : "pause.fill",
                   label: state.isPaused ? "재생" : "일시정지",
                   prominent: true) {
                session.togglePlayPause()
            }

            button("goforward.15", label: "15초 앞으로") {
                session.nudgePlayer(by: skip)
            }

            timeline
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassBackgroundEffect(in: .capsule)
    }

    @ViewBuilder
    private var timeline: some View {
        if state.hasTimeline {
            HStack(spacing: 14) {
                Text(timecode(position))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    // Fixed width, or the bar shuffles as the digits change.
                    .frame(width: 74, alignment: .trailing)

                Slider(
                    value: Binding(get: { position }, set: { scrubbing = $0 }),
                    in: 0...max(state.duration, 1)
                ) { editing in
                    // Commit on release: seeking on every sample would ask
                    // Netflix to rebuild its buffer continuously.
                    if editing == false, let target = scrubbing {
                        session.seekPlayer(to: target)
                        scrubbing = nil
                    }
                }
                .frame(minWidth: 320, idealWidth: 460)
                .disabled(state.isSeekable == false)
                .accessibilityLabel("재생 위치")

                Text(timecode(state.duration))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 74, alignment: .leading)
            }
            .padding(.leading, 6)
        }
    }

    private func button(
        _ symbol: String,
        label: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(prominent ? .title : .title2)
                .fontWeight(.medium)
                // Gaze needs somewhere to rest: the tappable region is the
                // circle around the glyph, not the strokes themselves.
                .frame(width: prominent ? 62 : 54, height: prominent ? 62 : 54)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
