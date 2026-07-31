import Foundation

/// Netflix's audio and subtitle tracks, read from and written to its own
/// player object.
///
/// **This was a hundred and sixty lines of DOM acrobatics until it was
/// measured.** The first version opened Netflix's audio-and-subtitles popup,
/// scraped `[role="menuitemradio"]` rows out of it, and closed it again — the
/// only reason the viewer did not see that happen was that Netflix's chrome is
/// held at `opacity: 0`. It also did not work: pressing the toggle twice per
/// read opened and closed the menu in the same breath, and the device round
/// came back with `tracks: audio 0, subtitles 0`.
///
/// The player object simply has the lists. Measured on device:
///
/// ```
/// timedTextList = array[36] of {trackId, bcp47, displayName, trackType,
///                               rawTrackType, isNoneTrack, isForcedNarrative,
///                               isImageBased, ...}
/// audioList     = array[3]  of {trackId, bcp47, displayName, channels,
///                               isNative, surroundFormatLabel, ...}
/// audio         = {displayName: "한국어 [원어]", channels: "2.0", ...}
/// ```
///
/// No menu is opened, nothing is scraped, and a choice is applied by handing
/// the track object back rather than by pressing a row and hoping. The cost is
/// the same one the rest of the player now pays: this is a private API. See
/// `NetflixPlayerAPI`.
///
/// Tracks are keyed by `trackId`, which Netflix supplies. The DOM version had
/// to key by label because position was unstable; that problem is gone too.
enum NetflixTrackMenu {
    struct Track: Codable, Hashable, Sendable, Identifiable {
        let id: String
        let label: String
        /// Netflix's own note about the track — "5.1", "Dolby Atmos",
        /// "원어" — which is the sort of thing a menu should say and the DOM
        /// version had no way to know.
        let detail: String?
        let isSelected: Bool
    }

    struct Tracks: Codable, Equatable, Sendable {
        var audio: [Track] = []
        var subtitles: [Track] = []

        var isEmpty: Bool { audio.isEmpty && subtitles.isEmpty }
    }

    enum Kind: String, Sendable, Codable {
        case audio
        case subtitles
    }

    static func decode(json: String) -> Tracks? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Tracks.self, from: data)
    }
}
