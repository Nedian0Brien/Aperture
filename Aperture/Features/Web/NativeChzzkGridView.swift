import SwiftUI

/// The app's own drawing of Chzzk's grids, from `ChzzkCatalogReader`.
///
/// Fails open to the page. If the reader comes back unusable — the site changed
/// shape, the route is one nobody measured — this surface is simply not shown
/// and `ChzzkExperienceView` leaves the web view visible. That is a weaker rule
/// than the Netflix surface's ("the web view is never revealed on a native
/// route"), and deliberately so: Netflix's own carousel is the bug this app
/// routes around, whereas Chzzk's own grid is a perfectly good grid. Showing it
/// is a downgrade, not a failure.
struct NativeChzzkGridView: View {
    let catalogue: ChzzkCatalogReader.Catalogue
    let open: (ChzzkCatalogReader.Tile) -> Void
    /// Nil where there is nothing more to ask for — the launch surface's
    /// preview, and any caller that does not own a page to scroll.
    var loadMore: (() -> Void)?
    var isLoadingMore = false
    var hasMore = false

    private static let spacing: CGFloat = 24
    private static let margin: CGFloat = 40

    /// The width the tiles actually have, measured rather than assumed.
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                ForEach(catalogue.sections) { section in
                    if section.tiles.isEmpty == false {
                        VStack(alignment: .leading, spacing: 16) {
                            if section.title.isEmpty == false {
                                Text(section.title)
                                    .font(.title2.weight(.semibold))
                            }

                            LazyVGrid(columns: columns(for: section), alignment: .leading, spacing: 28) {
                                ForEach(section.tiles) { tile in
                                    ChzzkTileView(tile: tile) { open(tile) }
                                }
                            }
                        }
                    }
                }

                // **What stands in for scrolling the page.** The viewer scrolls
                // this list, never the web view underneath, so the site's own
                // lazy load is never triggered by anything they do. Reaching the
                // end of what has been read is the signal to go and get more —
                // inside the `LazyVStack`, so it only appears once the rows
                // above it have.
                if hasMore, let loadMore {
                    endOfList
                        .onAppear(perform: loadMore)
                }
            }
            .padding(.horizontal, Self.margin)
            .padding(.vertical, 32)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width - Self.margin * 2
        } action: { width in
            contentWidth = width
        }
    }

    /// Something to reach, and something to look at while the page fetches.
    /// A bare zero-height sentinel would fire and then leave the viewer at a
    /// hard stop with no sign that anything was happening.
    private var endOfList: some View {
        HStack {
            Spacer()
            ProgressView()
                .tint(ChzzkDesignTokens.accent)
                .opacity(isLoadingMore ? 1 : 0)
            Spacer()
        }
        .frame(height: 56)
        .accessibilityLabel(isLoadingMore ? "더 불러오는 중" : "")
    }

    /// Columns that **fill** the row.
    ///
    /// `.adaptive(minimum:maximum:)` fits as many tiles as will go at the
    /// minimum and then leaves whatever is left over unused, which showed as a
    /// bare strip down the right of the window. `.flexible()` divides the
    /// measured width evenly instead, so the last column always reaches the
    /// margin — the count is chosen here and the widths follow from it.
    ///
    /// Clips are portrait, so a row of them at landscape width would be a
    /// column of very tall cards; they get a narrower target and therefore more
    /// per row, which is the shape the site gives them too.
    private func columns(for section: ChzzkCatalogReader.Section) -> [GridItem] {
        // Before the first layout there is nothing measured to divide. Adaptive
        // gets it approximately right for that one frame.
        guard contentWidth > 0 else {
            return [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: Self.spacing)]
        }
        let target = preferredTileWidth(for: section)
        let count = max(1, Int((contentWidth + Self.spacing) / (target + Self.spacing)))
        return Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: count)
    }

    private func preferredTileWidth(for section: ChzzkCatalogReader.Section) -> CGFloat {
        switch section.tiles.first?.kind {
        case .clip: 240
        case .category: 220
        default: 320
        }
    }
}

private struct ChzzkTileView: View {
    let tile: ChzzkCatalogReader.Tile
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            VStack(alignment: .leading, spacing: 10) {
                thumbnail

                HStack(alignment: .top, spacing: 10) {
                    if let avatar = tile.avatar {
                        AsyncImage(url: avatar) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(.quaternary)
                        }
                        .frame(width: 34, height: 34)
                        .clipShape(.circle)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(tile.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if tile.channel.isEmpty == false {
                            HStack(spacing: 4) {
                                Text(tile.channel)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if tile.isVerified {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.caption2)
                                        .foregroundStyle(ChzzkDesignTokens.accent)
                                        .accessibilityLabel("인증 마크")
                                }
                            }
                        }

                        if tile.category.isEmpty == false {
                            Text(tile.category)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var thumbnail: some View {
        // The site's own aspect: clips are portrait, everything else 16:9.
        // Measured in the thumbnail URL, which asks for o720x1280 on a clip.
        Color.clear
            .aspectRatio(tile.kind.aspectRatio, contentMode: .fit)
            .overlay {
                AsyncImage(url: tile.artwork) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .overlay(alignment: .topLeading) {
                if tile.isLive {
                    Text("LIVE")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.red, in: .rect(cornerRadius: 5))
                        .padding(8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if tile.viewers.isEmpty == false {
                    Text(tile.viewers)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: .rect(cornerRadius: 5))
                        .padding(8)
                }
            }
            .hoverEffect()
    }

    /// Read out as one phrase. The site's own `.blind` text says "…라이브 엔드로
    /// 이동", which is a navigation instruction rather than a description, so
    /// this is built from the fields instead.
    private var accessibilityLabel: String {
        [
            tile.isLive ? "라이브" : nil,
            tile.title.isEmpty ? nil : tile.title,
            tile.channel.isEmpty ? nil : tile.channel,
            tile.category.isEmpty ? nil : tile.category,
            tile.viewers.isEmpty ? nil : tile.viewers
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }
}
