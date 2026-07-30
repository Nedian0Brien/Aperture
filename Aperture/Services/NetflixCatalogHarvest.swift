#if DEBUG
import Foundation

/// Dumps what `NetflixCatalogReader` sees to a file, so the native browse UI
/// can be judged against a real page without reading it off a headset.
///
/// This started as the viability probe for native rows, carrying its own copy
/// of the DOM logic. Now that the reader exists that copy is gone: two
/// extractions of the same page would drift, and the row-title rule — the one
/// hook with no `data-uia` to anchor it — is exactly the thing that must not
/// be maintained twice. What remains is the file and the glance summary.
///
/// Pull it with
///
/// ```
/// xcrun devicectl device copy from --device <DEVICE> \
///   --domain-type appDataContainer --domain-identifier com.nedian.aperture \
///   --source Documents --destination ./docs
/// ```
enum NetflixCatalogHarvest {
    static let fileName = "apharvest.json"

    /// What the caller shows without opening the file.
    struct Summary: Sendable {
        let rows: Int
        let tiles: Int
        let titledRows: Int
        let withArtwork: Int
        let withName: Int
        let path: String
        let fileURL: URL?

        /// Deliberately blunt: the probe answers one question, and the answer
        /// should not need interpreting.
        var verdict: String {
            guard rows > 0 else {
                return "No rows found. Run this on a signed-in browse page."
            }
            guard tiles > 0 else { return "\(rows) rows, but no tiles carried a jbv link." }
            if withArtwork == tiles, withName == tiles, titledRows == rows {
                return "Viable: every row has a title and every tile artwork and a name."
            }
            return "Partial: \(titledRows)/\(rows) row titles, "
                + "\(withArtwork)/\(tiles) artwork, \(withName)/\(tiles) names."
        }
    }

    static func summarize(
        _ catalogue: NetflixCatalogReader.Catalogue,
        fileURL: URL?
    ) -> Summary {
        let tiles = catalogue.rows.flatMap(\.tiles)
        return Summary(
            rows: catalogue.rows.count,
            tiles: tiles.count,
            titledRows: catalogue.rows.filter { $0.title.isEmpty == false }.count,
            withArtwork: tiles.filter { $0.artwork != nil }.count,
            withName: tiles.filter { $0.title.isEmpty == false }.count,
            path: catalogue.path,
            fileURL: fileURL
        )
    }
}
#endif
