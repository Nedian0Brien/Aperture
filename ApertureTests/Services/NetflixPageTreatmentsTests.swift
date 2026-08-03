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

    /// These belong to Netflix's `/browse` redesign, which replaced its
    /// class-name hooks with hashed CSS-in-JS. On that surface they match
    /// nothing, and a dead selector costs a feature while reporting no error.
    ///
    /// **Corrected 2026-08-01.** An earlier version of this list also held
    /// `.lolomo`, `.lolomoRow`, `.rowContainer`, `.title-card`,
    /// `.slider-refocus`, `.boxart-container`, `.handleNext` and
    /// `.handlePrev`, on the belief that the redesign had reached the whole
    /// site. It has not. Measured signed in: Series, Films, New & Hot and My
    /// List still serve the legacy `lolomo` markup — 5 to 8 `.lolomoRow` and
    /// 25 to 66 `.title-card-container` each, with `.handleNext` as the pager
    /// — and `NetflixCatalogReader` now reads it. Treating live markup as
    /// retired is what left the native catalogue covering one tab of six.
    @Test("hooks retired with the browse redesign stay retired", arguments: [
        ".pinning-header",
        ".tabbed-primary-navigation"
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
        #expect(NetflixRowScrolling.defaultsKey != NetflixCatalogReader.defaultsKey)
    }
}

@Suite("Windowed playback")
struct NetflixInlinePlayerTests {
    /// The load-bearing choice of the whole direction. Writing `currentTime`
    /// goes around Netflix's player and only survives inside what it has
    /// already fetched, so it cannot be the route a scrubber takes — only the
    /// fallback for when pressing Netflix's own bar did not land.
    @Test("seeking presses Netflix's timeline first and writes currentTime only as a fallback")
    func seekPrefersTheTimeline() {
        let source = NetflixInlinePlayer.source
        #expect(source.contains("timeline-bounding-box"))
        #expect(source.contains("seekThroughTimeline"))
        #expect(source.contains("seekDirect"))
        // The fallback is bounded by what is in hand.
        #expect(source.contains("bufferedWindow"))
    }

    /// Dispatching is not landing. A control that quietly does nothing is
    /// worse than one that refuses out loud, so an unmoved playhead falls
    /// through to the bounded write rather than being assumed to have worked.
    @Test("a timeline seek that does not land falls through")
    func timelineSeekIsVerified() {
        #expect(NetflixInlinePlayer.source.contains("timeline-missed"))
        #expect(NetflixInlinePlayer.source.contains("arrived"))
    }

    /// **Not a stylistic choice.** The seek aims at a point along Netflix's
    /// timeline, and an element that is not laid out has no rectangle to aim
    /// at — `display: none` would take the scrubber out along with the chrome.
    /// `pointer-events` is safe beside it: it governs hit testing of real
    /// input, and `dispatchEvent` does not hit-test.
    @Test("Netflix's chrome is hidden with opacity, never with display")
    func chromeIsHiddenWithoutUnlayingItOut() {
        let source = NetflixInlinePlayer.source
        #expect(source.contains("[data-uia=\"controls-standard\"]{opacity:0 !important;"))
        #expect(source.contains("pointer-events:none !important;"))
        #expect(source.contains("controls-standard\"]{display:none") == false)
    }

    /// A double tap on the picture put the page into element fullscreen, where
    /// the transport ornament, the close button and the dimming toggle all
    /// vanish — WebKit presents fullscreen outside our window. Measured on
    /// device after the guard was deleted along with the in-page transport:
    /// `ev=dblclick fs=0` → `fullscreenchange fs=1`.
    ///
    /// Registered on `window` because that is the earliest node in the capture
    /// path, and stopping propagation only: cancelling the event suppressed
    /// whatever visionOS reveals its own fullscreen chrome from.
    ///
    /// Asserted against the *call* rather than the bare word — the rule is
    /// written down beside the code, so the word is in the file either way.
    /// This suite has been caught by that before.
    @Test("a double tap on the picture cannot take the window away")
    func doubleTapIsGuarded() {
        let source = NetflixInlinePlayer.source
        #expect(source.contains("window.addEventListener(SURFACE_EVENTS[i], onSurface, true)"))
        #expect(source.contains("stopImmediatePropagation"))
        #expect(source.contains("e.preventDefault()") == false)
        // Anything built to be pressed is let through by its markup, so Skip
        // Intro and the next-episode card keep working without being named.
        #expect(source.contains("isTrusted"))
        #expect(source.contains("closest(PRESSABLE)"))
    }

