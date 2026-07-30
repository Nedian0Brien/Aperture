import SwiftUI

/// The browse catalogue, drawn natively from what `NetflixCatalogReader` read
/// out of the page.
///
/// This exists to take Netflix's carousel out of the interaction path. Its
/// rows page a screen at a time for a mouse, cannot be gaze-scrolled, and
/// re-index themselves between a press and the click — a defect measured on
/// device and reproducible in stock Safari, which three separate attempts
/// failed to suppress from outside its bundle. Rows drawn here scroll with
/// real momentum and Look to Scroll, and a tap opens what it was pointed at
/// because nothing moves underneath it.
///
/// The web view is still there, behind this, still signed in and still the
/// thing that plays. This is a reading of the page, not a replacement for it.
struct NativeCatalogView: View {
    @Environment(NetflixWebSession.self) private var session

    let catalogue: NetflixCatalogReader.Catalogue

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 34) {
                if let billboard = catalogue.billboard {
                    NativeBillboardView(billboard: billboard)
                        .padding(.bottom, 6)
                }

                ForEach(catalogue.rows) { row in
                    NativeCatalogRowView(
                        row: row,
                        isExtending: session.isExtending(row.id),
                        isExhausted: session.isExhausted(row.id),
                        extend: { Task { await session.extendRow(row.id) } },
                        open: { session.openTitle($0) }
                    )
                }
            }
            .padding(.vertical, 28)
        }
        .scrollIndicators(.hidden)
#if DEBUG
        // The headset does not support devicectl screenshots, so "did the
        // native UI actually mount" is otherwise only answerable by asking
        // someone to put it on.
        .onAppear {
            fputs("[apCatalog] native rows on screen: \(catalogue.rows.count) rows,"
                + " \(catalogue.rows.reduce(0) { $0 + $1.tiles.count }) tiles\n", stderr)
        }
#endif
        .overlay(alignment: .top) {
            // Reading a title out of Netflix's modal takes a second or so, and
            // nothing else on screen changes while it does — without this a
            // tap looks like it missed.
            if session.isCatalogueLoading || session.isOpeningTitle {
                ProgressView()
                    .padding(10)
                    .glassBackgroundEffect(in: .capsule)
                    .padding(.top, 8)
            }
        }
    }
}

/// Rendered by both the live UI and the DEBUG snapshot, which is the point:
/// a snapshot that draws its own approximation of a row proves nothing about
/// the row.
///
/// `resolveArtwork` exists for the snapshot alone. `AsyncImage` loads after
/// `ImageRenderer` has already finished, so a captured row would be a wall of
/// grey placeholders; handing the image in lets the capture show what the
/// headset shows. It returns nil in the live UI, which takes the AsyncImage
/// path exactly as before.
struct NativeCatalogRowView: View {
    let row: NetflixCatalogReader.Row
    var resolveArtwork: (NetflixCatalogReader.Tile) -> UIImage? = { _ in nil }
    /// Draws the tiles in a plain `HStack` instead of a scrolling lazy one.
    /// For the DEBUG snapshot only: `ImageRenderer` never materialises lazy
    /// containers, so a captured row came out as a title over empty space.
    var eager = false
    var isExtending = false
    var isExhausted = false
    var extend: () -> Void = {}
    let open: (NetflixCatalogReader.Tile) -> Void

    /// Netflix's own slot is 262pt wide at a 1440px window. Matching it keeps
    /// the density viewers already read the catalogue at, rather than making
    /// this feel like a different product.
    private var tileWidth: Double {
        row.kind == .ranked ? 190 : 262
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(row.title)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 34)

            if eager {
                HStack(spacing: 14) { tiles }
                    .padding(.horizontal, 34)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        tiles
                        loadMore
                    }
                    .padding(.horizontal, 34)
                    // Give the hover effects room to grow into rather than
                    // clipping them at the row's bounds.
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    /// Netflix keeps only a recycling window of a row in the page, so the
    /// rest has to be fetched by paging its carousel behind the scenes. It
    /// reports no row length, so this cannot be a progress bar and cannot
    /// know it is the last press until the press returns nothing.
    @ViewBuilder
    private var loadMore: some View {
        if isExhausted == false {
            Button(action: extend) {
                VStack(spacing: 10) {
                    if isExtending {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.right").font(.title2)
                    }
                    Text(isExtending ? "가져오는 중" : "더 보기")
                        .font(.callout)
                }
                .frame(width: 132, height: tileWidth / row.kind.aspectRatio)
                .contentShape(.hoverEffect, .rect(cornerRadius: 12))
                .hoverEffect(.highlight)
            }
            .buttonStyle(.plain)
            .disabled(isExtending)
        }
    }

    @ViewBuilder
    private var tiles: some View {
        ForEach(row.tiles) { tile in
            NativeCatalogTileView(
                tile: tile,
                width: tileWidth,
                aspectRatio: row.kind.aspectRatio,
                resolved: resolveArtwork(tile)
            ) {
                open(tile)
            }
        }
    }
}

