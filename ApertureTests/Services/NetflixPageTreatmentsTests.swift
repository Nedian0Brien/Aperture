import Testing
@testable import Aperture

/// These guard the treatment layer's internal consistency. They cannot tell
/// you whether Netflix still renders a hook — that needs a signed-in page,
/// which no unit test can reach — so the live check lives in Settings ▸ Web
/// Compatibility. What these do catch is the failure that hid the last
/// breakage for so long: a selector updated in one place and left stale in
/// another, with everything still compiling and failing open.
@Suite("Page treatment selectors")
struct NetflixPageTreatmentsTests {
    @Test("every required hook is actually used by the injected script", arguments: NetflixPageTreatments.requiredHooks)
    func requiredHookIsUsed(hook: NetflixPageTreatments.Hook) {
        #expect(
            NetflixPageTreatments.source.contains(hook.selector),
            "\(hook.selector) is declared required — and reported on in Settings — but the script never uses it"
        )
    }

    @Test("required hooks are unique")
    func hooksAreUnique() {
        let selectors = NetflixPageTreatments.requiredHooks.map(\.selector)
        #expect(Set(selectors).count == selectors.count)
    }

    /// Netflix moved its member UI to hashed CSS-in-JS class names, so these
    /// once-load-bearing selectors now match nothing. They are listed here
    /// by name to keep them from being reintroduced by a copy-paste or a
    /// revert — a dead selector costs a feature and reports no error.
    @Test("retired class-name hooks stay retired", arguments: [
        ".lolomo",
        ".lolomoRow",
        ".title-card",
        ".pinning-header",
        ".tabbed-primary-navigation",
        ".rowContainer",
        ".handleNext",
        ".handlePrev",
        ".slider-refocus",
        ".boxart-container"
    ])
    func retiredHookIsAbsent(selector: String) {
        #expect(
            NetflixPageTreatments.source.contains(selector) == false,
            "\(selector) belongs to Netflix's retired markup and matches nothing"
        )
    }

    /// Instrumented on device: between pointerdown and click the card under
    /// an unmoving pointer changed identity by five slots — one viewport —
    /// with no drift and no change to the transform or the scroll offset.
    /// The press is therefore the only trustworthy statement of intent.
    @Test("a tap opens what was under the pointer when it was pressed")
    func tapHonoursThePressTarget() {
        #expect(NetflixPageTreatments.source.contains("pressTarget"))
        #expect(NetflixPageTreatments.source.contains("titleIdAt"))
        #expect(NetflixPageTreatments.source.contains("'pointerdown', onPress"))
        #expect(NetflixPageTreatments.source.contains("'click', onTap"))
    }

    /// The replacement click must not re-enter the guard that issued it.
    @Test("the redirected click is not itself redirected")
    func redirectDoesNotRecurse() {
        #expect(NetflixPageTreatments.source.contains("redirecting"))
    }

    /// The window must never pan horizontally: Netflix's row tracks overflow
    /// far past the viewport, and without this the whole document scrolls
    /// sideways and rubber-bands.
    @Test("the viewport is pinned against horizontal panning")
    func viewportIsPinned() {
        #expect(NetflixPageTreatments.source.contains("overflow-x: clip"))
        #expect(NetflixPageTreatments.source.contains("overscroll-behavior: none"))
    }

    /// Every injected block is wrapped so a selector miss degrades to stock
    /// Netflix instead of a broken page.
    @Test("the script still fails open")
    func scriptFailsOpen() {
        #expect(NetflixPageTreatments.source.contains("fail open"))
        #expect(NetflixPageTreatments.disableSource.contains("__nvTreatments"))
    }
}

@Suite("Row scrolling")
struct NetflixRowScrollingTests {
    /// The two overrides that make a paging carousel scroll: a real scroll
    /// port, and a track whose position is no longer owned by `translateX`.
    @Test("rows are promoted to real scroll containers")
    func rowsBecomeScrollContainers() {
        #expect(NetflixRowScrolling.source.contains("overflow-x: auto"))
        #expect(NetflixRowScrolling.source.contains("transform: none"))
    }