    /// A tap on the picture summons the transport or puts it away. It is
    /// *reported* rather than acted on, because what it toggles is a SwiftUI
    /// ornament the page knows nothing about — and it is passed on to Netflix
    /// as well, since a tap that silently disables Netflix's own handling is
    /// how Skip Intro stops working. Only the double tap is swallowed.
    @Test("a tap on the picture is reported and still reaches Netflix")
    func surfaceTapIsReported() {
        let source = NetflixInlinePlayer.source
        #expect(source.contains("postMessage({ tap: true })"))
        #expect(source.contains("var SURFACE_EVENTS = ['click', 'dblclick'];"))
        // The swallow is scoped to the double tap, inside the handler.
        #expect(source.contains("if (e.type === 'dblclick') {"))
    }

    /// The window takes the video's shape, and the scrubber draws what is
    /// actually in hand. Both come from the same report.
    @Test("the page reports the shape and the buffer, not just the clock")
    func stateCarriesShapeAndBuffer() {
        let source = NetflixInlinePlayer.source
        for key in ["aspect:", "bufferedStart:", "bufferedEnd:", "rate:"] {
            #expect(source.contains(key))
        }
        var state = NetflixInlinePlayer.State()
        state.aspectRatio = 2.39
        #expect(state.hasAspectRatio)
        // Nonsense shapes are refused rather than handed to the window.
        state.aspectRatio = 0
        #expect(state.hasAspectRatio == false)
        state.aspectRatio = 40
        #expect(state.hasAspectRatio == false)
    }
}

/// The route that actually seeks, and the one place this app calls something
/// undocumented. These guard the properties that make that defensible: it
/// fails open, it is reached in the right content world, and it is the current
/// path rather than the one Netflix removed.
@Suite("Player API")
struct NetflixPlayerAPITests {
    /// `netflix.cadmium.*` was the old namespace and Netflix removed it. A
    /// published example still uses it, which is exactly the trap.
    @Test("the accessor takes the current path, not the removed one")
    func usesTheCurrentAccessor() {
        let source = NetflixPlayerAPI.probeSource
        #expect(source.contains("appContext"))
        #expect(source.contains("playerApp"))
        #expect(source.contains("getAllPlayerSessionIds"))
        #expect(source.contains("getVideoPlayerBySessionId"))
        #expect(source.contains("netflix.cadmium") == false)
    }

    /// Netflix takes milliseconds; everything else in this app is seconds.
    @Test("seek converts to milliseconds")
    func seekIsMilliseconds() {
        let source = NetflixPlayerAPI.seekSource(to: 12.5)
        #expect(source.contains("12.5 * 1000"))
        #expect(source.contains("player.seek("))
    }

    /// Every source answers with a boolean rather than throwing, because the
    /// caller's whole job is to fall back to the DOM routes when Netflix has
    /// moved the object. An undocumented API that disappears must degrade, not
    /// break.
    @Test("every source fails open to false")
    func sourcesFailOpen() {
        for source in [
            NetflixPlayerAPI.seekSource(to: 1),
            NetflixPlayerAPI.playSource,
            NetflixPlayerAPI.pauseSource
        ] {
            #expect(source.contains("return false"))
            #expect(source.contains("catch (e) { return false; }"))
        }
        #expect(NetflixPlayerAPI.probeSource.contains("return !!("))
    }

#if DEBUG
    /// The survey exists because three guesses about this page have been wrong
    /// in a row. It has to report the surface, and it has to hunt for the
    /// preview images specifically — that is the second thing Supercut has
    /// that this does not.
    @Test("the survey enumerates and hunts for the preview images")
    func surveyLooksForPreviews() {
        let source = NetflixPlayerAPI.surveySource
        #expect(source.contains("getOwnPropertyNames"))
        #expect(source.contains("image|thumb|trick|preview|progress|storyboard"))
        // A missing global is the likeliest failure and has a specific cause
        // worth naming in the log rather than reporting as a generic miss.
        #expect(source.contains("wrong content world"))
    }
#endif
}

@Suite("Docking")
struct NativeVideoHandoffTests {
    /// The opposite of what this file used to assert, and deliberately so.
    /// While fullscreen was the only player, handing the element to the system
    /// player was the worse of two routes because it took Netflix's UI with
    /// it. As an opt-in beside a windowed player that keeps everything, its
    /// single legible loss is the point — and it is the only route that leaves
    /// the app with no transport to draw.
    @Test("the handoff goes through the system player")
    func usesTheSystemPlayer() {
        let source = NativeVideoHandoff.source
        #expect(source.contains("webkitEnterFullscreen"))
        #expect(source.contains("webkitbeginfullscreen"))
        #expect(source.contains("webkitendfullscreen"))
        // Element fullscreen is the other route, and is not this one.
        #expect(source.contains("requestFullscreen") == false)
    }