struct NativeCatalogTileView: View {
    let tile: NetflixCatalogReader.Tile
    let width: Double
    let aspectRatio: Double
    /// Pre-fetched artwork, for the DEBUG snapshot only. Nil in the live UI.
    var resolved: UIImage?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            artwork
                .frame(width: width, height: width / aspectRatio)
                .clipShape(.rect(cornerRadius: 12))
                // The system reads this for gaze highlighting; without it the
                // whole tile lights as a plain rectangle.
                .contentShape(.hoverEffect, .rect(cornerRadius: 12))
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tile.title)
    }

    @ViewBuilder
    private var artwork: some View {
        if let resolved {
            Image(uiImage: resolved).resizable().scaledToFill()
        } else {
            asyncArtwork
        }
    }

    @ViewBuilder
    private var asyncArtwork: some View {
        AsyncImage(url: tile.artwork) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                // A title with no artwork is still a title worth opening, so
                // the name carries it rather than leaving a dead rectangle.
                fallback
            default:
                Rectangle().fill(.quaternary)
            }
        }
    }

    private var fallback: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Text(tile.title)
                .font(.caption)
                .multilineTextAlignment(.center)
                .padding(8)
        }
    }
}

/// The hero at the top of the page, drawn natively.
///
/// Netflix gives the billboard no addressable id — its play and info controls
/// are `<button>`s with no href — so these buttons press its buttons rather
/// than navigating anywhere themselves. The title itself is artwork, not
/// text: `billboard-logo` is the only place the name appears.
struct NativeBillboardView: View {
    @Environment(NetflixWebSession.self) private var session

    let billboard: NetflixCatalogReader.Billboard
    /// Pre-fetched artwork, for the DEBUG snapshot only. See
    /// `NativeCatalogRowView` for why `AsyncImage` cannot be captured.
    var resolveArtwork: (URL) -> UIImage? = { _ in nil }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            background
                .frame(height: 420)
                .clipped()
            // Netflix's own artwork carries no scrim, and the type below sits
            // straight on it.
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.35), .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: 14) {
                if let logo = billboard.logo {
                    logoImage(logo)
                        .frame(maxWidth: 300, maxHeight: 130, alignment: .leading)
                }

                if billboard.metadata.isEmpty == false {
                    Text(billboard.metadata)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if billboard.synopsis.isEmpty == false {
                    Text(billboard.synopsis)
                        .font(.body)
                        .lineLimit(3)
                        .frame(maxWidth: 620, alignment: .leading)
                }

                HStack(spacing: 14) {
                    if billboard.hasPlay {
                        Button {
                            session.pressBillboard("play")
                        } label: {
                            Label("재생", systemImage: "play.fill")
                                .padding(.horizontal, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                    }

                    if billboard.hasMoreInfo {
                        Button("상세 정보", systemImage: "info.circle") {
                            session.pressBillboard("moreInfo")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 4)
            }
            .padding(34)
        }
        .frame(height: 420)
        .clipShape(.rect(cornerRadius: 18))
        .padding(.horizontal, 34)
    }

    @ViewBuilder
    private var background: some View {
        if let url = billboard.background, let resolved = resolveArtwork(url) {
            Image(uiImage: resolved).resizable().scaledToFill()
        } else {
            AsyncImage(url: billboard.background) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
        }
    }

    @ViewBuilder
    private func logoImage(_ url: URL) -> some View {
        if let resolved = resolveArtwork(url) {
            Image(uiImage: resolved).resizable().scaledToFit()
        } else {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFit()
                }
            }
        }
    }
}

/// Covers the page while the reader builds the catalogue.
///
/// Without it the web catalogue renders, sits there for a few seconds, and is
/// then replaced by the native rows — which reads as the app changing its mind
/// rather than as loading.
struct NativeCatalogLoadingView: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            VStack(spacing: 18) {
                BrandMarkView()
                    .accessibilityHidden(true)
                ProgressView()
                    .controlSize(.large)
            }
        }
        .ignoresSafeArea()
    }
}

/// A title's detail, as a real visionOS sheet.
///
/// The text comes out of Netflix's own modal, which is opened in the page and
/// never shown. Reading it rather than revealing it is what keeps the
/// catalogue where the viewer left it — the page sits at its own scroll
/// position, nothing like the native rows', so showing it read as the
/// catalogue jumping to the top and back.
///
/// Play presses the modal's own play button, so Netflix decides what playing
/// means and the app never constructs a playback URL of its own.
struct NativeTitleDetailView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let detail: NetflixCatalogReader.TitleDetail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AsyncImage(url: detail.artwork) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(height: 300)
                .clipped()

                VStack(alignment: .leading, spacing: 18) {
                    Text(detail.name)
                        .font(.largeTitle.weight(.semibold))

                    if detail.facts.isEmpty == false {
                        Text(detail.facts)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    if detail.hasPlay {
                        Button {
                            session.playTitleDetail()
                        } label: {
                            Label("재생", systemImage: "play.fill")
                                .frame(maxWidth: 220)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DesignTokens.accent)
                    }

                    if detail.synopsis.isEmpty == false {
                        Text(detail.synopsis)
                            .font(.body)
                    }

                    if detail.cast.isEmpty == false {
                        detailRow("출연", detail.cast)
                    }

                    if detail.genres.isEmpty == false {
                        detailRow("장르", detail.genres)
                    }
                }
                .padding(28)
            }
        }
        .frame(minWidth: 620, minHeight: 640)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("완료") { dismiss() }
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
        }
    }
}
