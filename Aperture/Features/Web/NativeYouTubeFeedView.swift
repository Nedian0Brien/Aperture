import SwiftUI

/// Draws the feed the app read out of YouTube's page.
///
/// The layout follows what YouTube shows rather than reinventing it: a grid of
/// 16:9 tiles, with Shorts shelves kept as horizontal rows of portrait tiles
/// because that is what they are. Mixing the two shapes into one grid is the
/// obvious simplification and it is wrong — measured 720×404 landscape artwork
/// against a 720×1280 portrait Short.
///
/// **The web view is never revealed here.** Every state, including "the read
/// failed", has a native surface, for the same reason the Netflix browse
/// surface does: letting the page through is how a viewer ends up interacting
/// with YouTube's own grid, which is the thing this exists to route around.
struct NativeYouTubeFeedView: View {
    let session: YouTubeWebSession

    private let columns = [GridItem(.adaptive(minimum: 320, maximum: 420), spacing: 24)]


    var body: some View {
        Group {
            if let feed = session.feed, feed.isUsable {
                grid(feed)
            } else if session.isFeedLoading || session.didAttemptFeed == false {
                loading
            } else if session.isFeedUnreadable {
                unreadable
            } else {
                // Read, and genuinely empty — a channel with no uploads, a
                // history that has been cleared. Telling someone the read
                // failed when YouTube simply had nothing sends them retrying
                // forever.
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func grid(_ feed: YouTubeCatalogReader.Feed) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if let channel = feed.channel, channel.isUsable {
                    channelHeader(channel)
                } else if session.routeTitle.isEmpty == false {
                    // Search, and anything else no sidebar row stands for. The
                    // grid used to be unlabelled here while the sidebar still
                    // lit "홈".
                    Text(session.routeTitle)
                        .font(.title2.weight(.semibold))
                }
                ForEach(feed.sections) { section in
                    if section.isShorts {
                        shortsShelf(section)
                    } else {
                        videoSection(section)
                    }
                }
            }
            .padding(28)
        }
    }

