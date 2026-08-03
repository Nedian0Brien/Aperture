import SwiftUI

/// How the app's playback chrome comes and goes.
///
/// **On the content, because the ornament itself cannot be animated.** An
/// ornament's `visibility` is not an animatable change: `.transition` has no
/// effect on it, and wrapping the state change in `withAnimation` does not
/// reach it either — both were tried, and what played was the system's raw
/// swap. Opacity on the content is the one thing that does animate, so the
/// ornament stays mounted for the whole viewing and this does the work.
///
/// One of SwiftUI's own spring presets, taken exactly as it ships — no
/// duration override, no added bounce. A shortened version of it read as
/// "close but not quite"; the preset itself is what the rest of the platform
/// moves with.
///
/// `.snappy` is slightly underdamped — it overshoots a little and settles —
/// which is what separates it from `.smooth`, the critically damped one that
/// never overshoots. That small overshoot is wanted here; it is most of what
/// makes the chrome read as part of the platform rather than as a fade.
///
/// (`extraBounce` would have been added *to* the preset's bounce rather than
/// replacing it — an earlier version of this comment had that backwards, and
/// passing zero never removed anything.)
///
/// Scale is deliberately small and only ever downward, from `0.94`. Anything
/// that scaled *past* 1 would render outside the ornament's frame and be
/// clipped there, which this file has learned about the hard way.
private struct TransportChrome: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.94)
            // Hidden chrome must not take a gaze. Opacity alone leaves it
            // hittable, and an invisible bar that still swallows taps is the
            // worst of both.
            .allowsHitTesting(shown)
            .animation(.snappy, value: shown)
    }
}

extension View {
    func transportChrome(shown: Bool) -> some View {
        modifier(TransportChrome(shown: shown))
    }
}

/// The app's transport, drawn in SwiftUI over the window the picture is in.
///
/// This is where it belongs and where it could not be while playback was
/// fullscreen: WebKit presents fullscreen outside our window, so every marker
/// placed in the window's own hierarchy — overlays and ornaments alike —
/// vanished the moment the web view entered it, and the transport had to be
/// drawn into the page as 593 lines of injected CSS and DOM. Playing in the
/// window hands that surface back, and everything below is what SwiftUI gives
/// for free there: real glass, real hover, real gaze targets.
///
/// Laid out after Supercut's, which is the reference this direction follows:
/// skip back, play, skip forward, elapsed, a scrubber that draws what is
/// buffered, duration, then the menus. Close and dimming sit apart from the
/// transport because they end or reshape the viewing rather than move within
/// it.
///
/// Everything here drives the `<video>` element through `NetflixInlinePlayer`,
/// which seeks by pressing Netflix's own scrub bar rather than by writing
/// `currentTime` — see that type for why the difference is the whole ballgame.
struct NativePlayerControlsView: View {
    @Environment(NetflixWebSession.self) private var session

    /// While a drag is in progress the scrubber follows the hand rather than
    /// the page, or every state report would fight the gesture.
    @State private var scrubbing: Double?

    /// The bar's own width, and where the scrub track sits inside it. Together
    /// they turn a fraction along the track into a distance from the bar's
    /// centre — which is the one measurement the preview needs, because it
    /// lives in a *different* ornament and shares only this bar's horizontal
    /// centre with it. Both hang off `.scene(.bottom)`, so both are centred on
    /// the same point.
    @State private var barWidth: CGFloat = 0
    @State private var trackRect: CGRect = .zero

    /// Named so the scrubber can report its frame in the bar's own space
    /// rather than the scene's, which is a coordinate space it cannot see.
    static let space = "apTransport"

    private func thumbOffsetFromCentre(at fraction: Double) -> CGFloat {
        guard barWidth > 0, trackRect.width > 0 else { return 0 }
        let thumbX = trackRect.minX + trackRect.width * CGFloat(fraction)
        return thumbX - barWidth / 2
    }

    /// Apple's own players skip by fifteen, and the glyphs exist for it.
    private let skip: Double = 15