    /// Nothing docks on its own. An earlier version entered as soon as a watch
    /// route appeared and armed a `pointerdown` listener when that was
    /// refused, which threw viewers into the system player on their first tap
    /// anywhere — and the gesture it was working around does not exist:
    /// `WKWebView` runs app script with `forceUserGesture:YES`.
    @Test("docking is asked for, never assumed")
    func dockingIsExplicit() {
        let source = NativeVideoHandoff.source
        #expect(source.contains("armGesture") == false)
        #expect(source.contains("addEventListener('pointerdown'") == false)
        #expect(NativeVideoHandoff.enterSource.contains("enter()"))
    }

    /// The app hears about both edges, because caption mirroring is armed on
    /// one and disarmed on the other.
    @Test("both edges are reported")
    func bothEdgesReported() {
        #expect(NativeVideoHandoff.source.contains("report('docked')"))
        #expect(NativeVideoHandoff.source.contains("report('undocked')"))
        #expect(NetflixPlayerMetadata.setCaptionsSource(mirrored: true).contains("true"))
        #expect(NetflixPlayerMetadata.setCaptionsSource(mirrored: false).contains("false"))
    }

    /// Mirrored captions are for the one surface where Netflix's own are gone.
    /// In the window they are on screen, and two sets is worse than either.
    @Test("mirroring is off until the picture is docked")
    func mirroringIsArmedNotDefault() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("var mirroring = false;"))
        #expect(source.contains("if (!video || !mirroring) { return; }"))
        // The track exists either way: creating it lazily meant the handover
        // happened with `tracks=0` and the captions came out mangled.
        #expect(source.contains("return mirroring ? 'showing' : 'hidden';"))
    }
}

/// The tracks come off Netflix's player object now. What they replace was a
/// hundred and sixty lines that opened Netflix's own popup, scraped it, and
/// closed it — and that came back from the device with nothing at all.
@Suite("Track menus")
struct NetflixTrackMenuTests {
    /// Measured shapes, not assumed ones:
    /// `array[36] of {trackId, bcp47, displayName, ..., surroundFormatLabel}`.
    @Test("both lists and both current selections are read in one call")
    func readsListsAndSelections() {
        let source = NetflixPlayerAPI.trackListSource
        for name in ["getTimedTextTrackList", "getTimedTextTrack",
                     "getAudioTrackList", "getAudioTrack"] {
            #expect(source.contains(name))
        }
        #expect(source.contains("displayName"))
        #expect(source.contains("surroundFormatLabel"))
        // No menu is opened and nothing is pressed any more.
        #expect(source.contains("menuitemradio") == false)
        #expect(source.contains("control-audio-subtitle") == false)
    }

    /// Keyed by the id Netflix supplies, and applied by handing its own track
    /// object back. The DOM version had to key by label because position was
    /// unstable; that problem is gone with the DOM.
    @Test("a choice hands back Netflix's own track object")
    func selectionPassesTheTrackBack() {
        let source = NetflixPlayerAPI.selectTrackSource(kind: .subtitles, id: "T:2:0;1;ko")
        #expect(source.contains("setTimedTextTrack(list[i])"))
        #expect(source.contains("getTimedTextTrackList()"))
        // The ids carry separators, so they have to be embedded as JSON.
        #expect(source.contains("\"T:2:0;1;ko\""))
        #expect(NetflixPlayerAPI.selectTrackSource(kind: .audio, id: "A:1")
            .contains("setAudioTrack(list[i])"))
    }

    /// Nothing read means no menu at all, rather than a menu that opens onto
    /// nothing. Netflix's own control is still in the page behind it.
    @Test("an empty read is representable")
    func emptyReadIsRepresentable() {
        #expect(NetflixTrackMenu.Tracks().isEmpty)
        let decoded = NetflixTrackMenu.decode(json: #"{"audio":[],"subtitles":[]}"#)
        #expect(decoded?.isEmpty == true)
        #expect(NetflixTrackMenu.decode(json: "not json") == nil)
    }
}

/// One 320x180 JPEG per ten seconds, whole rather than a slice of a sprite
/// sheet — measured, so there is no offset arithmetic anywhere.
@Suite("Scrub preview")
struct ScrubPreviewTests {
    @Test("the frame is asked for in milliseconds and comes back as a data URL")
    func frameIsADataURL() {
        let source = NetflixPlayerAPI.trickPlayFrameSource(atSeconds: 60)
        #expect(source.contains("getTrickPlayFrame("))
        #expect(source.contains("60.0 * 1000"))
        #expect(source.contains("data:image/"))
        #expect(source.contains("btoa("))
    }

