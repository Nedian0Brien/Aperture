<div align="center">

# Aperture — Netflix, 치지직 and YouTube on Apple Vision Pro

**An unofficial visionOS client that makes three streaming sites feel native: system tab bar, glass ornaments, gaze scrolling, and cinema dimming around a persistent web session per service.**

<br />

[![Swift 6](https://img.shields.io/badge/Swift_6-F05138?style=for-the-badge&logo=swift&logoColor=white)](https://swift.org)
&nbsp;
[![visionOS 26+](https://img.shields.io/badge/visionOS_26+-000000?style=for-the-badge&logo=apple&logoColor=white)](https://developer.apple.com/visionos/)
&nbsp;
[![MIT License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](LICENSE)

---

Netflix pulled its web player from visionOS Safari and never shipped a Vision Pro app. Aperture puts it back on the headset — protected playback included — by wrapping a persistent `WKWebView` in a genuinely native visionOS shell. The same shell now carries 치지직 and YouTube, neither of which has a Vision Pro app either.

[Why](#why-this-exists) | [What you get](#what-feels-native) | [Build](#build-and-install) | [How it works](#how-it-works) | [Legal](#legal)

<img src="DesignResources/Validation/web-experience-tabview.png" alt="Aperture running on the Apple Vision Pro simulator: Netflix catalog inside a native visionOS window with the system tab bar ornament" width="800" />

</div>

> **Unofficial.** Aperture is an independent, personal-use project with no affiliation to Netflix, Inc., NAVER Corp., or Google LLC. You sign in with your own account on each service's real website. Nothing is scraped, cracked, or bypassed. See [Legal](#legal).

> **Forked from [longevityboris/netflix-avp](https://github.com/longevityboris/netflix-avp)** by Boris Djordjevic, MIT licensed. Aperture continues that work under its own product identity.

## Why this exists

Watching Netflix on a Vision Pro today means a browser tab that Netflix actively blocks, or mirroring your iPad. Neither survives a headset session. The web app itself still works when it gets the right environment — sign-in, catalog, and FairPlay playback all function inside an embedded web view. What was missing is everything around it: navigation that answers your eyes and hands, chrome that gets out of the way during a film, and a session that survives relaunches.

That shell is what this repo builds. SwiftUI owns the spatial window; the site owns the content, cookies, and DRM.

Once that shell existed it turned out not to be about Netflix. 치지직 — NAVER's live-streaming service — and YouTube have no Vision Pro app either, and both are the same problem: a site that works in a web view, wrapped in a browser that gets in the way.

## What feels native

Shared by all three services:

- **System tab bar** — the visionOS glass ornament with gaze-expansion labels, per service
- **Cinema mode** — on playback the chrome hides and your surroundings dim, like a theater
- **Gaze scrolling** — catalogs scroll with Look to Scroll, same as Safari and the TV app
- **Instant section switches** — tab taps reuse WebKit session history or the site's own client-side router instead of reloading the page
- **Native sign-in flow** — the service's real HTTPS form, so visionOS Password AutoFill can offer your saved password
- **No browser tells** — no link previews, no drag-a-poster-into-Safari, no web scrollbars, no blue selection, no duplicate website header
- **A persistent session each** — cookies and sign-in survive relaunches, and switching services keeps both web views alive rather than reloading
- **Deep links** — `aperture://` routes for Shortcuts. Netflix owns the unprefixed ones (`home`, `movies`, `search?q=alien`, `watch/81234567`) because they shipped before there was more than one service; everything since is namespaced (`aperture://chzzk/live/<id>`, `aperture://youtube/watch/<id>`)

**Netflix** — the browse catalog, search and title detail are drawn natively rather than shown through Netflix's own carousel, and the web view is never revealed on those routes. Native profile chooser, native transport with a scrubber that seeks through Netflix's own player, native subtitle and audio menus, and an opt-in hand-off to the visionOS system player. Billboard trailers, hover previews and post-play next episode run without an extra click.

**치지직** — live grid, channel pages, categories, schedule and following. Chat opens as a window of its own rather than a column welded to the picture, so it can be pushed away, pulled closer, or left behind when the video goes wide.

**YouTube** — home, subscriptions, Shorts, history and Watch Later, with comments, the playlist and track menus, spherical video, and ad skipping. The watching surface is four separate panels with the room between them.

Every page treatment is pure CSS in an isolated content world, scoped to browse surfaces only, and sits behind a Settings kill switch. If a site renames a class, the page renders exactly as stock — never broken.

## Build and install

Requirements: Xcode 26 or later with the visionOS SDK, and an account on whichever service you want to use. The checked-in project builds as-is; if you change `project.yml` **or add a source file**, regenerate with [XcodeGen](https://github.com/yonkeltron/XcodeGen).

Set `DEVELOPMENT_TEAM` in `project.yml` to your own Apple Developer team before building for a device.

Simulator (browse and sign-in; DRM playback needs hardware):

```bash
xcodebuild -project Aperture.xcodeproj -scheme Aperture -destination 'platform=visionOS Simulator,name=Apple Vision Pro' build
```

Device — pair your headset (Settings > General > Remote Devices on the Vision Pro, then Xcode's Devices window), then build and install:

```bash
xcodebuild -project Aperture.xcodeproj -scheme Aperture -configuration Release -destination 'platform=visionOS,id=<VISION_PRO_ID>' -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
```

```bash
xcrun devicectl device install app --device '<VISION_PRO_ID>' <DerivedData>/Build/Products/Release-xros/Aperture.app
```

If Xcode refuses to list a headset that Remote Devices can see, open Safari > Develop > Inspect Apps and Devices and select the Vision Pro once — that establishes the remote-development trust Xcode needs.

## How it works

| Layer | Responsibility |
| --- | --- |
| `ApertureApp` | Owns the spatial window, the chat window, the cinema space, keyboard commands, and one session per service for the life of the app |
| `StreamingService` | The seam — the handful of questions the shell asks a site before it knows whether a URL belongs in the window |
| `<Service>ExperienceView` | System `TabView`, account ornament, Settings sheet, welcome/launch/failure surfaces |
| `PersistentWebView` | Hosts a service's single `WKWebView`, re-parenting it into whichever tab is selected |
| `<Service>WebSession` | WebKit configuration, KVO state tracking, navigation policy, crash recovery |
| `<Service>URLPolicy` | Route allow-listing, signed-out detection, deep links, restoration filtering |
| `<Service>PageTreatments` | The fail-open CSS/gesture user script behind the kill switch |

Four decisions carry the design:

1. **One web view per service, many tabs.** Each site is a single-page app whose cookies and media session live in one `WKWebView`. Every tab hosts the same instance; switching tabs re-parents it. Navigation state comes from KVO on the web view (delegate callbacks miss `pushState` routing entirely).
2. **The service boundary is a named seam, and it is enforced.** `StreamingService` asks six questions — where a session starts, what stays in-app, what is playback, what is a credential form, what is worth restoring, what a deep link means. Its switches carry no `default:`, so a new service fails to compile until every question is answered. Only three files in the shell switch on the service at all. What is genuinely site-specific — three unrelated DOMs, three vocabularies of URL — stays behind that seam rather than being parameterised into a shape none of them fit. [FRAGMENTATION.md](FRAGMENTATION.md) measures where that has held and where it has not.
3. **The trust boundary is honest.** The app never touches credentials and never reads DRM material. Sign-in happens on each service's own HTTPS page, where visionOS Password AutoFill can offer your saved password for that domain. The app can't see it.

   It *does* call one undocumented thing: `netflix.appContext…videoPlayer`, the player object Netflix's own page puts on `window`, to seek. This is the same call every Netflix browser extension makes, and it is there because the public route does not work — writing `video.currentTime` goes around Netflix's player, so Netflix never fetches what the playhead moved to and the seek strands. Measured on device, that limits scrubbing to the roughly forty-five seconds already buffered. Nothing else in the app uses it, it fails open, and `ROADMAP.md` records why the line moved.
4. **Everything injected fails open.** Page treatments are additive CSS with try/catch around every block. A selector miss means the page looks like the stock site, not a broken app.

## Status

Inherited from upstream and verified working on device: sign-in with AutoFill, catalog browsing, genre navigation, search, and protected (FairPlay) playback with cinema dimming. Everything built since — the native Netflix surfaces, 치지직 and YouTube — is covered by the unit suite: 518 tests asserting the shape of every injected script and the pure Swift around them.

The suite cannot reach any of the three sites. That is a real limit: it catches a selector updated in one place and left stale in another, which is the failure mode that hides longest here, but it cannot tell you whether a site still answers the way the code assumes. Any of them can change its markup at any time — treatments degrade gracefully, but a breaking site change needs a selector update here.

The known gaps are written down rather than left to be rediscovered. [FRAGMENTATION.md](FRAGMENTATION.md) records that YouTube has no web-content-process crash recovery, navigation failure surface, or launch surface, because it did not inherit what the other two learned; `ROADMAP.md` lists what has been written but never run on a headset.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), and read [AGENTS.md](AGENTS.md) before touching the code — it carries the measurements that settled the non-obvious decisions. Especially useful: field reports from different regions (URL shapes differ by locale) and selector updates when a service ships a redesign.

## Legal

Netflix is a trademark of Netflix, Inc.; 치지직 (CHZZK) of NAVER Corp.; YouTube of Google LLC. Aperture is an unofficial, independent project — not affiliated with, sponsored by, or endorsed by any of them. It is a personal-use shell around each service's own website: use requires your own account and remains subject to that service's terms, regional availability, and DRM policy. It is not distributable through the App Store and no claim is made that playback will remain available. Code is [MIT licensed](LICENSE); the license covers this repository's code only, and no property of any service it wraps.