    private var state: NetflixInlinePlayer.State { session.playerState }
    private var position: Double { scrubbing ?? state.currentTime }

    var body: some View {
        HStack(spacing: 14) {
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

            trackMenu(
                .subtitles,
                symbol: "captions.bubble",
                label: "자막",
                items: session.tracks.subtitles
            )

            trackMenu(
                .audio,
                symbol: "globe",
                label: "오디오",
                items: session.tracks.audio
            )

            speedMenu
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .glassBackgroundEffect(in: .capsule)
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
    }

    // MARK: - Timeline

    @ViewBuilder
    private var timeline: some View {
        if state.hasTimeline {
            HStack(spacing: 14) {
                timecode(position, alignment: .trailing)

                PlaybackScrubber(
                    position: position,
                    duration: state.duration,
                    onScrub: { target in
                        scrubbing = target
                        session.revealTransport()
                        session.setPreviewOffset(
                            thumbOffsetFromCentre(at: target / max(state.duration, 1))
                        )
                        session.requestPreviewFrame(at: target)
                    },
                    onCommit: { target in
                        session.revealTransport()
                        session.seekPlayer(to: target)
                        session.clearPreviewFrame()
                        // Cleared on a delay rather than now: the page needs a
                        // moment to land the seek, and dropping straight back
                        // to `currentTime` would snap the thumb backwards and
                        // then forwards again.
                        Task {
                            try? await Task.sleep(for: .milliseconds(700))
                            scrubbing = nil
                        }
                    }
                )
                .frame(minWidth: 280, idealWidth: 460)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(NativePlayerControlsView.space))
                } action: { trackRect = $0 }

                timecode(state.duration, alignment: .leading)
            }
        }
    }

    private func timecode(_ seconds: Double, alignment: Alignment) -> some View {
        Text(Self.timecode(seconds))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            // Fixed width, or the bar shuffles as the digits change.
            .frame(width: 76, alignment: alignment)
    }

    // MARK: - Tracks

    /// Netflix's own rows, offered natively. Absent rather than empty when
    /// there is nothing to show: a menu that opens onto nothing is worse than
    /// a control that is not there, and Netflix's own audio-and-subtitles
    /// button is still in the page behind this if the read ever comes back
    /// with nothing.
    @ViewBuilder
    private func trackMenu(
        _ kind: NetflixTrackMenu.Kind,
        symbol: String,
        label: String,
        items: [NetflixTrackMenu.Track]
    ) -> some View {
        if items.isEmpty == false {
            Menu {
                ForEach(items) { track in
                    Button {
                        session.revealTransport()
                        session.selectTrack(kind: kind, id: track.id)
                    } label: {
                        // Netflix's own note about the track — "5.1", "원어" —
                        // which the menu should carry and which reading the
                        // page never gave us.
                        let title = track.detail.map { "\(track.label) · \($0)" } ?? track.label
                        if track.isSelected {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            } label: {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 54, height: 54)
                    .contentShape(.hoverEffect, .circle)
                    .hoverEffect(.highlight)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }

    // MARK: - Speed

    /// Netflix's own player offers these, and they are the one menu that needs
    /// nothing read out of the page — `playbackRate` is the element's.
    private static let rates: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    private var speedMenu: some View {
        Menu {
            Picker("재생 속도", selection: Binding(
                get: { state.rate },
                set: { session.setPlaybackRate($0) }
            )) {
                ForEach(Self.rates, id: \.self) { rate in
                    Text(rate == 1 ? "기본" : "\(Self.rateLabel(rate))×").tag(rate)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "gauge.with.needle")
                .font(.title2)
                .frame(width: 54, height: 54)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("재생 속도")
    }

    private static func rateLabel(_ rate: Double) -> String {
        rate == rate.rounded() ? String(Int(rate)) : String(format: "%g", rate)
    }

    // MARK: - Pieces

    /// Every press re-arms the stand-down timer. Pressing something and having
    /// it disappear under your hand is the classic version of this bug.
    private func button(
        _ symbol: String,
        label: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            session.revealTransport()
            action()
        } label: {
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

    static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}

/// Ends the viewing, dims the room, and offers the Environment.
///
/// Apart from the transport on purpose: these change or end the viewing rather
/// than move within it, and Supercut separates them the same way — close and
/// dimming at the top left, away from the bar.
struct PlayerViewingControlsView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        HStack(spacing: 12) {
            circle("xmark", label: "시청 종료") {
                session.stopWatching()
            }

            circle(session.isDimmingSurroundings ? "circle.lefthalf.filled" : "circle",
                   label: "주변 어둡게") {
                session.setDimmingSurroundings(session.isDimmingSurroundings == false)
            }

            // The room, which keeps everything. The window comes along, so the
            // transport comes along with it.
            circle(session.isCinemaOpen ? "film.fill" : "film", label: "시네마") {
                Task { await toggleCinema() }
            }

            // The other room, which keeps nothing. Apple's own theatre is only
            // reachable by handing the video to the system player, and that
            // player will not scrub Netflix — the label says so, because a
            // control that quietly takes the scrubber away is worse than one
            // that warns.
            circle("mountain.2.fill", label: "환경에 도킹 — 스크러버 없음") {
                session.dockIntoEnvironment()
            }
        }
    }

    private func toggleCinema() async {
        if session.isCinemaOpen {
            await dismissImmersiveSpace()
            session.setCinemaOpen(false)
            return
        }
        // Only a success counts. An immersive space can be refused — another
        // app may already own one — and a button that lit up anyway would
        // leave the app claiming a room that is not there.
        switch await openImmersiveSpace(id: ApertureApp.cinemaSpaceID) {
        case .opened: session.setCinemaOpen(true)
        default: session.setCinemaOpen(false)
        }
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            session.revealTransport()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 54, height: 54)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .glassBackgroundEffect(in: .circle)
        .accessibilityLabel(label)
    }
}


/// What is playing, laid out to match the reference: **no card, no glass, no
/// container.** Text and one chip, straight over the picture.
///
/// Four rows, tight, left-aligned, sitting just above the transport:
///
/// ```
/// [4K] Dolby Vision  Dolby Atmos
/// 2025
/// Frankenstein
/// Oscar winner Guillermo del Toro reimagines Mary Shelley's classic tale …
/// ```
///
/// **Two things here are deliberately not identical to the reference.** The
/// Dolby marks are set as text rather than as Dolby's logotypes — those are
/// trademarked artwork this project has no licence to ship. And the measured
/// values below come from a photograph of a headset taken at an angle, so they
/// are proportions read off it rather than the reference's actual numbers.
///
/// **The badges say what is happening, not what the title offers.** Resolution
/// is the `<video>` element's own `videoWidth`, the rendition being decoded
/// right now; the audio line is Netflix's own label for the selected track. No
/// Dolby Vision badge: nothing in the player object surveyed on device reports
/// dynamic range, and a badge that is a guess is worse than no badge.
struct NowPlayingCardView: View {
    @Environment(NetflixWebSession.self) private var session

    private var state: NetflixInlinePlayer.State { session.playerState }

    /// Reported the way a player reports it — the exact line for everything
    /// under 4K, rather than a category. "HD" says less than "1080p" does.
    private var resolutionBadge: String? {
        let height = state.videoHeight
        guard height > 0 else { return nil }
        if height >= 1800 { return "4K" }
        return "\(Int(height.rounded()))p"
    }

    /// Netflix's own note on the selected audio track — "Dolby Atmos", "5.1",
    /// "2.0" — read straight from its player object.
    private var audioBadge: String? {
        guard let selected = session.tracks.audio.first(where: \.isSelected),
              let detail = selected.detail, detail.isEmpty == false else { return nil }
        return detail
    }

    var body: some View {
        if let playing = session.nowPlaying {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if let resolutionBadge {
                        Text(resolutionBadge)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.14), in: .rect(cornerRadius: 5))
                    }
                    if let audioBadge {
                        Text(audioBadge)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(playing.name)
                    .font(.system(size: 30, weight: .medium))

                // Netflix's own label for what is playing — "시즌 1: 1화" and
                // the like. Its fact string is about the *title*, so it never
                // carried an episode; this comes off the player instead.
                if let episode = session.nowPlayingEpisode, episode.isEmpty == false {
                    Text(episode)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                } else if playing.facts.isEmpty == false {
                    Text(playing.facts)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                if playing.synopsis.isEmpty == false {
                    // Four lines, which no Netflix synopsis reaches — so
                    // nothing is cut in practice — but the block cannot grow
                    // without bound either. Unbounded, it climbed past what
                    // the ornament could show and took the badges off the top.
                    Text(playing.synopsis)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 480, alignment: .leading)
            .multilineTextAlignment(.leading)
            // Over a picture rather than over a background, so the text has to
            // carry its own contrast.
            .shadow(color: .black.opacity(0.55), radius: 8, y: 1)
            .padding(.leading, 80)
            .padding(.top, 40)
            .allowsHitTesting(false)
        }
    }
}


/// The scrub bar.
///
/// **Two pills, one inside the other, and the knob inside the second.**
///
/// | | at rest | under the pinch |
/// |---|---|---|
/// | whole track | dark grey pill | same, thicker |
/// | played | bright pill | light grey pill |
/// | knob | absent | white circle **inside the played pill**, at its end |
///
/// The knob belongs to the played pill rather than riding on the track — that
/// is what "the pill wraps the knob" means, and getting it wrong is why three
/// earlier attempts read as a dot sitting on a bar.
///
/// **The hover shape must match the visible track.** visionOS draws its gaze
/// indicator over whatever `contentShape(.hoverEffect,)` describes, and an
/// earlier version described the whole 44-point row while the track was eight
/// points tall — so a large pill was drawn around a small one. The hover shape
/// is therefore set on the track's own frame, and only the *interaction* shape
/// is allowed to be the taller row, so the bar is still easy to hit.
struct PlaybackScrubber: View {
    let position: Double
    let duration: Double
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void

    @State private var isScrubbing = false

    private let restThickness: CGFloat = 8
    private let scrubThickness: CGFloat = 24
    private let knobDiameter: CGFloat = 14
    /// The row stays this tall whatever the track does: the transport is
    /// centred on the window's edge, so a bar that changed height would move.
    private let rowHeight: CGFloat = 44

    private var thickness: CGFloat { isScrubbing ? scrubThickness : restThickness }
    private var knobInset: CGFloat { (scrubThickness - knobDiameter) / 2 }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let progress = min(max(position / max(duration, 1), 0), 1)
            // Never narrower than it is tall, or the played pill stops being a
            // pill and balls up near the start.
            let played = max(width * CGFloat(progress), thickness)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(width: width, height: thickness)

                Capsule()
                    .fill(.white.opacity(isScrubbing ? 0.62 : 0.95))
                    .frame(width: played, height: thickness)
                    .overlay(alignment: .trailing) {
                        Circle()
                            .fill(.white)
                            .frame(width: knobDiameter, height: knobDiameter)
                            .padding(.trailing, knobInset)
                            .opacity(isScrubbing ? 1 : 0)
                    }
            }
            .frame(width: width, height: thickness)
            // Matched to what is drawn, so the gaze indicator is the track.
            .contentShape(.hoverEffect, .capsule)
            .hoverEffect(.highlight)
            .frame(height: rowHeight)
            // Only the hit area is the full row.
            .contentShape(.rect)
            .animation(.snappy, value: isScrubbing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isScrubbing = true
                        onScrub(time(at: value.location.x, across: width))
                    }
                    .onEnded { value in
                        onCommit(time(at: value.location.x, across: width))
                        isScrubbing = false
                    }
            )
        }
        .frame(height: rowHeight)
        .accessibilityLabel("재생 위치")
    }

    private func time(at x: CGFloat, across width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return max(duration, 1) * Double(max(0, min(1, x / width)))
    }
}
