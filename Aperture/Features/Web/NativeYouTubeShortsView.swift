import SwiftUI

/// A Short, drawn as what it is.
///
/// Portrait, no scrubber, and the primary control is *next*. The landscape
/// watch surface this replaces offered a scrub bar across thirty seconds and no
/// way to move on, which got both halves of the interaction wrong.
///
/// The picture is YouTube's own — the web view, sized to the portrait shape the
/// video reports — and everything around it is the app's.
struct NativeYouTubeShortsView: View {
    let session: YouTubeWebSession

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            ZStack(alignment: .bottomLeading) {
                PersistentYouTubeWebView(session: session, isActive: true, pane: .playback)
                    // 9:16, which is what the element reports — measured
                    // 720×1280 on every Short opened.
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 24))

                if let short = session.short {
                    caption(short)
                }
            }
            .padding(28)

            Spacer(minLength: 0)
        }
        // Ornaments rather than an overlay hung off the frame with negative
        // padding, which is what this used to be. Furniture belongs outside the
        // window on this platform, and an overlay inside it is the shape the
        // Netflix transport found does not render over a `WKWebView` at all.
        .ornament(attachmentAnchor: .scene(.trailing), contentAlignment: .center) {
            pager
        }
        .ornament(attachmentAnchor: .scene(.topTrailing), contentAlignment: .center) {
            Button {
                session.closeShort()
            } label: {
                Image(systemName: "xmark")
                    .padding(14)
            }
            .buttonStyle(.borderless)
            .contentShape(.hoverEffect, .circle)
            .hoverEffect(.highlight)
            .glassBackgroundEffect(in: .circle)
            .accessibilityLabel("Shorts 닫기")
        }
        .task(id: session.short?.videoID) {
            // The route moves under the app when YouTube pages itself, so the
            // read is keyed on the id rather than run once.
            if session.short?.title.isEmpty ?? true { await session.readShort() }
        }
    }

    private func caption(_ short: YouTubeShortsReader.Short) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(short.title)
                .font(.headline)
                .lineLimit(3)
            Button {
                session.openChannel(href: short.channelHref)
            } label: {
                Text(short.channel).font(.subheadline)
            }
            .buttonStyle(.plain)
            .contentShape(.hoverEffect, .capsule)
            .hoverEffect(.highlight)
            .disabled(short.channelHref.isEmpty)
            .accessibilityLabel("채널 \(short.channel) 열기")

            Button {
                session.toggleLike()
            } label: {
                Label(
                    short.likes.isEmpty ? "좋아요" : short.likes,
                    systemImage: short.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                )
                .font(.caption)
            }
            .buttonStyle(.bordered)
            .hoverEffect(.highlight)
            .accessibilityLabel(short.isLiked ? "좋아요 취소" : "좋아요")
        }
        .padding(20)
        .frame(maxWidth: 320, alignment: .leading)
        // A material, not black. On a translucent window an opaque box reads as
        // a hole punched through it — the platform wants the caption to sit on
        // the picture, not to cover it.
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
        .padding(20)
    }

    /// Up and down, which is the whole of a Shorts feed. Both are YouTube's own
    /// controls pressed in the page — the app never picks the next video.
    private var pager: some View {
        VStack(spacing: 18) {
            pagerButton(
                systemImage: "chevron.up",
                label: "이전 Short",
                enabled: session.short?.hasPrevious == true
            ) {
                session.pageShort(next: false)
            }
            pagerButton(
                systemImage: "chevron.down",
                label: "다음 Short",
                enabled: session.short?.hasNext == true
            ) {
                session.pageShort(next: true)
            }
        }
    }

    private func pagerButton(
        systemImage: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2)
                .padding(18)
        }
        .buttonStyle(.borderless)
        // Without a hover shape the system lights the button's bounding box
        // rather than the circle the viewer can see.
        .contentShape(.hoverEffect, .circle)
        .hoverEffect { effect, isActive, _ in
            effect.scaleEffect(isActive ? 1.08 : 1)
        }
        .glassBackgroundEffect(in: .circle)
        .disabled(enabled == false || session.isPagingShort)
        .accessibilityLabel(label)
    }
}
