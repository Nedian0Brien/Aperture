import AVKit
import SwiftUI

struct SystemPlayerView: UIViewControllerRepresentable {
    let model: PlaybackModel

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        model.makePlayerViewController()
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.contextualActions = model.contextualActions
    }
}
