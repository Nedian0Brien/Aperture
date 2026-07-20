import Foundation

struct PlaybackFeatures: Hashable, Codable, Sendable {
    var introEndSeconds: Double?
    var hasSubtitles: Bool
    var hasAlternateAudio: Bool
    var supportsSpatialAudio: Bool
    var supportsPictureInPicture: Bool

    init(
        introEndSeconds: Double? = nil,
        hasSubtitles: Bool = true,
        hasAlternateAudio: Bool = true,
        supportsSpatialAudio: Bool = false,
        supportsPictureInPicture: Bool = true
    ) {
        self.introEndSeconds = introEndSeconds
        self.hasSubtitles = hasSubtitles
        self.hasAlternateAudio = hasAlternateAudio
        self.supportsSpatialAudio = supportsSpatialAudio
        self.supportsPictureInPicture = supportsPictureInPicture
    }
}
