import Foundation

/// Subtitles, audio tracks, quality and speed — everything the transport can
/// offer that is a list rather than a button.
///
/// All four come off YouTube's own player object, and all four are things
/// Netflix made the app work for. `NetflixTrackMenu` had to open Netflix's
/// popup, scrape it and close it again, and came back from the device with
/// nothing at all; quality Netflix never exposed. Here they are reads.
enum YouTubeTrackMenu {
    struct Track: Identifiable, Sendable, Hashable, Codable {
        /// Position in the player's own tracklist. **This is the id, and it has
        /// to be**: setting a subtitle track means handing back one of the
        /// objects YouTube gave, and an index is the only way to name one from
        /// Swift. The same bargain `NetflixCatalogReader.selectSeasonSource`
        /// makes with the season dropdown.
        let id: Int
        /// "한국어", "한국어 (자동 생성됨)" — YouTube's own label.
        let name: String
        let languageCode: String
        /// YouTube marks an automatic transcript `asr`.
        let isAutomatic: Bool
    }

    struct Quality: Identifiable, Sendable, Hashable, Codable {
        /// `hd1080`, `medium`, `auto` — what `setPlaybackQualityRange` takes.
        let id: String
        /// "1080p", "480p" — what YouTube shows a viewer.
        let label: String
        /// **Measured false on "1080p Premium"** for a non-Premium account,
        /// listed beside a playable "1080p" with the same `hd1080` level. An
        /// unplayable level offered in a menu is a control that does nothing.
        let isPlayable: Bool
    }

    struct Menus: Sendable, Equatable, Codable {
        var captions: [Track] = []
        var audio: [Track] = []
        var qualities: [Quality] = []
        var rates: [Double] = []
        /// Index into `captions`, or nil when subtitles are off. YouTube
        /// reports "off" as an empty object rather than as a missing key.
        var selectedCaption: Int?
        var selectedAudio: Int?
        var selectedQuality: String = ""
        var rate: Double = 1

        var isEmpty: Bool {
            captions.isEmpty && audio.isEmpty && qualities.isEmpty
        }
    }

    struct Raw: Decodable {
        struct RawTrack: Decodable {
            let index: Int
            let name: String
            let languageCode: String
            let isAutomatic: Bool
        }
        struct RawQuality: Decodable {
            let level: String
            let label: String
            let isPlayable: Bool
        }
        let ok: Bool
        let captions: [RawTrack]?
        let audio: [RawTrack]?
        let qualities: [RawQuality]?
        let rates: [Double]?
        let selectedCaption: Int?
        let selectedAudio: Int?
        let selectedQuality: String?
        let rate: Double?
    }

    static func decode(json: String) -> Menus? {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }

        func tracks(_ list: [Raw.RawTrack]?) -> [Track] {
            (list ?? []).map {
                Track(
                    id: $0.index,
                    name: $0.name,
                    languageCode: $0.languageCode,
                    isAutomatic: $0.isAutomatic
                )
            }
        }

        return Menus(
            captions: tracks(raw.captions),
            audio: tracks(raw.audio),
            // An unplayable level is dropped here rather than drawn disabled:
            // YouTube lists "1080p Premium" for accounts that cannot select it,
            // and a greyed row that exists to advertise an upsell is not
            // something this app should be drawing.
            qualities: (raw.qualities ?? [])
                .filter(\.isPlayable)
                .map { Quality(id: $0.level, label: $0.label, isPlayable: $0.isPlayable) },
            rates: raw.rates ?? [],
            selectedCaption: raw.selectedCaption,
            selectedAudio: raw.selectedAudio,
            selectedQuality: raw.selectedQuality ?? "",
            rate: raw.rate ?? 1
        )
    }
}