    /// Every failure says what it saw. A preview that fails silently is one
    /// nobody can fix from a log — and one round was lost to exactly that,
    /// because the only reporting path was a container check that a valid
    /// frame never reached.
    ///
    /// The bytes are checked against the file's own magic number before being
    /// encoded: measured on device, `image` is a `Uint8Array` beginning
    /// `255,216,255,224` — a JPEG. Anything that is not an image would encode
    /// to a data URL that decodes to nothing at all.
    @Test("an unexpected container is reported, not swallowed")
    func unknownContainerIsReported() {
        let source = NetflixPlayerAPI.trickPlayFrameSource(atSeconds: 1)
        for container in ["Uint8Array", "ArrayBuffer", "raw.buffer"] {
            #expect(source.contains(container))
        }
        #expect(source.contains("function fail(why)"))
        #expect(source.contains("not image bytes; head="))
        #expect(source.contains("0xFF") && source.contains("0xD8"))
    }

    /// `String.fromCharCode.apply` on a whole JPEG overruns the argument
    /// limit, and one character at a time is slow enough to feel during a drag.
    @Test("the bytes are encoded in chunks")
    func encodingIsChunked() {
        #expect(NetflixPlayerAPI.trickPlayFrameSource(atSeconds: 1).contains("8192"))
    }
}

@Suite("Caption mirroring")
struct NetflixCaptionMirroringTests {
    /// The failure this whole rewrite is about. Comparing the new text against
    /// the last text seen, and returning when they matched, meant an identical
    /// line arriving twice — which any re-render produces, not just a repeated
    /// line — left the open cue untouched at its fallback end. Captions stopped
    /// going away, and a line that genuinely repeated after a gap was dropped.
    @Test("no observation returns before the open cue is dealt with")
    func everyObservationSettlesTheOpenCue() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("lastText") == false)
        // The three branches, each of which closes or extends.
        #expect(source.contains("closeCue(now)"))
        #expect(source.contains("openCue(t, now, text)"))
        #expect(source.contains("activeCue.text === text"))
    }

    /// A cue may only ever end `GRACE` after the last sighting of it. The
    /// fallback used to be thirty seconds, so one missed closing edge left a
    /// caption over half a minute of film that had moved on without it.
    @Test("a cue's end is a bounded safety net, not a guess at duration")
    func cueEndIsBounded() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("var GRACE = 1.5;"))
        #expect(source.contains("now + GRACE"))
        #expect(source.contains("now + 30") == false)
        // Pushed out in chunks: rewriting the end every tick would relayout
        // the cue several times a second for nothing.
        #expect(source.contains("var REFRESH = 0.75;"))
        #expect(source.contains("activeCue.endTime - now < REFRESH"))
    }

    /// Duplicates are dropped per block. Dropping any line identical to the
    /// one above it also drops the second half of "- 네 / - 네", where both
    /// speakers say the same thing.
    @Test("repeated blocks are dropped, repeated lines are kept")
    func deduplicationIsPerBlock() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("var SUB_BLOCK = '.player-timedtext-text-container';"))
        #expect(source.contains("kept.indexOf(t) === -1"))
        #expect(source.contains("lines[lines.length - 1] !== t") == false)
        // Markup without those containers reads the whole box, as before.
        #expect(source.contains("if (!blocks.length) { return blockText(box); }"))
    }

    /// A video element can never give a text track back, so a second arming of
    /// a surviving element has to find the first track. Adding another leaves
    /// two showing at once, which draws every caption twice.
    @Test("a video is given one caption track, ever")
    func trackIsReusedNotStacked() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("var TRACK_LABEL = 'Netflix';"))
        #expect(source.contains("all[i].label === TRACK_LABEL"))
        #expect(source.contains("track = found || v.addTextTrack('captions', TRACK_LABEL);"))
        #expect(source.contains("track.mode = 'disabled';"))
    }

    /// An empty dump is worse than no dump — it looks like an answer. The
    /// first version fired on the first sighting of the container, which on
    /// device was empty, and reported `blocks=0 html=""`.
    @Test("the markup dump waits for markup")
    func markupDumpWaitsForContent() {
        #expect(NetflixPlayerMetadata.source
            .contains("if (!(box.innerHTML || '').trim()) { return; }"))
    }

    /// Captions need the edges of a change; metadata and position do not.
    /// One tick cannot serve both — the slow rate misses short captions while
    /// the observer is detached, and the fast rate would report position to
    /// Now Playing several times a second for no reason.
    @Test("captions tick faster than metadata")
    func captionsHaveTheirOwnTick() {
        let source = NetflixPlayerMetadata.source
        #expect(source.contains("var CAPTION_MS = 150;"))
        #expect(source.contains("var META_MS = 400;"))
        #expect(source.contains("setInterval(captionTick, CAPTION_MS)"))
        #expect(source.contains("setInterval(poll, META_MS)"))
    }
}
