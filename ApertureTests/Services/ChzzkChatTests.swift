import Foundation
import Testing
@testable import Aperture

struct ChzzkChatTests {
    // MARK: - The injected script

    /// Same rule as every other injection here: the site's class names are
    /// CSS-module hashes and would rot on its next build.
    ///
    /// Matched on the hash *shape* (`_item_17fea_113`) rather than on `._`,
    /// which this script trips over honestly — `window.__apChzzkChat` contains
    /// it, and the first version of this test failed on the guard variable
    /// rather than on a selector.
    @Test
    func readsNoHashedClassNames() throws {
        let hashed = try Regex(#"\._[a-zA-Z]+_[a-z0-9]{4,}_?[0-9]*"#)
        #expect(ChzzkChat.source.firstMatch(of: hashed) == nil)
    }

    /// The handles measured as stable on a live stream.
    @Test
    func anchorsOnThePanelIDAndTheNicknameButton() {
        let source = ChzzkChat.source
        #expect(source.contains("aside-chatting"))
        #expect(source.contains(#"button[aria-haspopup="true"]"#))
        #expect(source.contains(".blind"))
    }

    /// Chat is faster than any poll that is cheap enough to run: the page keeps
    /// a window of about 33 rows and drops the rest, so a slow poll loses
    /// messages outright.
    @Test
    func observesRatherThanPolls() {
        let source = ChzzkChat.source
        #expect(source.contains("MutationObserver"))
        #expect(source.contains("subtree: true"))
    }

    /// The panel is created and destroyed as the viewer moves between streams
    /// and browse routes, and none of that is a document load — so the observer
    /// has to be re-attached on a tick rather than once at startup.
    @Test
    func reattachesWhenThePanelIsReplaced() {
        let source = ChzzkChat.source
        #expect(source.contains("setInterval(attach"))
        #expect(source.contains("attachedTo"))
    }

    @Test
    func failsOpen() {
        let source = ChzzkChat.source
        #expect(source.contains("try"))
        #expect(source.contains("catch"))
        // A row is offered at most once, or a re-entrant mutation would post
        // the same message repeatedly.
        #expect(source.contains("WeakSet"))
    }

    // MARK: - Decoding what the bridge posts

    @Test
    func decodesAMeasuredMessage() throws {
        let message = try #require(ChzzkChat.Message(
            body: [
                "author": "칼바람장인123",
                "text": "밍버지..",
                "color": "169,107,178",
                "emoticons": ["https://ssl.pstatic.net/static/nng/glive/icon/b_16.gif"]
            ],
            id: 7
        ))
        #expect(message.id == 7)
        #expect(message.author == "칼바람장인123")
        #expect(message.text == "밍버지..")
        #expect(message.color == "169,107,178")
        #expect(message.emoticons.count == 1)
    }

    /// Emoticon-only lines arrive with empty text, and the climb can overshoot
    /// onto the panel heading, which arrives with an empty author. Neither is
    /// something a viewer can read.
    @Test(arguments: [
        ["author": "", "text": "채팅"],
        ["author": "someone", "text": ""],
        ["text": "no author key"],
        ["author": "no text key"]
    ])
    func dropsRowsThatAreNotReadableMessages(_ body: [String: String]) {
        #expect(ChzzkChat.Message(body: body, id: 1) == nil)
    }

    @Test
    func dropsBodiesThatAreNotMessagesAtAll() {
        #expect(ChzzkChat.Message(body: "not a dictionary", id: 1) == nil)
        #expect(ChzzkChat.Message(body: 42, id: 1) == nil)
    }

    /// Colour is optional; a message without one must still arrive.
    @Test
    func colourIsOptional() throws {
        let message = try #require(ChzzkChat.Message(body: ["author": "a", "text": "b"], id: 1))
        #expect(message.color.isEmpty)
        #expect(message.emoticons.isEmpty)
    }

    // MARK: - Sending

    /// **The send button is the login signal, not the field.** Measured on a
    /// live stream signed out: the `textarea` is *not* disabled, while the
    /// button beside it labelled `채팅` is. Reading the field would say sending
    /// is possible when it is not.
    @Test
    func readsWhetherSendingIsPossibleFromTheButton() {
        let source = ChzzkChat.composerSource
        #expect(source.contains("textarea"))
        #expect(source.contains("send.disabled") || source.contains("!send.disabled"))
        #expect(source.contains("'채팅'"))
    }

    /// React holds the field's value in its own state, so a plain assignment is
    /// not there when the button is pressed — the same native-setter trick the
    /// search measurement needed.
    @Test
    func typesThroughTheNativeSetter() {
        let source = ChzzkChat.sendSource(message: "안녕")
        #expect(source.contains("HTMLTextAreaElement.prototype"))
        #expect(source.contains("new Event('input'"))
        // The field is not inside a form, so Enter is the fallback, not the plan.
        #expect(source.contains("send.click()"))
        #expect(source.contains("Enter"))
    }

    /// A message with a quote or a backslash must not be able to break out of
    /// the script.
    @Test
    func messagesAreEncodedNotInterpolatedRaw() {
        let source = ChzzkChat.sendSource(message: #"a"b\c"#)
        // JSON-encoded: the quote becomes \" and the backslash becomes \\.
        #expect(source.contains(#"var text = "a\"b\\c""#))
    }

    @Test
    func decodesTheComposerState() throws {
        let composer = try #require(ChzzkChat.Composer(
            json: #"{"present":true,"canSend":false,"placeholder":"채팅에 참여하려면 로그인 해주세요"}"#
        ))
        #expect(composer.isPresent)
        #expect(composer.canSend == false)
    }

    @Test
    func aPageWithNoComposerOffersNone() throws {
        let composer = try #require(ChzzkChat.Composer(json: #"{"present":false}"#))
        #expect(composer.isPresent == false)
        #expect(composer.canSend == false)
    }

    // MARK: - The page's own panel

    /// The app draws chat itself, so the page's panel is moved out of the way —
    /// otherwise the viewer gets two chats side by side and the video keeps the
    /// narrower half.
    @Test
    func theTreatmentMovesThePagesOwnChatPanelAside() {
        #expect(ChzzkPageTreatments.chatPanelCSS.contains("#aside-chatting"))
        #expect(ChzzkPageTreatments.css.contains("#aside-chatting"))
    }

    /// **The panel must keep being laid out.** Its message list is virtualised
    /// against its own height, and the app's chat reads that list — so a
    /// `display: none` panel renders almost nothing and starves the native
    /// panel. Measured on a live stream with the rule injected at document
    /// start: 35 rows untreated, 3 with `display: none`, 37 off-screen.
    @Test
    func thePanelIsMovedRatherThanUndisplayed() {
        let css = ChzzkPageTreatments.chatPanelCSS
        #expect(css.contains("display: none") == false, "a display:none chat panel stops rendering rows")
        #expect(css.contains("visibility: hidden") == false, "same problem: an unrendered list has nothing to read")
        #expect(css.contains("position: absolute"))
        // Height is what the virtualisation keys off.
        #expect(css.contains("height: 100vh"))
    }
}
