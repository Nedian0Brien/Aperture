#if DEBUG
import SwiftUI
import UIKit

/// Renders the native browse rows to a PNG in the app container, so what the
/// headset is showing can be looked at from the Mac.
///
/// This exists because the device cannot be screenshotted. Despite an earlier
/// note in HANDOFF claiming otherwise, this Apple Vision Pro advertises
/// neither `Capture Screenshot` nor `Screen Recording` — both `devicectl`
/// commands are refused with CoreDeviceError 1001, and the 58 capabilities it
/// does advertise contain neither. Writing a file and pulling it with
/// `devicectl device copy from` is the channel that works.
///
/// Two things had to be worked around, and both are worth knowing before
/// trusting a capture:
///
/// * **Lazy containers do not materialise.** The first version rendered the
///   live `NativeCatalogView`, whose `ScrollView` + `LazyVStack` produced a
///   completely black PNG. The capture therefore composes the same row and
///   tile views inside plain stacks.
/// * **`AsyncImage` loads after the render.** Artwork is fetched up front and
///   handed to the tile views, or every tile would be a grey placeholder.
///
/// What it still cannot show: this is an offscreen re-render, not the
/// composited window, so the glass background, the web view behind, and the
/// system chrome are all absent. Layout, ordering, sizing and type are real.
enum NetflixCatalogSnapshot {
    static let fileName = "apshot.png"

    /// Bounded because this renders eagerly — the whole catalogue at full size
    /// would be a very large image for no extra information.
    private static let maxRows = 4
    private static let maxTilesPerRow = 6

    @MainActor
    static func capture(
        _ catalogue: NetflixCatalogReader.Catalogue,
        session: NetflixWebSession,
        width: Double = 1440
    ) async -> URL? {
        let rows = catalogue.rows.prefix(maxRows).map { row in
            var trimmed = row
            trimmed.tiles = Array(row.tiles.prefix(maxTilesPerRow))
            return trimmed
        }
        let artwork = await fetchArtwork(for: rows, billboard: catalogue.billboard)

        // The session has to be injected explicitly: ImageRenderer builds its
        // content outside any view hierarchy, so the environment is empty and
        // the first version trapped on a missing NetflixWebSession.
        let content = VStack(alignment: .leading, spacing: 34) {
            if let billboard = catalogue.billboard {
                NativeBillboardView(billboard: billboard, resolveArtwork: { artwork[$0] })
            }
            ForEach(rows) { row in
                NativeCatalogRowView(
                    row: row,
                    resolveArtwork: { artwork[$0.artwork] },
                    eager: true,
                    open: { _ in }
                )
            }
        }
        .environment(session)
        .frame(width: width, alignment: .leading)
        .padding(.vertical, 28)
        .background(.black)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        guard let image = renderer.uiImage,
              let data = image.pngData(),
              let url = FileManager.default
                .urls(for: .documentDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent(fileName) else { return nil }

        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Fetches the artwork the capture will draw. This doubles as the check
    /// that these URLs load from `URLSession` at all — the same path
    /// `AsyncImage` takes, with no cookies attached by us.
    private static func fetchArtwork(
        for rows: [NetflixCatalogReader.Row],
        billboard: NetflixCatalogReader.Billboard?
    ) async -> [URL?: UIImage] {
        let urls = rows.flatMap(\.tiles).compactMap(\.artwork)
            + [billboard?.background, billboard?.logo].compactMap { $0 }
        var out: [URL?: UIImage] = [:]

        await withTaskGroup(of: (URL, UIImage?).self) { group in
            for url in urls {
                group.addTask {
                    guard let (data, _) = try? await URLSession.shared.data(from: url) else {
                        return (url, nil)
                    }
                    return (url, UIImage(data: data))
                }
            }
            for await (url, image) in group {
                if let image { out[url] = image }
            }
        }
        return out
    }
}
#endif
