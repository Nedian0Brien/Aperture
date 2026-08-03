import SwiftUI

/// The watching surface: three separate panels floating in the room.
///
/// ```
/// ┌────────────────────────┐  ┌──────────────┐
/// │         영상            │  │  제목 및 정보  │
/// └────────────────────────┘  ├──────────────┤
/// ┌────────────────────────┐  │ 관련영상│댓글  │
/// │       트랜스포트          │  │      ⋮       │
/// └────────────────────────┘  └──────────────┘
/// ```
///
/// **The transport is a panel now, not an overlay on the picture.** It sat over
/// the video and came and went on a tap, which is what a full-screen player
/// does — but this picture is one panel of three and never fills the window, so
/// there is nowhere for chrome to get in the way and no reason to hide it. A
/// scrubber you have to summon is a scrubber you have to think about.
///
/// The related list moved in beside the comments, behind a tab, because the
/// space under the video was better spent on the controls than on a second
/// list.
///
/// Panels, not regions of one page. Each carries its own glass and the window
/// itself has none — `ApertureApp` asks for a plain window and `RootView`
/// declines the background here — so the gaps between them are the room. Two
/// earlier attempts were materials on a shared surface and glass panels on the
/// window's glass; both read as one pane with lines drawn on it, because in
/// both the space between the panels was still window.
///
/// Each panel scrolls inside itself. Reading the comments to the bottom leaves
/// the related list where it was, and vice versa — on the web those are one
/// scroll and each always costs the other.
///
/// The title, the counts and the comments are one continuous panel rather than
/// two: they are one thing to read, and a comment is about the video the
/// description describes.
///
/// Nothing about the data changes; every string below is one YouTube already
/// wrote.
struct NativeYouTubeWatchView: View {
    let session: YouTubeWebSession

    /// True once the picture has failed to arrive for long enough that a black
    /// screen would be worse than saying so.
    @State private var pictureTimedOut = false

    /// How far the picture has been dragged down toward being dismissed.
    @State private var dismissDrag: CGFloat = 0

    /// Which of the right panel's two lists is showing. Related first: what to
    /// watch next is the question people have while a video is playing, and the
    /// comments are the one they have afterwards.
    @State private var sideTab = SideTab.related

    enum SideTab: String, CaseIterable, Identifiable {
        case related
        case comments

        var id: Self { self }

        var title: String {
            switch self {
            case .related: "관련 영상"
            case .comments: "댓글"
            }
        }

        var systemImage: String {
            switch self {
            case .related: "rectangle.stack"
            case .comments: "text.bubble"
            }
        }
    }

    /// Whether the description and chapters are open.
    ///
    /// **Shut by default, because they are what buries the comments.** A
    /// description with timestamps and links runs to a screenful on its own,
    /// and the panel below it is where the comments are — so on those videos
    /// the comments started off the bottom of a panel that looked like it held
    /// nothing else.
    @State private var isDescriptionExpanded = false

