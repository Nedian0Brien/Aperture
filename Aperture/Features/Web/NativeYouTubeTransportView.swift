import SwiftUI

/// The app's transport for a YouTube viewing, in a panel under the picture.
///
/// **Adapted from `NativePlayerControlsView`, which is the better of the two by
/// a long way** — and was better for reasons that had nothing to do with
/// Netflix. The YouTube bar had a stock `Slider`, `.body`-sized glyphs in 36pt
/// frames, and a row that mixed moving-within-the-viewing controls with ending
/// it. The Netflix one had a scrubber drawn for this platform, gaze targets big
/// enough to rest on, and the viewing controls kept somewhere else. None of
/// that was Netflix-specific, so none of it should have been in that file
/// alone.
///
/// What is shared rather than copied: `PlaybackScrubber`, which already took
/// nothing but a position and a duration, and `transportChrome(shown:)`.
///
/// What is deliberately different from the Netflix bar:
///
/// - **Ten seconds, not fifteen.** Fifteen is what Apple's players use and what
///   the Netflix bar follows; ten is what YouTube's own player does, and this
///   is a YouTube surface.
/// - **An ad has its own bar.** See `adTransport` — during an ad every number
///   the player reports is a lie, and the ordinary scrubber would be a control
///   that looks live, does nothing, and seeks the video underneath the ad if
///   dragged.
/// - **Quality is offered**, which YouTube gives away and Netflix never did.
/// - **Like and save sit here**, beside the scrubber. They are not playback,
///   but they are the two things a viewer does *to* the video they are
///   watching, and burying them in a panel beside it meant looking away from
///   the picture to press them.
///
/// **Two rows, and no glass of its own.** The Netflix bar is a floating capsule
/// over a full-window picture. This one is a panel under a picture that is one
/// of three, so the panel carries the glass and this fills it — the scrubber
/// gets a whole row to itself, which is what it wanted all along.
struct NativeYouTubeTransportView: View {
    let session: YouTubeWebSession

    /// While a drag is in progress the scrubber follows the hand rather than
    /// the page, or every state report would fight the gesture.
    @State private var scrubbing: Double?

    /// Whether the playlist list is up. A popover rather than a `Menu` because
    /// a menu gives no notice that it is about to open, and opening is exactly
    /// when YouTube's own dialog has to be asked for.
    @State private var isChoosingPlaylist = false

    /// YouTube's own step, and the glyphs exist for it.
    private let skip: Double = 10

    private var state: YouTubePlayerAPI.State { session.playerState }
    private var position: Double { scrubbing ?? state.currentTime }

    var body: some View {
        if state.isAd {
            adTransport
        } else {
            playbackTransport
        }
    }

    // MARK: - Playback

    private var playbackTransport: some View {
        VStack(spacing: 14) {
            timeline

            HStack(spacing: 14) {
                button("gobackward.10", label: "10초 뒤로") {
                    session.nudge(by: -skip)
                }

                button(state.isPlaying ? "pause.fill" : "play.fill",
                       label: state.isPlaying ? "일시정지" : "재생",
                       prominent: true) {
                    session.togglePlayPause()
                }

                button("goforward.10", label: "10초 앞으로") {
                    session.nudge(by: skip)
                }

                Spacer(minLength: 8)

                likeButton
                saveMenu
                captionsMenu
                settingsMenu
            }
        }
    }

    // MARK: - Acting on the video

    /// Presses YouTube's own like button and shows what it became.
    ///
    /// The count lives only in YouTube's accessibility label — the visible
    /// element is an odometer holding every digit. See `YouTubeWatchReader`.
    @ViewBuilder
    private var likeButton: some View {
        if let detail = session.watching {
            Button {
                session.revealTransport()
                session.toggleLike()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: detail.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.title3)
                    if detail.likes.isEmpty == false {
                        Text(detail.likes)
                            .font(.callout)
                            .lineLimit(1)
                    }
                }
                .frame(height: 54)
                .padding(.horizontal, detail.likes.isEmpty ? 0 : 12)
                .frame(minWidth: 54)
                .contentShape(.hoverEffect, .capsule)
                .hoverEffect(.highlight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(detail.isLiked ? "좋아요 취소" : "좋아요")
        }
    }

    /// YouTube's own playlists, offered natively.
    ///
    /// **Opening the menu is what reads them.** The list only exists once
    /// YouTube's own dialog is open, and opening a dialog nobody asked for is
    /// the app acting on the site's behalf rather than on the viewer's — so
    /// nothing happens until this is pressed.
    private var saveMenu: some View {
        Button {
            session.revealTransport()
            isChoosingPlaylist = true
        } label: {
            menuGlyph(isSavedAnywhere ? "bookmark.fill" : "bookmark")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("재생목록에 저장")
        .popover(isPresented: $isChoosingPlaylist) {
            playlistChooser
                // Shuts YouTube's dialog behind the app's own list, so the page
                // is not left holding an open popup nobody can see.
                .onDisappear { session.closePlaylists() }
        }
    }

    private var playlistChooser: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("재생목록에 저장")
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 10)

