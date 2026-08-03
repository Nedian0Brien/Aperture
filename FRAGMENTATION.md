# Fragmentation across the three services

Measured 2026-08-03, against the working tree with Netflix, Chzzk and YouTube
all present.

The short version: **the seam is fine, and the fragmentation is behind it.** The
cost is not duplicated code — it is that each service re-invented the web-view
plumbing from scratch, and each one arrived at a different level of robustness.

## What is service-specific

17,433 of 22,349 lines — **78%**.

| | files | lines | session | tests |
|---|---|---|---|---|
| Netflix | 17 | 9,055 | 2,185 | 1,434 |
| YouTube | 13 | 5,071 | 1,343 | 1,454 |
| Chzzk | 12 | 3,307 | 1,005 | 1,096 |

The genuinely shared file is `StreamingService.swift`. Several others *look*
shared and are not: `NativeCatalogView`, `NativePlayerControlsView`,
`NativeTitleDetailView`, `NativeProfileChooserView`, `NativeVideoHandoff` and
`CinemaSpaceView` all carry neutral names and are Netflix-only (23, 18, 28, 7, 8
and 1 references to `Netflix` respectively). The names overstate how much is
common.

## The seam holds

`StreamingService` is 133 lines, and the app switches on the service in exactly
three files — `RootView`, `ApertureApp`, `StreamingService` — across 18 arms.
Adding YouTube did not require touching a Chzzk file, and vice versa. That part
of the design worked and should not be disturbed.

## The actual problem: three levels of robustness

Counted in the three session files:

| behaviour | Netflix | Chzzk | YouTube |
|---|---|---|---|
| web content process crash recovery | ✓ | ✓ | **—** |
| navigation failure surface | ✓ | ✓ | **—** |
| launch surface | ✓ | ✓ | **—** |
| external URL hand-off | ✓ | ✓ | **—** |
| surroundings dimming | ✓ | ✓ | **—** |
| page treatments toggle | ✓ | ✓ | **—** |
| playback rate | ✓ | ✓ | **—** |
| restore last URL / deep link / background pause | ✓ | ✓ | ✓ |

This is not "the same code three times". It is three different answers to *how
much can go wrong*. A WebKit content-process crash on YouTube leaves a blank
window with no recovery path; the other two rebuild. Each of those gaps is a bug
that exists only because the third implementation did not inherit the first
two's scar tissue — and the next service will repeat it.

It runs the other way too. YouTube alone has comments, a sign-in sheet, Shorts,
spherical video, ad skipping and like/subscribe. None of that reaches the other
two.

## Same operation, different names

| operation | Netflix | Chzzk | YouTube |
|---|---|---|---|
| go to a section | `go(to:)` | `go(to:)` | `goTo` / `select` |
| playback rate | `setPlaybackRate` | `setPlaybackRate` | `setRate` |
| hand to the system player | `dockIntoEnvironment` | `dockIntoEnvironment` | `dockToEnvironment` |
| consume the external URL | `takeExternalURL` | `takeExternalURL` | `clearExternalURL` |

Netflix and Chzzk now agree on all four; YouTube is the outlier and is being
worked on concurrently, so it is left alone.

`UserDefaults` keys drifted the same way. Netflix's date from when the app
wrapped one service and are unnamespaced — `web.nativeRows`,
`web.pageTreatments`, `web.rowScrolling`, `web.dimSurroundings` — while the two
newer services use `chzzk.*` and `youtube.*`.

## What is mechanical duplication, and what is not

**Safe to unify.** `PersistentNetflixWebView` and `PersistentChzzkWebView` were
byte-identical apart from their doc comments (32 and 33 lines). The
`WKNavigationDelegate` plumbing, the KVO state observation, and the
persist/restore of the last safe URL are the same shape in every session. So are
the `*Tab` and `*Destination` enums.

The three sessions share **19 members** outright: `canGoBack`, `canGoForward`,
`currentURL`, `defaults`, `externalURL`, `goBack`, `goForward`,
`handleDeepLink`, `isLoading`, `isWatching`, `load`, `observeWebViewState`,
`obtainWebViewForRepresentable`, `pauseMediaForBackground`, `reload`, `search`,
`togglePlayPause`, `videoAspectRatio`, `webView`. **That set is the natural
extraction boundary.**

**Not duplication — leave it.** The URL policies are 137 / 220 / 248 lines and
their vocabularies genuinely differ: Netflix has profiles, locales and marketing
routes; Chzzk has 32-hex channel ids across two hosts; YouTube has video ids,
Shorts and playlists. The readers, treatments and player bridges read three
unrelated DOMs. `ChzzkWebSession`'s own header makes this argument and it is
right: parameterising them would carry each service's DOM into services that
cannot describe it.

## Diagnosis

The cause is not missing abstraction in general. It is that **the common
plumbing was never given a name**. `StreamingService` compels every service to
answer "what do you open"; nothing compels one to answer "how do you stay
alive". So each session re-derived the web-view lifecycle, and each derivation
lost something.

## The shared surfaces that have no seam at all

A seam here means two things at once: the boundary is **narrow** — a fixed,
short list of questions one side asks the other — and it is **enforced**, in
that failing to answer does not compile. `StreamingService`'s switches carry no
`default:` for exactly that reason: adding a case breaks the build until every
question has an answer.

That is why service *code* stayed separable. Netflix, Chzzk and YouTube were
built in the same tree at the same time and no author had to open another's
files.

Three shared surfaces have no such boundary, and all three collided in a single
day of parallel work:

| surface | what happened |
|---|---|
| `ApertureApp.swift` | two authors editing the same scene declarations — one adding `.windowStyle(.plain)`, the other changing a window placement |
| `TestPlans/Aperture.xctestplan` | a value edited mid-flight left the whole suite unrunnable for everyone (`diagnosticCollectionPolicy` must be `never`; `NEVER` and `Never` both fail with "test plan could not be read") |
| `project.yml` → `project.pbxproj` | adding a file anywhere requires `xcodegen generate`, which rewrites the project for every target at once |

None of these has a list of per-service questions, and none of them fails to
build when a service does not answer one. They are simply files that several
authors edit directly, so a collision there is structural rather than a lapse in
care — no amount of coordination avoids it.

Worth noting for the next round: the way through a broken shared test plan was
to generate a throwaway twin project from a copy of `project.yml` with the plan
declared inline, run the suite against that, and delete it. It touches nothing
anyone else owns.

## Status

Done, without touching YouTube:

- `PersistentWebView` — one view, adopted by Netflix and Chzzk. Netflix's
  implementation is the one that survived; the merge is behaviour-preserving.
- Netflix's `web.*` defaults keys namespaced to `netflix.*`, with a one-time
  migration so no stored preference is lost.
- Chzzk's system-player hand-off renamed to Netflix's `dockIntoEnvironment`.

Deliberately not done:

- `PersistentYouTubeWebView` still stands alone, and YouTube does not conform to
  `WebViewHosting`. Both are one-line changes once that work settles.
- The common-19 extraction — a base for the web-view lifecycle, the navigation
  delegate, the failure and launch surfaces, and crash recovery — needs all
  three session files open at once, which is not possible while one of them is
  moving. That is the change that would close the robustness gaps above, and it
  is the one worth doing next.

Netflix is the highest-quality implementation in the repo. Any extraction should
take Netflix's version as the definition and move the other two toward it, not
average the three.
