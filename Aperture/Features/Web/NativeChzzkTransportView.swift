import SwiftUI

/// The app's own transport for a Chzzk stream.
///
/// Draws what the state actually supports rather than a fixed bar: a live
/// stream has no duration and nothing to scrub, so it gets a LIVE badge and an
/// elapsed-since-joined readout where a VOD gets a scrubber, a remaining time
/// and skip buttons. `player.isScrubbable` is the switch, and it comes from the
/// element reporting a finite duration — not from the URL.
struct NativeChzzkTransportView: View {
    let player: ChzzkPlayer.State
    let togglePlayPause: () -> Void
    let seek: (Double) -> Void
    let nudge: (Double) -> Void
    let setVolume: (Double) -> Void
    let toggleMute: () -> Void
    let leave: () -> Void

    let options: ChzzkPlayerSettings.Options
    let rate: Double
    let selectQuality: (String) -> Void
    let selectSubtitle: (String) -> Void
    let setRate: (Double) -> Void
    let isDimming: Bool
    let toggleDimming: () -> Void
    let enterFocusMode: () -> Void
    let didRefuseFocusMode: Bool
    let follow: ChzzkChannel.Follow
    let toggleFollow: () -> Void

    /// The site offers these and no others; matched to its own pane so the two
    /// never disagree about what "1.25x" means.
    private static let rates: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    /// Held while a drag is in progress so the thumb follows the finger instead
    /// of snapping back to whatever the last state push said.
    @State private var scrubbing: Double?

