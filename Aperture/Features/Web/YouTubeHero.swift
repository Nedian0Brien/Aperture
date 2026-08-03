import SwiftUI

/// Where a video's picture is, and where it is going.
///
/// **Nothing here takes part in layout, and that is the entire point.**
///
/// This started as `matchedGeometryEffect`, which is not a render transform: a
/// follower genuinely adopts the source's frame. The follower was the grid's
/// tile, so opening a video grew a cell from 320pt to 1000pt over the length of
/// an animation — and a cell changing size inside a `LazyVGrid` re-lays out the
/// whole grid, every frame of it. On top of that the tile is an `AsyncImage`,
/// so a small still was being resampled to three times its size sixty times a
/// second. That is the flicker, and the stutter.
///
/// `anchorPreference` only reports. The tile stays exactly the size the grid
/// gave it, the watching surface stays the size its panel gave it, and the
/// thing that actually flies is one lightweight image drawn in an overlay above
/// the window — where it can move without anybody having to re-lay anything
/// out.
struct YouTubeHeroKey: Hashable {
    enum Role: Hashable {
        /// The tile in the grid, where a viewing starts from.
        case tile
        /// The picture on the watching surface, where it lands.
        case stage
    }

    let role: Role
    let videoID: String
}

struct YouTubeHeroAnchors: PreferenceKey {
    static let defaultValue: [YouTubeHeroKey: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [YouTubeHeroKey: Anchor<CGRect>],
        nextValue: () -> [YouTubeHeroKey: Anchor<CGRect>]
    ) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

extension View {
    /// Publishes where this view is, without changing anything about it.
    func heroAnchor(_ role: YouTubeHeroKey.Role, videoID: String?) -> some View {
        anchorPreference(key: YouTubeHeroAnchors.self, value: .bounds) { anchor in
            guard let videoID, videoID.isEmpty == false else { return [:] }
            return [YouTubeHeroKey(role: role, videoID: videoID): anchor]
        }
    }
}

/// The thing that flies: the tile's own still, and nothing else.
///
/// One image, drawn once at a fixed size and transformed from there. It is not
/// the live picture and does not try to be — it is on screen for four tenths of
/// a second, and by the time it lands the real one is behind it.
struct YouTubeHeroImage: View {
    let url: URL?
    let cornerRadius: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Rectangle().fill(.black)
        }
        .background(.black)
        .clipShape(.rect(cornerRadius: cornerRadius))
        // Rasterised, so moving it is a transform on one bitmap rather than a
        // resample of a JPEG per frame.
        .drawingGroup()
        .allowsHitTesting(false)
    }
}
