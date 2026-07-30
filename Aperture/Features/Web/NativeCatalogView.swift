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
                ForEach(catalogue.rows) { row in
                    NativeCatalogRowView(row: row) { tile in
                        session.presentedTitleID = tile.jbv
                    }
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
            if session.isCatalogueLoading {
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
                    LazyHStack(spacing: 14) { tiles }
                        .padding(.horizontal, 34)
                        // Give the hover effects room to grow into rather than
                        // clipping them at the row's bounds.
                        .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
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
