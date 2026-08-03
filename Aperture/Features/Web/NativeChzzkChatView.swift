import SwiftUI

/// Live chat, drawn beside the player.
///
/// The page's own panel is hidden by `ChzzkPageTreatments` so the video keeps
/// the width; this is what stands in its place. Messages arrive from
/// `ChzzkChat`'s observer rather than a poll, so the list is append-only and
/// scrolls itself.
struct NativeChzzkChatView: View {
    let messages: [ChzzkChat.Message]
    /// Nil in the detached window, which has the system's own close control and
    /// does not need a second one.
    var toggleDetached: (() -> Void)?
    var isDetached = false
    var composer = ChzzkChat.Composer()
    var sendMessage: ((String) -> Void)?

    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.caption)
                Text("채팅")
                    .font(.subheadline.weight(.semibold))
                Spacer()

                if let toggleDetached {
                    Button(
                        isDetached ? "붙이기" : "분리",
                        systemImage: isDetached
                            ? "rectangle.trailinghalf.inset.filled.arrow.trailing"
                            : "rectangle.split.2x1"
                    ) {
                        toggleDetached()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help(isDetached ? "플레이어 옆으로 되돌리기" : "창으로 분리")
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if messages.isEmpty {
                ContentUnavailableView {
                    Label("채팅을 기다리는 중", systemImage: "bubble.left")
                } description: {
                    Text("새 메시지가 오면 여기에 표시됩니다.")
                }
                .frame(maxHeight: .infinity)
            } else {
                messageList
            }

            if composer.isPresent {
                Divider()
                compose
            }
        }
        .frame(width: 340)
        .glassBackgroundEffect()
    }

    /// The viewer's own words, carried to the site's own field.
    ///
    /// Disabled until the site says it will accept them — its send button is
    /// disabled while signed out, and that button is the only honest signal
    /// there is. The hint says so rather than letting a tap fail silently.
    private var compose: some View {
        HStack(spacing: 8) {
            TextField(
                composer.canSend ? "채팅 입력" : "로그인하면 채팅할 수 있습니다",
                text: $draft
            )
            .textFieldStyle(.plain)
            .font(.caption)
            .disabled(composer.canSend == false)
            .onSubmit(send)

            Button("보내기", systemImage: "paperplane.fill", action: send)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(composer.canSend == false || draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty == false else { return }
        sendMessage?(text)
        draft = ""
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(messages) { message in
                        ChatRow(message: message)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            // Chat is only useful at the bottom. Without animation this would
            // jump on every arrival, which on a busy channel is several times a
            // second.
            .onChange(of: messages.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }
}

private struct ChatRow: View {
    let message: ChzzkChat.Message

    var body: some View {
        // One wrapped paragraph, name then words, the way a chat client reads —
        // not a two-column layout that would waste the little width there is.
        (
            Text(message.author)
                .font(.caption.weight(.semibold))
                .foregroundStyle(authorColor)
            + Text("  ")
            + Text(message.text)
                .font(.caption)
                .foregroundStyle(.primary)
        )
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(message.author): \(message.text)")
    }

    /// The site gives each viewer a colour and writes it inline as
    /// `color: rgb(r, g, b)`. Falling back to secondary rather than to a guess
    /// keeps an unparsed value from turning every name invisible.
    ///
    /// **Lightened when it is too dark.** Those colours are chosen against the
    /// site's near-black chat panel; this one is visionOS glass, which takes its
    /// brightness from the room. The darker half of the palette came out barely
    /// readable there. The hue is kept — it is how regulars recognise each
    /// other — and only the luminance is raised, by mixing toward white until
    /// it clears the floor.
    private var authorColor: Color {
        let parts = message.color.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 3, parts.allSatisfy({ (0...255).contains($0) }) else {
            return .secondary
        }
        var (r, g, b) = (parts[0] / 255, parts[1] / 255, parts[2] / 255)

        // Rec. 709 luma, which tracks perceived brightness far better than a
        // plain average — pure blue would pass an average and still vanish.
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let floor = 0.62
        if luma < floor {
            let mix = (floor - luma) / (1 - luma)
            r += (1 - r) * mix
            g += (1 - g) * mix
            b += (1 - b) * mix
        }
        return Color(.sRGB, red: r, green: g, blue: b)
    }
}
