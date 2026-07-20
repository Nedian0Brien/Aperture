import SwiftUI

struct PlaybackAvailabilityView: View {
    let title: CatalogTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Available with playback")
                .font(.headline)

            if title.playbackFeatures.hasSubtitles {
                Label("Subtitles", systemImage: "captions.bubble")
            }
            if title.playbackFeatures.hasAlternateAudio {
                Label("Alternate audio", systemImage: "waveform")
            }
            if title.playbackFeatures.supportsSpatialAudio {
                Label("Spatial Audio", systemImage: "airpodspro")
            }
            if title.isSpatial {
                Label("3D video", systemImage: "visionpro")
            }
            if title.playbackFeatures.supportsPictureInPicture {
                Label("Picture in Picture", systemImage: "pip")
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .contain)
    }
}