    var body: some View {
        HStack(spacing: 18) {
            Button("나가기", systemImage: "chevron.backward") { leave() }
                .labelStyle(.iconOnly)

            if player.isScrubbable {
                Button("15초 뒤로", systemImage: "gobackward.15") { nudge(-15) }
                    .labelStyle(.iconOnly)
            }

            Button(
                player.isPaused ? "재생" : "일시정지",
                systemImage: player.isPaused ? "play.fill" : "pause.fill"
            ) {
                togglePlayPause()
            }
            .labelStyle(.iconOnly)
            .font(.title3)

            if player.isScrubbable {
                Button("15초 앞으로", systemImage: "goforward.15") { nudge(15) }
                    .labelStyle(.iconOnly)
            }

            if player.isScrubbable {
                scrubber
            } else {
                liveIndicator
            }

            volume

            // Only when the page actually offers it — signed out or on a page
            // with no follow control, there is nothing to draw.
            if follow.isPresent {
                Button(
                    follow.isFollowing ? "팔로잉" : "팔로우",
                    systemImage: follow.isFollowing ? "heart.fill" : "heart"
                ) {
                    toggleFollow()
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(follow.isFollowing ? ChzzkDesignTokens.accent : .primary)
            }

            settings

            Button(
                "주변 어둡게",
                systemImage: isDimming ? "circle.lefthalf.filled" : "circle"
            ) {
                toggleDimming()
            }
            .labelStyle(.iconOnly)
            .help("주변 어둡게")

            // Hands the picture to the system player, which is where an
            // Environment is reachable. Everything the app draws goes away for
            // the duration — this bar included — so the label says what it
            // does rather than naming a place.
            //
            // A refusal is shown rather than swallowed: the button goes to a
            // slashed icon and says why. A control that does nothing and looks
            // fine is the failure this one has already had twice.
            Button(
                didRefuseFocusMode ? "집중 모드 — 이 스트림에서는 불가" : "집중 모드",
                systemImage: didRefuseFocusMode ? "mountain.2" : "mountain.2.fill"
            ) {
                enterFocusMode()
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(didRefuseFocusMode ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .help(
                didRefuseFocusMode
                    ? "이 스트림은 시스템 플레이어로 넘길 수 없습니다"
                    : "집중 모드 — 시스템 플레이어로 전환"
            )
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(minWidth: 560)
        .glassBackgroundEffect()
    }

    // MARK: - Live

    private var liveIndicator: some View {
        HStack(spacing: 10) {
            Text("LIVE")
                .font(.caption2.weight(.heavy))
                // Four letters that must stay four letters. Without this the
                // badge is squeezed by everything else in the bar and breaks
                // across two lines as "LIV / E".
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.red, in: .rect(cornerRadius: 5))

            // Elapsed since this session joined, not since the broadcast began —
            // the element's clock starts when playback does, and claiming it is
            // the stream's runtime would be wrong.
            Text(timecode(player.currentTime))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - VOD

    private var position: Double { scrubbing ?? player.currentTime }

    private var scrubber: some View {
        HStack(spacing: 12) {
            Text(timecode(position))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 54, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { position },
                    set: { scrubbing = $0 }
                ),
                in: 0...max(player.duration, 1)
            ) { editing in
                // Committed on release rather than continuously: every write to
                // currentTime restarts the HLS fetch, and doing that per frame
                // of a drag stalls the picture.
                if editing == false, let target = scrubbing {
                    seek(target)
                    scrubbing = nil
                }
            }

            Text("-" + timecode(max(player.duration - position, 0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 58, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Volume

    private var volume: some View {
        HStack(spacing: 8) {
            Button(
                player.isMuted ? "음소거 해제" : "음소거",
                systemImage: player.isMuted || player.volume == 0
                    ? "speaker.slash.fill"
                    : "speaker.wave.2.fill"
            ) {
                toggleMute()
            }
            .labelStyle(.iconOnly)

            Slider(
                value: Binding(
                    get: { player.isMuted ? 0 : player.volume },
                    set: { setVolume($0) }
                ),
                in: 0...1
            )
            .frame(width: 110)
        }
    }

    // MARK: - Quality, subtitles, speed

    /// One menu rather than three buttons: on a live stream there is often only
    /// a quality list to offer, and a row of controls that are mostly disabled
    /// reads worse than a single one that opens onto what exists.
    ///
    /// Quality and subtitles come from the site's own settings pane, because
    /// neither is reachable any other way — Safari picks HLS variants itself and
    /// exposes no list, and the site draws captions as `div`s rather than text
    /// tracks (`video.textTracks.length` is 0). Speed is set on the element.
    private var settings: some View {
        Menu {
            if options.hasQualities {
                Picker("화질", selection: qualityBinding) {
                    ForEach(options.qualities, id: \.self) { Text($0).tag($0) }
                }
            }

            if options.hasSubtitles {
                Picker("자막", selection: subtitleBinding) {
                    ForEach(options.subtitles, id: \.self) { Text($0).tag($0) }
                }
            }

            // Live has nothing to speed up.
            if player.isScrubbable {
                Picker("재생 속도", selection: rateBinding) {
                    ForEach(Self.rates, id: \.self) { value in
                        Text(value == 1 ? "1.0x (기본)" : String(format: "%.2gx", value)).tag(value)
                    }
                }
            }

            if options.hasQualities == false, options.hasSubtitles == false, player.isScrubbable == false {
                // Says which it is rather than showing an empty menu: before the
                // player has built its pane there is nothing to read, and on some
                // streams there is nothing to offer at all.
                Text("이 방송에는 선택할 설정이 없습니다")
            }
        } label: {
            Label("설정", systemImage: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .labelStyle(.iconOnly)
    }

    private var qualityBinding: Binding<String> {
        Binding(get: { options.currentQuality }, set: { selectQuality($0) })
    }

    private var subtitleBinding: Binding<String> {
        Binding(get: { options.currentSubtitle }, set: { selectSubtitle($0) })
    }

    private var rateBinding: Binding<Double> {
        Binding(get: { rate }, set: { setRate($0) })
    }

    /// `h:mm:ss` only once there is an hour to show, so a short clip does not
    /// carry a permanent leading zero.
    private func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