    /// The order matters and is easy to lose: cards must be pinned to pixels
    /// before the track is asked to size to its content, or the two feed each
    /// other and a fourteen-card row inflates past sixteen thousand pixels.
    @Test("cards are pinned in pixels so the track can size to content")
    func cardsArePinnedBeforeTrackGrows() {
        #expect(NetflixRowScrolling.source.contains("--ap-slot"))
        #expect(NetflixRowScrolling.source.contains("width: max-content"))
        #expect(NetflixRowScrolling.source.contains("getBoundingClientRect().width"))
    }

    /// Netflix only holds a recycling window, so the arrows must still reach
    /// its pager once the loaded cards run out — otherwise a row dead-ends
    /// a few screens in.
    @Test("edge presses fall through to Netflix's pager")
    func edgePressesRecycle() {
        #expect(NetflixRowScrolling.source.contains("landAfterRecycle"))
        #expect(NetflixRowScrolling.source.contains("EDGE_SLOP"))
    }

    /// Inside the window the arrow is ours, and React must never see it.
    @Test("in-window presses are intercepted in the capture phase")
    func inWindowPressesAreIntercepted() {
        #expect(NetflixRowScrolling.source.contains("stopPropagation"))
        #expect(NetflixRowScrolling.source.contains("'click', onClick, true"))
    }

    @Test("row scrolling stays off watch and sign-in pages")
    func rowScrollingIsBrowseOnly() {
        #expect(NetflixRowScrolling.source.contains("'/browse'"))
        #expect(NetflixRowScrolling.source.contains("'/search'"))
    }

    /// The restyled arrows and the tap-target correction fix problems that
    /// exist under Netflix's own paging too, so they must not be gated on
    /// this experiment — they live in the always-on treatments.
    @Test("arrow restyling and tap correction do not depend on this switch")
    func sharedFixesAreNotGatedOnRowScrolling() {
        #expect(NetflixRowScrolling.source.contains("border-radius") == false)
        #expect(NetflixRowScrolling.source.contains("pressTarget") == false)
        #expect(NetflixPageTreatments.source.contains("border-radius: 50%"))
        #expect(NetflixPageTreatments.source.contains("pressTarget"))
    }

    @Test("row scrolling has its own kill switch")
    func rowScrollingHasOwnSwitch() {
        #expect(NetflixRowScrolling.defaultsKey != NetflixPageTreatments.defaultsKey)
        #expect(NetflixRowScrolling.defaultsKey != NativeVideoHandoff.defaultsKey)
    }
}

@Suite("Native video handoff")
struct NativeVideoHandoffTests {
    /// The handoff must stay scoped to watch pages: firing it on browse
    /// would throw billboard trailers and hover previews into the system
    /// player.
    @Test("handoff is limited to watch routes")
    func handoffIsWatchOnly() {
        #expect(NativeVideoHandoff.source.contains("'/watch'"))
        #expect(NativeVideoHandoff.source.contains("/watch/"))
    }

    @Test("handoff uses the WebKit fullscreen entry point")
    func handoffUsesWebKitFullscreen() {
        #expect(NativeVideoHandoff.source.contains("webkitEnterFullscreen"))
        #expect(NativeVideoHandoff.source.contains("webkitSupportsFullscreen"))
    }

    /// Leaving the system player is a decision the viewer made; the script
    /// must not drag them back into it.
    @Test("handoff respects the viewer leaving fullscreen")
    func handoffRespectsExit() {
        #expect(NativeVideoHandoff.source.contains("webkitendfullscreen"))
    }

    @Test("handoff has its own kill switch, separate from page treatments")
    func handoffHasOwnSwitch() {
        #expect(NativeVideoHandoff.defaultsKey != NetflixPageTreatments.defaultsKey)
    }
}