            if session.playlists.playlists.isEmpty {
                VStack(spacing: 10) {
                    if session.isLoadingPlaylists {
                        ProgressView()
                        Text("재생목록을 읽는 중")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("재생목록을 찾지 못했습니다")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(session.playlists.playlists) { playlist in
                            playlistRow(playlist)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
            }
        }
        .frame(width: 380, height: 420)
        // **Reading the list is what opens YouTube's dialog**, so it happens
        // here rather than when the transport is drawn. Opening a dialog nobody
        // asked for is the app acting on the site's behalf rather than on the
        // viewer's.
        .task { await session.loadPlaylists() }
    }

    private func playlistRow(_ playlist: YouTubePlaylists.Playlist) -> some View {
        Button {
            session.togglePlaylist(playlist.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: playlist.isSaved ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(playlist.isSaved ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(.callout)
                        .lineLimit(1)
                    // YouTube's own note — "비공개" and the like. Which of two
                    // similarly named playlists is the private one matters.
                    if playlist.privacy.isEmpty == false {
                        Text(playlist.privacy)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 10))
        .hoverEffect(.highlight)
        .disabled(session.isLoadingPlaylists)
        .accessibilityLabel(playlist.isSaved
            ? "\(playlist.title)에서 제거"
            : "\(playlist.title)에 저장")
    }

    private var isSavedAnywhere: Bool {
        session.playlists.playlists.contains(where: \.isSaved)
    }

    // MARK: - Timeline

    /// The scrubber, the two timecodes, or the live badge — whichever the
    /// player can honestly support.
    @ViewBuilder
    private var timeline: some View {
        if state.isScrubbable {
            HStack(spacing: 14) {
                timecode(position, alignment: .trailing)

                PlaybackScrubber(
                    position: position,
                    duration: state.duration,
                    onScrub: { target in
                        scrubbing = target
                        session.revealTransport()
                    },
                    onCommit: { target in
                        session.revealTransport()
                        session.seek(to: target)
                        // Released on a delay rather than now: the page needs a
                        // moment to land the seek, and dropping straight back
                        // to `currentTime` would snap the thumb backwards and
                        // then forwards again. The Netflix bar learned this.
                        Task {
                            try? await Task.sleep(for: .milliseconds(700))
                            scrubbing = nil
                        }
                    }
                )
                // A row of its own now, so it takes what the panel has.
                .frame(minWidth: 200, maxWidth: .infinity)

                timecode(state.duration, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(timeAccessibilityLabel)
        } else if state.isLive {
            Label("실시간", systemImage: "dot.radiowaves.left.and.right")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 8)
        }
    }

    private func timecode(_ seconds: Double, alignment: Alignment) -> some View {
        Text(Self.clock(seconds))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            // Fixed width, or the bar shuffles as the digits change.
            .frame(width: 68, alignment: alignment)
    }

    /// "12분 30초 중 3분 4초" rather than "3:04 / 12:30", which VoiceOver reads
    /// as two bare numbers with a slash between them.
    private var timeAccessibilityLabel: String {
        String(localized: "\(Self.clock(state.duration)) 중 \(Self.clock(position))")
    }

    // MARK: - Ads

    /// **The ad branch is the whole reason this is not one control.**
    ///
    /// During an ad every number the player reports is a lie: a pre-roll says
    /// time 0 with the main video's duration, a mid-roll says "playing" with
    /// the clock frozen at the break. Drawing the ordinary scrubber over either
    /// gives the viewer a control that looks live, does nothing, and — if
    /// dragged — seeks the video underneath the ad. So while `isAd` the
    /// transport says what is happening and offers nothing it cannot do.
    ///
    /// The skip button here presses YouTube's own — it appears only once
    /// YouTube has drawn one, and it never fires by itself. YouTube's ad chrome
    /// stays on the picture underneath: the countdown and the advertiser's link
    /// are part of the ad, and hiding them would be reducing it rather than
    /// reskinning it.
    private var adTransport: some View {
        HStack(spacing: 14) {
            Image(systemName: "megaphone.fill")
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("광고 재생 중")
                    .font(.headline)
                Text(state.canSkipAd ? "건너뛸 수 있습니다" : "잠시 후 영상이 이어집니다")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if state.canSkipAd {
                Button {
                    session.revealTransport()
                    session.skipAd()
                } label: {
                    Label("건너뛰기", systemImage: "forward.end.fill")
                }
                .buttonStyle(.borderedProminent)
                .hoverEffect(.highlight)
                .accessibilityLabel("광고 건너뛰기")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Menus

    /// Subtitles. Absent rather than empty when YouTube has none — an empty
    /// menu is a control that says nothing.
    @ViewBuilder
    private var captionsMenu: some View {
        if session.tracks.captions.isEmpty == false {
            Menu {
                Button {
                    session.revealTransport()
                    session.selectCaption(nil)
                } label: {
                    if session.tracks.selectedCaption == nil {
                        Label("사용 안 함", systemImage: "checkmark")
                    } else {
                        Text("사용 안 함")
                    }
                }
                ForEach(session.tracks.captions) { track in
                    Button {
                        session.revealTransport()
                        session.selectCaption(track.id)
                    } label: {
                        if session.tracks.selectedCaption == track.id {
                            Label(track.name, systemImage: "checkmark")
                        } else {
                            Text(track.name)
                        }
                    }
                }
            } label: {
                menuGlyph(session.tracks.selectedCaption == nil
                          ? "captions.bubble" : "captions.bubble.fill")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("자막")
        }
    }

    /// Quality, speed and audio, which YouTube gives away and Netflix never
    /// did. Only drawn once a viewing has settled — the captions module and the
    /// quality list are both absent until the player is built.
    @ViewBuilder
    private var settingsMenu: some View {
        if session.tracks.isEmpty == false {
            Menu {
                if session.tracks.qualities.isEmpty == false {
                    Menu("화질") {
                        ForEach(session.tracks.qualities) { quality in
                            Button {
                                session.revealTransport()
                                session.setQuality(quality.id)
                            } label: {
                                if session.tracks.selectedQuality == quality.id {
                                    Label(quality.label, systemImage: "checkmark")
                                } else {
                                    Text(quality.label)
                                }
                            }
                        }
                    }
                }
                if session.tracks.rates.isEmpty == false {
                    Menu("재생 속도") {
                        Picker("재생 속도", selection: Binding(
                            get: { session.tracks.rate },
                            set: { session.setRate($0) }
                        )) {
                            ForEach(session.tracks.rates, id: \.self) { rate in
                                Text(rate == 1 ? "기본" : "\(Self.rateLabel(rate))×").tag(rate)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }
                if session.tracks.audio.isEmpty == false {
                    Menu("오디오") {
                        ForEach(session.tracks.audio) { track in
                            Button {
                                session.revealTransport()
                                session.selectAudioTrack(track.id)
                            } label: {
                                if session.tracks.selectedAudio == track.id {
                                    Label(track.name, systemImage: "checkmark")
                                } else {
                                    Text(track.name)
                                }
                            }
                        }
                    }
                }
                if session.spherical.isUsable {
                    Button {
                        // Back to where a 360 video opens, which is the one
                        // thing a viewer reliably wants from a viewport that
                        // has been dragged somewhere confusing.
                        session.revealTransport()
                        session.setSpherical(yaw: 0, pitch: 0, fov: 100)
                    } label: {
                        Label("360 시점 초기화", systemImage: "rotate.3d")
                    }
                }
            } label: {
                menuGlyph("gearshape")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("화질 및 재생 설정")
        }
    }

    // MARK: - Pieces

    /// Gaze needs somewhere to rest: the target is the circle around the glyph,
    /// not the strokes themselves. This is the single biggest difference
    /// between the two bars — the YouTube one drew `.body` glyphs in 36pt
    /// frames, which is a phone's hit target on a surface you aim with your
    /// eyes.
    private func menuGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .frame(width: 54, height: 54)
            .contentShape(.hoverEffect, .circle)
            .hoverEffect(.highlight)
    }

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
                .frame(width: prominent ? 62 : 54, height: prominent ? 62 : 54)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    static func rateLabel(_ rate: Double) -> String {
        rate == rate.rounded() ? String(Int(rate)) : String(format: "%g", rate)
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}

/// Ends the viewing or hands it to an Environment.
///
/// Apart from the transport on purpose, the way `PlayerViewingControlsView` is
/// on the Netflix side: these change or end the viewing rather than move within
/// it. The YouTube bar had close and dock sitting in the same row as the
/// scrubber, one press away from skip-forward.
struct YouTubeViewingControlsView: View {
    let session: YouTubeWebSession

    var body: some View {
        HStack(spacing: 12) {
            circle("xmark", label: "재생 닫기") {
                session.closeWatching()
            }

            // Docking is the one route into a visionOS Environment, and it
            // costs the transport for as long as it lasts — so it is asked for,
            // never assumed. Refused during an ad: the handoff would give the
            // system player the ad and leave YouTube's own skip control behind
            // in the page.
            circle(
                session.playbackSurface == .docked
                    ? "arrow.down.right.and.arrow.up.left"
                    : "mountain.2.fill",
                label: session.playbackSurface == .docked ? "창으로 되돌리기" : "환경에 도킹",
                enabled: session.playerState.isAd == false
            ) {
                if session.playbackSurface == .docked {
                    session.undockFromEnvironment()
                } else {
                    session.dockToEnvironment()
                }
            }
        }
    }

    private func circle(
        _ symbol: String,
        label: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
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
        .disabled(enabled == false)
        .accessibilityLabel(label)
    }
}