    private func channelHeader(_ channel: YouTubeCatalogReader.ChannelHeader) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let banner = channel.banner {
                AsyncImage(url: banner) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(height: 140)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: 16))
            }
            HStack(spacing: 16) {
                AsyncImage(url: channel.avatar) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 72, height: 72)
                .clipShape(.circle)

                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name).font(.title2.weight(.semibold))
                    if channel.handle.isEmpty == false {
                        Text(channel.handle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if channel.facts.isEmpty == false {
                        Text(channel.facts).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button {
                    session.toggleSubscribe()
                } label: {
                    Label(
                        channel.isSubscribed ? "구독 중" : "구독",
                        systemImage: channel.isSubscribed ? "checkmark" : "plus"
                    )
                }
                .buttonStyle(.borderedProminent)
                .hoverEffect(.highlight)
                .disabled(channel.isSubscribed)
                .accessibilityLabel(
                    channel.isSubscribed
                        ? "\(channel.name) 구독 중"
                        : "\(channel.name) 구독"
                )
            }
        }
    }

    private func videoSection(_ section: YouTubeCatalogReader.Section) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if section.title.isEmpty == false {
                Text(section.title)
                    .font(.title3.weight(.semibold))
            }
            LazyVGrid(columns: columns, spacing: 28) {
                ForEach(section.tiles) { tile in
                    // The artwork is the button; the channel underneath is its
                    // own. Wrapping the whole tile and then nesting a second
                    // button inside it is the shape that overlaps under a gaze.
                    //
                    // Both labelled, never trailing: a trailing closure binds to
                    // the last function parameter, which put the tile's own open
                    // action on the channel and left tapping the artwork doing
                    // nothing at all.
                    YouTubeTileView(
                        tile: tile,
                        onOpen: { session.open(tile) },
                        onOpenChannel: { session.openChannel(href: tile.channelHref) }
                    )
                }
            }
        }
    }

    private func shortsShelf(_ section: YouTubeCatalogReader.Section) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(section.title.isEmpty ? "Shorts" : section.title,
                  systemImage: "rectangle.portrait.on.rectangle.portrait")
                .font(.title3.weight(.semibold))
            ScrollView(.horizontal) {
                LazyHStack(spacing: 20) {
                    ForEach(section.tiles) { tile in
                        Button {
                            session.open(tile)
                        } label: {
                            YouTubeShortTileView(tile: tile)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }

    private var loading: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("피드를 읽는 중")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        // The read sweeps the page and takes seconds; a bare spinner with no
        // transition makes the surface flick between states.
        .transition(.opacity)
    }

    private var empty: some View {
        // The platform's own empty state rather than a hand-rolled stack of an
        // icon and a label, which is what this was.
        ContentUnavailableView(
            "표시할 항목이 없습니다",
            systemImage: "tray",
            description: Text("YouTube가 이 화면에 아무것도 주지 않았습니다.")
        )
    }

    private var unreadable: some View {
        ContentUnavailableView {
            Label("피드를 읽지 못했습니다", systemImage: "exclamationmark.triangle")
        } description: {
            // Worth telling apart from an ordinary failure: YouTube mounts
            // nothing into a document it considers hidden, and that reads as an
            // empty feed with no other clue.
            if session.feed?.wasHidden == true {
                Text("페이지가 백그라운드 상태였습니다. 다시 시도하면 대개 해결됩니다.")
            } else {
                Text("YouTube의 화면 구조가 바뀌었을 수 있습니다.")
            }
        } actions: {
            Button("다시 시도") {
                Task { await session.refreshFeed() }
            }
            .buttonStyle(.borderedProminent)
            .hoverEffect(.highlight)
        }
    }
}

/// One 16:9 tile: artwork, then the title and the two metadata lines YouTube
/// already wrote.
struct YouTubeTileView: View {
    let tile: YouTubeCatalogReader.Tile

    /// Opening the video. Supplied by the grid; the tile owns its own button so
    /// the artwork and the channel row can be two targets rather than one
    /// nested inside the other.
    var onOpen: (() -> Void)?
    /// Opening the channel. Nil where there is nowhere to go.
    var onOpenChannel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                onOpen?()
            } label: {
                artworkBlock
            }
            .buttonStyle(.plain)
            .accessibilityLabel(videoLabel)

            HStack(alignment: .top, spacing: 10) {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        onOpen?()
                    } label: {
                        Text(tile.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .contentShape(.hoverEffect, .rect(cornerRadius: 8))
                    .hoverEffect(.highlight)
                    .accessibilityHidden(true)

                    if tile.channel.isEmpty == false {
                        // Its own target rather than a row of text. The channel
                        // used to be reachable only through a long pinch, which
                        // is where a secondary action belongs and not where a
                        // primary route does.
                        channelRow
                    }
                    if tile.metadata.isEmpty == false {
                        Text(tile.metadata)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Everything VoiceOver should hear about the video, in one sentence,
    /// instead of an image and three unlabelled runs of text.
    private var videoLabel: String {
        var parts = [tile.title]
        if tile.channel.isEmpty == false { parts.append(tile.channel) }
        if tile.metadata.isEmpty == false { parts.append(tile.metadata) }
        if tile.duration.isEmpty == false { parts.append(tile.duration) }
        if tile.kind == .playlist { parts.append(String(localized: "믹스 재생목록")) }
        if let progress = tile.progress, progress > 0 {
            parts.append(String(localized: "\(Int(progress * 100))퍼센트 시청함"))
        }
        return parts.joined(separator: ", ")
    }

    private var artworkBlock: some View {
        Group {
            ZStack(alignment: .bottomTrailing) {
                artwork
                if tile.duration.isEmpty == false {
                    Text(tile.duration)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        // A material rather than opaque black. This window is
                        // translucent, and a black box on it reads as a hole
                        // rather than as a badge sitting on the artwork.
                        .background(.thinMaterial, in: .rect(cornerRadius: 6))
                        .padding(8)
                }
            }
            .overlay(alignment: .bottom) { progressBar }
            // The system reads this for gaze highlighting; without it the whole
            // tile lights as a plain rectangle rather than as the rounded
            // artwork the viewer can see. The lesson is the Netflix grid's.
            .contentShape(.hoverEffect, .rect(cornerRadius: 14))
            // Highlight alone is flat at this size. Growing slightly under gaze
            // is what the platform's own media grids do, and it reads as the
            // tile coming toward you.
            .hoverEffect { effect, isActive, _ in
                effect.scaleEffect(isActive ? 1.05 : 1)
            }
        }
    }

    /// The channel name, as a control when there is somewhere to go.
    ///
    /// Drawn *beside* the tile's own button rather than inside it: two nested
    /// buttons overlap under a gaze on visionOS, and the system cannot tell
    /// which one is being looked at.
    @ViewBuilder
    private var channelRow: some View {
        if let onOpenChannel, tile.channelHref.isEmpty == false {
            Button(action: onOpenChannel) {
                Text(tile.channel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .contentShape(.hoverEffect, .capsule)
            .hoverEffect(.highlight)
            .accessibilityLabel("채널 \(tile.channel) 열기")
        } else {
            Text(tile.channel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var artwork: some View {
        AsyncImage(url: tile.artwork) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Rectangle().fill(.quaternary)
        }
        .aspectRatio(tile.kind.aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14))
        // Reports where this tile is, so a video opened from it can be seen to
        // come from here. Reporting only — the tile's own size never changes.
        // See `YouTubeHero`.
        .heroAnchor(.tile, videoID: tile.videoID)
        .overlay(alignment: .topLeading) {
            if tile.kind == .playlist {
                Label("믹스", systemImage: "list.and.film")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(.thinMaterial, in: .capsule)
                    .padding(8)
            }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if let url = tile.avatar {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Circle().fill(.quaternary)
            }
            .frame(width: 34, height: 34)
            .clipShape(.circle)
        }
    }

    /// YouTube draws this on the history and playlist routes and nowhere else —
    /// measured 0 of 22 on home and 0 of 100 on subscriptions — so its absence
    /// here is YouTube's answer rather than a gap in the read.
    @ViewBuilder
    private var progressBar: some View {
        if let progress = tile.progress, progress > 0 {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.regularMaterial)
                    Rectangle()
                        // YouTube's red, not `DesignTokens.accent` — that one is
                        // Netflix's, and it is close enough to be missed.
                        .fill(DesignTokens.Service.youtube)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 4)
            .clipShape(.rect(cornerRadius: 2))
            .padding(.horizontal, 2)
            .padding(.bottom, 2)
        }
    }
}

/// A Short. Portrait, no duration badge, and the view count where a landscape
/// tile puts its metadata row.
struct YouTubeShortTileView: View {
    let tile: YouTubeCatalogReader.Tile

    /// Scales with the viewer's type size, so a Short's caption has somewhere
    /// to go instead of clipping. The artwork keeps 9:16 either way.
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 190

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: tile.artwork) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(width: width, height: width * 16 / 9)
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.hoverEffect, .rect(cornerRadius: 14))
            .hoverEffect { effect, isActive, _ in
                effect.scaleEffect(isActive ? 1.05 : 1)
            }

            Text(tile.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if tile.metadata.isEmpty == false {
                Text(tile.metadata)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [tile.title, tile.metadata, String(localized: "Shorts")]
                .filter { $0.isEmpty == false }
                .joined(separator: ", ")
        )
    }
}
