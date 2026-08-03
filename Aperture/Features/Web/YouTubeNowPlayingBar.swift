import SwiftUI

/// What is playing, while the viewer is looking at something else.
///
/// Pulling the picture down puts the grid back and leaves the video running —
/// the playback pane is a page of its own, so browsing does not disturb it. This
/// says so, and is the way back.
///
/// **It replaced a corner miniplayer.** A small live picture is the obvious
/// thing to want here and it is what YouTube's own app does, but shrinking a
/// `WKWebView` that is playing means relaying out the page inside it, and on
/// this platform that flickered black however it was arranged — scaled instead
/// of resized, fixed reference size, none of it held. A bar costs nothing, says
/// the same thing, and does not claim to be a picture.
///
/// The artwork is the tile's own still, which the app already had.
struct YouTubeNowPlayingBar: View {
    let session: YouTubeWebSession

    var body: some View {
        HStack(spacing: 16) {
            // The whole left side is the way back, because that is the thing
            // someone reading this bar most wants to do.
            Button {
                session.returnToPlayback()
            } label: {
                HStack(spacing: 14) {
                    artwork
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.watching?.title ?? "")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if let channel = session.watching?.channel, channel.isEmpty == false {
                            Text(channel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: 340, alignment: .leading)
            }
            .buttonStyle(.plain)
            .contentShape(.hoverEffect, .rect(cornerRadius: 14))
            .hoverEffect(.highlight)
            .accessibilityLabel("재생 중: \(session.watching?.title ?? "")")
            .accessibilityHint("두 번 탭하면 영상으로 돌아갑니다")

            circle(session.playerState.isPlaying ? "pause.fill" : "play.fill",
                   label: session.playerState.isPlaying ? "일시정지" : "재생") {
                session.togglePlayPause()
            }

            circle("arrow.up.left.and.arrow.down.right", label: "영상으로 돌아가기") {
                session.returnToPlayback()
            }

            circle("xmark", label: "재생 닫기") {
                session.closeWatching()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 20)
        .padding(.vertical, 12)
        .glassBackgroundEffect(in: .capsule)
    }

    private var artwork: some View {
        AsyncImage(url: session.watchArtwork) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Rectangle().fill(.quaternary)
        }
        .frame(width: 76, height: 43)
        .clipShape(.rect(cornerRadius: 8))
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 48, height: 48)
                .contentShape(.hoverEffect, .circle)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The tile's own artwork, standing in for a picture that has not arrived.
///
/// **A black rectangle was what this used to be**, which reads as a failure
/// rather than as a wait. YouTube already handed the app a still of this exact
/// video when it drew the tile, so the loading state can show the thing that is
/// about to play.
///
/// Blurred and dimmed, and scaled past the frame so the blur has something to
/// bleed into rather than fading to the panel's edge. It is a backdrop, not a
/// thumbnail — the point is a lit surface of roughly the right colours, not a
/// picture to look at.
struct YouTubeArtworkBackdrop: View {
    let url: URL?

    var body: some View {
        ZStack {
            Rectangle().fill(.black)
            if let url {
                AsyncImage(url: url) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .blur(radius: 28)
                        // Past the frame, or the blur samples the edge and
                        // leaves a pale border all the way round.
                        .scaleEffect(1.25)
                        .overlay(.black.opacity(0.35))
                        .transition(.opacity)
                } placeholder: {
                    Color.clear
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}
