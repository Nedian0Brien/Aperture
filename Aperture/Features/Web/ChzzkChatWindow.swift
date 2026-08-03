import SwiftUI

/// Chat pulled off into a window of its own.
///
/// **This is the opt-in shape, not the default.** Normally chat is an ornament
/// hanging off the player's trailing edge: its own surface, floating beside the
/// picture, but following the window it belongs to. That is what a viewer wants
/// almost always, and it costs them nothing to place.
///
/// Detaching is for when they want chat somewhere specific — across the room,
/// or above the picture — which only a real window can do. It is reached by a
/// button rather than happening on its own, and the same button in here puts it
/// back.
///
/// It closes when the stream ends, so nobody is left with a dead panel floating
/// in the room.
struct ChzzkChatWindowView: View {
    @Environment(ChzzkWebSession.self) private var session

    var body: some View {
        NativeChzzkChatView(
            messages: session.chatMessages,
            toggleDetached: { session.setChatDetached(false) },
            isDetached: true,
            composer: session.chatComposer,
            sendMessage: { session.sendChat($0) }
        )
        .frame(minWidth: 300, idealWidth: 360, maxWidth: 520,
               minHeight: 400, idealHeight: 760)
    }
}
