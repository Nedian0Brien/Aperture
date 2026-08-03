# Roadmap — the Netflix player

Where playback is going and why. This supersedes the direction taken in
`4013a4e` and `802cd12`, which is described here as the thing being undone
rather than deleted quietly — the reasoning in those commits was sound for the
premise it had, and the premise is what changed.

**Scope: Netflix only.** Every measurement here is against Netflix's page, its
Media Source behaviour and its player object. 치지직 and YouTube arrived after
this was written and reached playback their own way; where the conclusions
generalise — that docking costs the transport, that a seek has to go through
the site's own player rather than around it — they are worth reading first, but
none of the numbers transfer. `FRAGMENTATION.md` is the document for what the
three share.

---

## The decision

**Watching happens in the window, with the app's own controls. Docking into a
visionOS Environment is a second, opt-in surface that costs the transport.**

The reference is [Supercut](https://apps.apple.com/us/app/supercut-streaming-hub/id6478435954),
the visionOS Netflix/Prime client. It is built the way this app is — one
`WKWebView` running the real site, native UI on top, the page restyled
underneath — so its choices are directly comparable rather than aspirational.

What its own App Store screenshots show, and what settles it:

- The video fills a **plain SwiftUI window**. The visionOS window grabber is
  visible below the picture, so this is not WebKit fullscreen — fullscreen
  takes the window with it.
- The transport is a **native glass ornament** hanging off the bottom edge:
  back 15 · play · forward 15 · elapsed · scrubber with buffered range ·
  duration · subtitles · audio · speed.
- Close and a dimming toggle sit top-left, volume top-right, all drawn over
  the picture.
- The window is **the shape of the video**. No letterboxing.
- Its cinema mode is **its own immersive space**, not Apple's video docking.

## What went wrong here

`NetflixFullscreen.swift` opens with "Fullscreen *is* the player." Every
difficulty since descends from that one line:

| Symptom | Cause |
|---|---|
| 593 lines of transport drawn into the page (`NetflixPlayerControls`) | WebKit presents fullscreen outside our window, so nothing the app draws survives it |
| `click`/`dblclick` intercepted at `window` capture | A stray double tap left fullscreen, and leaving fullscreen ended the viewing |
| The system player's scrubber is dead | WebKit's `NeedsSeekingSupportDisabledQuirk` for `netflix.com` — unreachable from here |
| **Scrubbing effectively does not work** — seeks outside `buffered` are refused | Writing `currentTime` goes *around* Netflix's player, and Media Source strands the element outside what Netflix has already fetched |
| Captions have to be mirrored into a `TextTrack` | Docking lifts the `<video>` and leaves the page behind |
| A four-state machine with deadline covers | Fullscreen and route signals can arrive in either order |

Docking was bought at the price of everything else.

And the premise had a hole. `NetflixInlinePlayer` records "Environments are
the point of this app, so the handoff stays the default" — but **an Environment
does not require docking.** Any window is visible inside the Environment the
viewer turns the Digital Crown into. Docking buys the Apple-TV-style theatre
screen specifically, which Supercut answers with an immersive space of its own.

## Two surfaces

```swift
enum PlaybackSurface { case window, docked }
```

**`.window` — the default.** Video fills the window, Netflix's own chrome
hidden by CSS, transport drawn in SwiftUI as an ornament, Netflix's own
subtitles on screen untouched, seeks driven *through* Netflix's timeline.

**`.docked` — explicit.** `video.webkitEnterFullscreen()` hands the element to
the system player; the viewer presses the Environment button from there.
Caption mirroring arms on the way in and disarms on the way out. Playback
position survives the round trip because it is the same element throughout.

### Why AVKit for the opt-in route

Two routes reach an Environment, and as an opt-in they behave oppositely:

- **Element fullscreen** presents the page, so the app can draw nothing over
  it. The transport would have to stay in the DOM — `NetflixPlayerControls`
  survives.
- **AVKit (`webkitEnterFullscreen`)** hands over to the system player, which
  brings its own UI. Nothing for us to draw. **`NetflixPlayerControls` dies.**

`4013a4e` chose element fullscreen over AVKit, and was right *while fullscreen
was the only player*. Once it is not the default, element fullscreen's
advantage — keeping Netflix's HTML chrome — is worthless, because the default
path already has better native chrome. AVKit's single legible loss is the
point.

### What docking costs, stated plainly

The system player lifts the `<video>` alone, so everything Netflix draws as
HTML is left behind.

| | `.window` | `.docked` |
|---|---|---|
| Apple Environment theatre | ✗ (window is still *in* an Environment) | **✓** |
| Scrubber | ✓ | ✗ — WebKit quirk, unrecoverable |
| Skip ±15 | ✓ | ✗ — same cause |
| Skip Intro / Next Episode | ✓ | ✗ — **no recovery** |
| Subtitles | ✓ (Netflix's own) | ✓ (mirrored `TextTrack`) |
| Now Playing / Control Center | ✓ | ✓ — a different pipe, and it honours Media Session |

That trade belongs next to the button, not buried here.

---

## Status

All seven phases are **written, compiling, and covered by the unit suite**.
None of them has run on a headset — the suite asserts the shape of the injected
scripts and the pure Swift around them, which is all a unit test can reach here.
What still needs a device is listed under [Unverified](#unverified) and it is
not a short list.

## Phases

### 0 — Caption mirroring correctness ✅

Independent of everything below and survives any reorganisation, so it goes
first. Cue lifecycle is inferred from a rendered overlay, which is the only
material available without touching Netflix's TTML; the goal is therefore not
accuracy but a **bounded** error. See `NetflixPlayerMetadata`.

### 1 — Probe: can we seek through Netflix's own timeline? ✅ *(written, not run)*

**The load-bearing assumption of the whole plan.** If synthetic pointer events
on Netflix's timeline do not drive its seek, the windowed scrubber stays in the
same `buffered` prison it is in today and half the argument for `.window`
collapses. Cheapest possible check, so it happens before any restructuring.

The app already presses Netflix's own buttons from script (`button.click()`,
`pressModalButton`), and events dispatched on DOM nodes reach page-world
listeners regardless of content world — so this is the same manoeuvre, not a
new kind of access. The hook is expected to be the timeline's own `data-uia`
element; the exact name and the event sequence React expects have to be
measured on device.

### 2 — Windowed player ✅

- Delete `NetflixFullscreen.swift` (179) and `NetflixPlayerControls.swift` (593)
- `NetflixInlinePlayer` becomes the only playback path; its kill switch goes
- `State` gains `aspectRatio` and `buffered`; `seek` moves to the route proven
  in phase 1
- `NetflixWebSession`: `playbackEntry` (4 states + deadline covers) collapses
  to `PlaybackSurface`

### 3 — Native transport ✅

- `NativePlayerControlsView` returns as `.ornament(attachmentAnchor: .scene(.bottom))`
- Laid out as Supercut's: back 15 · play · forward 15 · elapsed · scrubber ·
  duration · subtitles · audio · speed
- Close and dimming top-left, volume top-right
- The Environment button (already present as `mountain.2.fill`) becomes the
  entry to `.docked`, labelled with what it costs

### 4 — Window follows the video ✅

Netflix's chrome hidden, the `<video>` scaled to fill, and the window sized to
the video's aspect ratio. This is what "no black bars" actually is.

### 5 — Docking route ✅

Restore `NativeVideoHandoff.swift` from `eaf59f6`, where the AVKit version is
intact. Two changes on the way back:

- Drop the `armed` gesture-retry. `802cd12` established that every public
  `WKWebView` script entry point runs with `forceUserGesture:YES`, so no
  listener is needed — only that the call be reached synchronously.
- Entry becomes explicit rather than automatic on reaching a watch route.

Caption mirroring arms here and only here.

### 6 — Native subtitle and audio menus ✅

Read Netflix's own track menus, present them natively, apply by pressing the
real items.

### 7 — Cinema immersive space ✅

The app's own theatre. This is what replaces docking for anyone who wants the
room rather than the screen — and unlike docking, it keeps the transport.

---

## Not changing

- **The native catalogue** (`NativeCatalogView`, `NetflixCatalogReader`). This
  is ahead of Supercut, which still browses through Netflix's carousel and so
  presumably still carries the rotation bug measured here. Keep it.
- **The boundary, in the parts that matter.** No DRM handling, no credential
  handling, no request forgery, no scraping.

### The part of the boundary that did move

The app said, in `README.md` and in `NetflixPlayerMetadata`, that it never calls
private API. It does now: `netflix.appContext.state.playerApp.getAPI()
.videoPlayer` → `player.seek(ms)`. Both claims have been corrected rather than
left standing.

**What forced it.** The public route is writing `video.currentTime`, which goes
*around* Netflix's player. Netflix never learns a seek happened, never fetches
what the playhead moved to, and the element strands on a Media Source stream
nobody is going to feed. Measured on a real title:

```
seek direct no-timeline from=698 target=1745 buffered=686-729 allowed=0
```

A buffered window is about forty-five seconds. That is a scrubber that crosses
twenty seconds, which is not a scrubber. The DOM route — pressing Netflix's own
scrub bar — would have worked and needed no private API, but the bar is not
there to press:

```
timeline probe: no bar. chrome=0 sliders=0 uias=
```

Netflix unmounts its controls when idle and a synthetic pointer move did not
bring them back.

**What it is and is not.** It is an object Netflix's own page puts on `window`,
called in a session the viewer signed into themselves — the same call every
Netflix extension makes, for the same stated reason ("avoids the issue with
Netflix crashing when trying to change the video element's `currentTime`
property"). It is not authentication, not DRM, not a network call the app
forged. It *is* undocumented and free to disappear, so every use fails open to
the routes that came before it.

**One more consequence.** `window.netflix` is a page-world global, and every
user script this app injects runs in `.defaultClient`, which shares the DOM but
not JavaScript globals. Anything touching the player object has to be evaluated
in `WKContentWorld.page`. That is why `NetflixPlayerAPI` is a set of sources the
app runs rather than an injected script like everything else here.

## Unverified

Everything below was written without a headset attached. The unit suite covers
the shape of each injected script and the Swift around it; none of it can say
whether Netflix's page answers the way this assumes. In rough order of how much
rests on the answer:

1. **The timeline seek.** Phase 1's probe exists and has never run. If Netflix's
   scrub bar does not take a synthetic press, `seek` falls through to the
   bounded direct write and the scrubber is back to crossing seconds rather
   than minutes. The probe fires once per launch, ~25s into a watch route, and
   reports to `apdiag.log`. **Read this first** — it decides whether phase 2 is
   worth what it cost.
   - The hook is assumed to be `[data-uia="timeline-bounding-box"]`, with a
     wide-short `[role="slider"]` as the fallback. Neither is confirmed. The
     probe reports which it found, its rectangle, and every nearby `data-uia`
     when it found nothing.
2. **Windowed DRM playback.** Last done in `82eb13f`. Expected to work, never
   re-confirmed after the restructure.
3. **The window taking the video's shape.** `.contentSize` resizability driven
   by an ideal frame is the supported way to do this in SwiftUI, but how it
   behaves when the shape changes mid-viewing — and whether the viewer can
   still resize afterwards — has not been seen.
4. **The track menus.** Reading them means opening Netflix's own popup, and the
   only reason the viewer does not see that is that `controls-standard` is at
   `opacity: 0`. If Netflix renders the popup in a portal outside that
   container, its menu flashes on screen for a frame or two during a read. It
   would look wrong; it would not break anything.
   - The two lists are grouped by shared parent and taken in document order,
     audio first. If Netflix ever flips them, the two menus swap.
5. **Caption timing.** The rewrite bounds a missed closing edge to `GRACE`
   (1.5s) instead of 30s, but the underlying inference is unchanged and the
   markup dump that would settle the extractor has not been collected. It fires
   once per viewing into the same log.
6. **The cinema space.** Generated geometry, never rendered on hardware.
   `.progressive` immersion with the window still up is the intent.

## Open, and deliberately not on the critical path

- **User agent.** There is no UA handling in this codebase at all. Supercut
  reaches 4K, Dolby Vision and Atmos through the same web player, which is a
  negotiation problem, not a player-architecture problem. Separate track.
- **Volume.** Supercut puts a volume slider top-right. Left out: visionOS has a
  hardware volume, and a second one that only moves `video.volume` is a control
  that disagrees with the system's.
- **App icon is still Netflix's red N.** The clearest remaining trademark
  exposure, and nothing to do with the player.