    /// The space between panels, and the window's own inset. Wide enough that
    /// the panels read as separate objects — at the 16pt this started on they
    /// looked like one surface with seams in it.
    private static let gap: CGFloat = 24
    /// Rounded enough to read as a panel rather than as a pane.
    private static let corner: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            stage
            detailsPanel
                // Narrow, so the picture gets the width. Bounded rather than
                // fixed so a viewer running large type gets a column that grows
                // instead of one that clips.
                .frame(minWidth: 340, idealWidth: 400, maxWidth: 470)
        }
        .padding(Self.gap)
        // Comments are on screen from the start now rather than behind a tab,
        // so they are asked for when the video opens. The session waits for the
        // first page read before sweeping — both walk the same document.
        .task(id: session.watching?.videoID) {
            await session.loadComments()
        }
    }

    // MARK: - Layout

    /// The left column: the picture, and the controls for it.
    private var stage: some View {
        GeometryReader { column in
            VStack(spacing: Self.gap) {
                player
                    .frame(height: Self.playerHeight(in: column.size))
                transportPanel
            }
        }
    }

    /// Everything that drives the picture, in a panel of its own under it.
    private var transportPanel: some View {
        panel {
            NativeYouTubeTransportView(session: session)
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
        }
    }

    /// 16:9 of the width it is given, unless that is taller than the column can
    /// spare.
    ///
    /// The panel matches the shape of the video, so a 16:9 video fills it edge
    /// to edge with no bars — the page treatments size the picture with
    /// `object-fit: contain`, which means a panel of the wrong shape shows as
    /// black. The cap leaves the related panel something to be.
    static func playerHeight(in size: CGSize) -> CGFloat {
        min(size.width * 9 / 16, size.height * 0.72)
    }

    /// One panel.
    ///
    /// **Its own glass, on a window that has none.** Three glass panels inside
    /// a glass window still read as one surface, because the gaps are filled
    /// with window; the background is declined for this surface in `RootView`
    /// so the gaps are the room instead.
    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassBackgroundEffect(in: .rect(cornerRadius: Self.corner))
    }

    /// A heading inside a panel.
    private func panelHeading<Trailing: View>(
        _ title: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        HStack {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            Spacer()
            trailing()
        }
    }

    // MARK: - Player

    private var player: some View {
        ZStack {
            // **Only while this surface is the one showing the picture.**
            // The miniplayer hosts the same pane, and for a beat during the
            // handover both are mounted — a constant `true` here meant the two
            // fought over it and whichever SwiftUI updated last won, so the
            // corner sometimes came up empty.
            PersistentYouTubeWebView(
                session: session,
                isActive: session.watchPresentation == .full,
                pane: .playback,
                // Only an ad may be touched. See `PersistentYouTubeWebView`.
                isInteractive: session.playerState.isAd
            )
            // **Reachable now that the page is not competing for it.** The
            // comment above used to say a gesture over a `WKWebView` is not
            // reliably delivered, which was true while the web view was taking
            // touches — the tap had to come back through `YouTubeSurfaceTap`
            // instead. With input off there is nothing to arbitrate, and the
            // bridge stays for the one case that keeps it: an ad.
            .contentShape(.rect)
            .onTapGesture { session.toggleTransport() }

            // **The second layer of "YouTube's UI is never seen."**
            //
            // The page treatments hide the site, but they cannot cover the gap
            // between a navigation starting and the player existing — the
            // stylesheet has nothing to size yet, and that beat is where the
            // raw page kept showing through. This covers it from the app's
            // side, which is the only layer that is certain.
            if session.isPictureReady == false {
                loadingPicture
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        // Black rather than a material: this panel is a screen, and the letter-
        // boxing around a video that is not quite 16:9 should read as part of
        // the picture rather than as the window showing through a hole.
        .background(.black)
        .clipShape(.rect(cornerRadius: Self.corner))
        // The same glass every other panel carries, so the picture is one of
        // the three rather than a hole cut in the window. Only its edge shows —
        // the video is opaque — and the edge is the whole point.
        .glassBackgroundEffect(in: .rect(cornerRadius: Self.corner))
        // Reports where the picture landed, so the flight from the tile knows
        // where it is going. Reporting only: this panel is laid out by the
        // column above it and nothing here changes that. See `YouTubeHero`.
        .heroAnchor(.stage, videoID: session.watching?.videoID)
        // The viewing controls stay on the picture — they end or reshape the
        // viewing rather than move within it, and they are two small circles
        // rather than a bar.
        //
        // `offset(z:)` is what makes an overlay work here at all. The Netflix
        // surface found that SwiftUI drawn flat over a playing web view does
        // not appear; pushing it toward the viewer puts it on its own depth
        // plane in front of the picture rather than in the same one.
        .overlay(alignment: .topLeading) {
            YouTubeViewingControlsView(session: session)
                .padding(20)
                .offset(z: 24)
                .transportChrome(shown: session.isTransportVisible)
        }
        // **Swipe the picture down to leave it.**
        //
        // The way a sheet is dismissed everywhere else on the platform, and the
        // gesture a viewer already tries. The picture follows the hand and
        // shrinks as it goes, so the direction of travel is visible before the
        // release decides anything — a threshold with no feedback is a gesture
        // you have to be told about.
        //
        // On the panel rather than on the web view: `WKWebView` claims drags
        // for its own recognisers, which is the same reason a tap has to come
        // back through `YouTubeSurfaceTap` instead of through SwiftUI. The
        // panel is wider than the video's picture and the gesture is read from
        // the whole of it, including the letterbox.
        .offset(y: dismissDrag)
        .scaleEffect(1 - min(dismissDrag, Self.dismissDistance) / Self.dismissDistance * 0.08)
        .opacity(1 - min(dismissDrag, Self.dismissDistance) / Self.dismissDistance * 0.25)
        .gesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    // Downward only. A drag up or sideways is somebody moving
                    // the window, and following it would be the panel fighting
                    // the system.
                    dismissDrag = max(0, value.translation.height)
                }
                .onEnded { value in
                    // Distance or throw, whichever the viewer offered. A short
                    // flick reads as "get rid of this" just as clearly as a
                    // long drag does.
                    let thrown = value.predictedEndTranslation.height > Self.dismissDistance * 1.6
                    if value.translation.height > Self.dismissDistance || thrown {
                        // Not reset here. The surface is leaving, and springing
                        // it back to zero on the way out fights the removal —
                        // the picture would jump up as it faded down.
                        //
                        // **Backgrounded, not closed.** Pulling a video down is
                        // how you go and look at something else, not how you
                        // stop watching — so it goes on playing and a bar along
                        // the bottom says so and leads back to it.
                        session.sendPlaybackToBackground()
                    } else {
                        dismissDrag = 0
                    }
                }
        )
        .animation(.smooth(duration: 0.25), value: session.isPictureReady)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: dismissDrag)
    }

    /// How far the picture has been pulled down, and how far it has to go.
    ///
    /// A third of the panel would be a long way to drag on a surface you push
    /// with your hand in the air, so this is a flat distance rather than a
    /// proportion — far enough that it is never triggered by a scroll that
    /// started on the picture, short enough to be one movement.
    static let dismissDistance: CGFloat = 160

    /// The cover.
    ///
    /// **It never lifts to reveal YouTube's UI, even on failure.** A picture
    /// that does not arrive gets a native failure state rather than the raw
    /// page — the promise is that the site is never seen, and a timeout is not
    /// an exception to it.
    private var loadingPicture: some View {
        ZStack {
            // The tile's own still, blurred, instead of a black rectangle —
            // black reads as a failure rather than as a wait, and YouTube
            // already handed the app a picture of this exact video.
            YouTubeArtworkBackdrop(url: session.watchArtwork)
            if pictureTimedOut {
                ContentUnavailableView {
                    Label("재생을 시작하지 못했습니다", systemImage: "play.slash")
                } description: {
                    Text("YouTube가 이 영상의 플레이어를 준비하지 못했습니다.")
                } actions: {
                    Button("다시 시도") {
                        pictureTimedOut = false
                        session.reloadPlayback()
                    }
                    .buttonStyle(.borderedProminent)
                    .hoverEffect(.highlight)
                    Button("닫기") { session.closeWatching() }
                        .hoverEffect(.highlight)
                }
            } else {
                VStack(spacing: 16) {
                    ProgressView()
                    if let title = session.watching?.title, title.isEmpty == false {
                        // The tile's own title, which the app already knows — so
                        // the wait names what is coming rather than being blank.
                        Text(title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 40)
                    }
                }
            }
        }
        .task(id: session.watching?.videoID) {
            pictureTimedOut = false
            // Generous: a cold player behind a pre-roll can take a while, and
            // giving up early on a video that was about to start is worse than
            // waiting.
            try? await Task.sleep(for: .seconds(20))
            if session.isPictureReady == false { pictureTimedOut = true }
        }
    }

    // MARK: - Details

    /// Title, counts, description, chapters — and the comments under them, in
    /// one continuous panel.
    ///
    /// One panel and one scroll rather than two: this is one thing to read.
    /// A comment is about the video the description above it describes, and
    /// putting a boundary between them makes the reader cross something that
    /// is not there.
    private var detailsPanel: some View {
        panel {
            VStack(alignment: .leading, spacing: 0) {
                // The video's own facts stay above the tabs: they are what the
                // panel is *about*, not one of the things being switched.
                ScrollView {
                    infoBlock.padding(24)
                }
                .frame(maxHeight: 300)

                Picker("", selection: $sideTab) {
                    ForEach(SideTab.allCases) { tab in
                        Label(tab.title, systemImage: tab.systemImage).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                switch sideTab {
                case .related: relatedList
                case .comments: commentsList
                }
            }
        }
    }

    /// Title, channel, the counts, the like control, chapters, description.
    @ViewBuilder
    private var infoBlock: some View {
            if let detail = session.watching {
                VStack(alignment: .leading, spacing: 18) {
                    Text(detail.title)
                        .font(.title3.weight(.semibold))

                    HStack(spacing: 12) {
                        // The whole row opens the channel. `channelHref` was
                        // being read and carried on every tile and never led
                        // anywhere, which is the gap the audit found.
                        Button {
                            session.openChannel(href: detail.channelHref)
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: detail.channelAvatar) { image in
                                    image.resizable().aspectRatio(contentMode: .fill)
                                } placeholder: {
                                    Circle().fill(.quaternary)
                                }
                                .frame(width: 42, height: 42)
                                .clipShape(.circle)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(detail.channel).font(.headline)
                                    if detail.subscribers.isEmpty == false {
                                        Text(detail.subscribers)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(.hoverEffect, .rect(cornerRadius: 12))
                        .hoverEffect(.highlight)
                        .disabled(detail.channelHref.isEmpty)
                        .accessibilityLabel("채널 \(detail.channel) 열기")

                        Spacer()

                        Button {
                            session.toggleSubscribe()
                        } label: {
                            Text(detail.isSubscribed ? "구독 중" : "구독")
                        }
                        .buttonStyle(.borderedProminent)
                        .hoverEffect(.highlight)
                        .disabled(detail.isSubscribed)
                    }

                    // YouTube's own strings, joined the way it joins them.
                    let facts = [detail.views, detail.published]
                        .filter { $0.isEmpty == false }
                        .joined(separator: " · ")
                    if facts.isEmpty == false {
                        Text(facts).font(.subheadline).foregroundStyle(.secondary)
                    }
                    // A control, not a caption. It used to be a `Label` — a
                    // fact shaped like a button, the worst of both.
                    Button {
                        session.toggleLike()
                    } label: {
                        Label(
                            // The count only survives in YouTube's
                            // accessibility label — the visible element is an
                            // odometer holding every digit. See
                            // `YouTubeWatchReader`.
                            detail.likes.isEmpty ? "좋아요" : detail.likes,
                            systemImage: detail.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                        )
                        .font(.callout)
                    }
                    .buttonStyle(.bordered)

                    if detail.chapters.isEmpty == false || detail.description.isEmpty == false {
                        expander(for: detail)
                    }

                    if isDescriptionExpanded {
                        if detail.chapters.isEmpty == false {
                            Text("챕터").font(.headline)
                            ForEach(detail.chapters) { chapter in
                                Button {
                                    session.seek(to: chapter.startSeconds)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(chapter.timestamp)
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 56, alignment: .leading)
                                        Text(chapter.title)
                                            .font(.subheadline)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                }
                                .buttonStyle(.plain)
                                .contentShape(.hoverEffect, .rect(cornerRadius: 10))
                                .hoverEffect(.highlight)
                                .disabled(session.playerState.isScrubbable == false)
                                .accessibilityLabel("\(chapter.timestamp) \(chapter.title)로 이동")
                            }
                        }

                        if detail.description.isEmpty == false {
                            Text("설명").font(.headline)
                            Text(detail.description)
                                .font(.subheadline)
                                .textSelection(.enabled)
                        }
                    } else if detail.description.isEmpty == false {
                        // Two lines while shut, which is what YouTube's own
                        // collapsed description shows. A control with nothing
                        // under it gives no reason to press it.
                        Text(detail.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                // Shut again when the video changes. Leaving it open carries
                // one video's decision onto the next, and the next one is the
                // one whose comments the viewer has not read yet.
                .onChange(of: detail.videoID) { _, _ in
                    isDescriptionExpanded = false
                }
                .animation(.smooth(duration: 0.28), value: isDescriptionExpanded)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
    }

    /// Opens and shuts the description and chapters.
    ///
    /// Named with what is under it rather than "더보기": a viewer deciding
    /// whether to spend the panel's height on this wants to know it is
    /// chapters, and how many.
    private func expander(for detail: YouTubeWatchReader.Detail) -> some View {
        Button {
            isDescriptionExpanded.toggle()
        } label: {
            Label(
                expanderTitle(for: detail),
                systemImage: isDescriptionExpanded ? "chevron.up" : "chevron.down"
            )
            .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .contentShape(.hoverEffect, .capsule)
        .hoverEffect(.highlight)
        .accessibilityHint(isDescriptionExpanded ? "접으면 댓글이 위로 올라옵니다" : "설명과 챕터를 펼칩니다")
    }

    private func expanderTitle(for detail: YouTubeWatchReader.Detail) -> String {
        if isDescriptionExpanded { return String(localized: "접기") }
        if detail.chapters.isEmpty == false {
            return String(localized: "설명 및 챕터 \(detail.chapters.count)개")
        }
        return String(localized: "설명 더 보기")
    }

    @ViewBuilder
    private var commentsList: some View {
        VStack(alignment: .leading, spacing: 16) {
            // YouTube's own count when it has given one — "댓글 124개" — which
            // the tab above cannot carry because it has to stay short.
            panelHeading(
                session.watching?.commentHeader.isEmpty == false
                    ? session.watching!.commentHeader
                    : "댓글"
            ) {
                commentSortMenu
            }
            .padding(.horizontal, 24)

            if let detail = session.watching {
                if detail.commentsLoaded == false {
                    // Comments are behind a sweep of YouTube's own page and
                    // take a few seconds. A panel that simply sat empty for
                    // them would read as a video with no comments.
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("댓글을 읽는 중")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    ScrollView { commentList(detail) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            }
        }
    }

    /// The threads themselves.
    ///
    /// No scroll view of its own — the panel around it owns the scroll, and a
    /// scroll inside a scroll is the shape where a drag lands in whichever of
    /// the two the system guesses. `LazyVStack` still only builds the rows the
    /// panel has reached.
    private func commentList(_ detail: YouTubeWatchReader.Detail) -> some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(detail.comments) { comment in
                YouTubeCommentView(comment: comment) {
                    session.expandReplies(for: comment)
                }
            }
            if detail.comments.isEmpty {
                Text("댓글이 없습니다")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if session.isLoadingComments {
                ProgressView().frame(maxWidth: .infinity)
            } else if session.canLoadMoreComments {
                // YouTube pages comments on scroll and never says how many
                // are left, so the end is only discoverable by asking and
                // getting nothing new — the same bargain the feed sweep
                // makes.
                Button("댓글 더 보기") {
                    Task { await session.loadMoreComments() }
                }
                .frame(maxWidth: .infinity)
                .hoverEffect(.highlight)
            }
        }
    }

    /// YouTube's own sort options, which only exist while its dropdown is open
    /// — so the menu is absent until the app has opened one and read them.
    @ViewBuilder
    private var commentSortMenu: some View {
        if session.commentSortOptions.isEmpty == false {
            Menu {
                ForEach(session.commentSortOptions) { option in
                    Button {
                        session.setCommentSort(option.id)
                    } label: {
                        Label(
                            option.name,
                            systemImage: session.selectedCommentSort == option.id
                                ? "checkmark" : ""
                        )
                    }
                }
            } label: {
                Label("정렬", systemImage: "arrow.up.arrow.down")
                    .font(.caption)
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("댓글 정렬")
        }
    }

    // MARK: - Related

    /// What YouTube lists beside the video, under it instead.
    ///
    /// A grid rather than a fixed single column: it shares the panel with the
    /// comments now, so it is narrow, but a wide window can still fit two
    /// across and there is no reason to waste that.
    @ViewBuilder
    private var relatedList: some View {
        VStack(alignment: .leading, spacing: 12) {
                if let detail = session.watching, detail.related.isEmpty == false {
                    ScrollView {
                        LazyVGrid(columns: Self.relatedColumns, alignment: .leading, spacing: 18) {
                            ForEach(detail.related) { tile in
                                Button {
                                    session.open(tile)
                                } label: {
                                    YouTubeRelatedRow(tile: tile)
                                }
                                .buttonStyle(.plain)
                                .contentShape(.hoverEffect, .rect(cornerRadius: 12))
                                .hoverEffect(.highlight)
                                .accessibilityLabel(
                                    [tile.title, tile.channel, tile.metadata, tile.duration]
                                        .filter { $0.isEmpty == false }
                                        .joined(separator: ", ")
                                )
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                    }
                } else if session.didReadWatchPage {
                    // A livestream carries chat where the related column goes,
                    // so an empty list here is often YouTube's answer rather
                    // than a read that has not landed.
                    Text("YouTube가 이 영상 옆에 아무것도 두지 않았습니다")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .padding(.bottom, 24)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .padding(.bottom, 24)
                }
        }
    }

    /// One column in this panel, which is narrow now that the related list
    /// shares it with the comments. Adaptive rather than fixed so a wider
    /// window can still fit two.
    private static let relatedColumns = [
        GridItem(.adaptive(minimum: 260, maximum: 460), spacing: 18)
    ]
}

struct YouTubeCommentView: View {
    let comment: YouTubeWatchReader.Comment
    /// Nil for a reply, which has no replies of its own to open.
    var onExpandReplies: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            body(of: comment)

            if comment.replies.isEmpty == false {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(comment.replies) { reply in
                        YouTubeCommentView(comment: reply)
                    }
                    if comment.hasMoreReplies {
                        // YouTube pages replies too — measured 10 handed over
                        // against a claimed 961 — so the thread never presents
                        // itself as whole when it is not.
                        Text("YouTube가 이만큼만 보냈습니다")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.leading, 46)
            }
        }
    }

    private func body(of comment: YouTubeWatchReader.Comment) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: comment.avatar) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Circle().fill(.quaternary)
            }
            .frame(width: 34, height: 34)
            .clipShape(.circle)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if comment.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(comment.author)
                        .font(.subheadline.weight(.semibold))
                    Text(comment.published)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(comment.text)
                    .font(.subheadline)
                    .textSelection(.enabled)
                HStack(spacing: 14) {
                    if comment.likes.isEmpty == false {
                        Label(comment.likes, systemImage: "hand.thumbsup")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if comment.isHearted {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.pink)
                    }
                    // YouTube's own "답글 3개", as a control. It used to be text
                    // — a label that named something the app could not reach.
                    if comment.replyLabel.isEmpty == false, let onExpandReplies {
                        Button {
                            onExpandReplies()
                        } label: {
                            Label(
                                comment.replyLabel,
                                systemImage: comment.repliesLoaded
                                    ? "chevron.up" : "chevron.down"
                            )
                            .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .contentShape(.hoverEffect, .capsule)
                        .hoverEffect(.highlight)
                        .disabled(comment.repliesLoaded)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct YouTubeRelatedRow: View {
    let tile: YouTubeCatalogReader.Tile

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: tile.artwork) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: 150, height: 84)
                .clipShape(.rect(cornerRadius: 10))
                if tile.duration.isEmpty == false {
                    Text(tile.duration)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.thinMaterial, in: .rect(cornerRadius: 4))
                        .padding(5)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(tile.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if tile.channel.isEmpty == false {
                    Text(tile.channel).font(.caption).foregroundStyle(.secondary)
                }
                if tile.metadata.isEmpty == false {
                    Text(tile.metadata).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
