import Foundation
import Testing
@testable import Aperture

struct ChzzkChannelTests {
    /// **The label is the whole interface.** Measured on a live stream: the
    /// follow control is a `<button>` with no `aria-label`, no `aria-pressed`
    /// and a hashed class. Its visible text is both the state and the action —
    /// `팔로우` means "press to follow", `팔로잉` means the opposite.
    @Test
    func findsTheControlByItsLabelBecauseNothingElseIsOnIt() {
        for source in [ChzzkChannel.readSource, ChzzkChannel.toggleSource] {
            #expect(source.contains("팔로우"))
            #expect(source.contains("팔로잉"))
            // Scoped to the layout so a stray match elsewhere cannot be pressed.
            #expect(source.contains("#layout-body button"))
        }
    }

    /// **구독 and 구독 선물 sit in the same row and are paid.** An app that
    /// clicks a purchase control on the viewer's behalf is not something this
    /// repo builds; the site owns the account and the money.
    @Test
    func neverTouchesThePaidControls() {
        for source in [ChzzkChannel.readSource, ChzzkChannel.toggleSource] {
            #expect(source.contains("구독") == false)
        }
    }

    /// Pressing while signed out gets a login prompt, not a state change — so
    /// the label is read back rather than the app flipping its own copy.
    @Test
    func readsTheLabelBackAfterPressing() {
        let source = ChzzkChannel.toggleSource
        #expect(source.contains("button.click()"))
        #expect(source.contains("apFollowButton()"))
        // Read after a settle, not immediately.
        #expect(source.contains("setTimeout"))
    }

    @Test
    func decodesBothStates() throws {
        let following = try #require(ChzzkChannel.Follow(json: #"{"present":true,"following":true}"#))
        #expect(following.isPresent)
        #expect(following.isFollowing)

        let not = try #require(ChzzkChannel.Follow(json: #"{"present":true,"following":false}"#))
        #expect(not.isPresent)
        #expect(not.isFollowing == false)
    }

    /// A page with no follow control — or a locale whose labels this does not
    /// know — draws no button at all. A missing control is better than one that
    /// presses something else.
    @Test
    func aPageWithoutTheControlOffersNothing() throws {
        let absent = try #require(ChzzkChannel.Follow(json: #"{"present":false}"#))
        #expect(absent.isPresent == false)
        #expect(absent.isFollowing == false)
        #expect(ChzzkChannel.Follow().isPresent == false)
    }

    @Test(arguments: ["not json", "", #"{"nope":1}"#])
    func refusedReadsDecodeToNothing(_ raw: String) {
        #expect(ChzzkChannel.Follow(json: raw) == nil)
    }
}
