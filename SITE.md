# Aperture site behavior

A visionOS client for three streaming sites — Netflix, 치지직 and YouTube.
SwiftUI owns a spatial window; each site runs in its own `WKWebView` inside it
and owns content, cookies and DRM. Almost everything the app does is either
native chrome around a web view, or CSS/JS read from the page the site already
rendered.

`StreamingService` is the seam, and it is the only thing the shell knows about
a site. Its switches carry no `default:` on purpose: a new case fails to
compile until every question is answered. `FRAGMENTATION.md` measures what the
three services actually cost — read it before deciding that something looks
duplicated. Several files carry neutral names and are Netflix-only, and the
URL policies, readers and player bridges read three unrelated DOMs that would
not survive being parameterised into one.

Netflix is the highest-quality implementation in the repo. Any extraction
should take Netflix's version as the definition and move the other two toward
it rather than averaging the three.

`HANDOFF.md` is the working log — DOM structure, what has been measured, what
was tried and failed, and this machine's device identifiers. It is gitignored;
this file is not, so **nothing machine-specific or personal goes here.**

## Measure, do not guess

This is the repo's most expensive lesson and it is written into `HANDOFF.md` in
several places. Guesses about a site's page have been wrong repeatedly, and
each one cost a device round trip. Netflix's are the recorded examples because
it is the oldest surface here, but nothing about them is Netflix-specific — all
of these looked obvious and all of them were wrong:

- Episode rows are not links; their id is only in a tracking attribute.
- Netflix's season menu is not in the DOM until it is open.
- The profile chooser's avatar is a CSS background, not an `<img>`.
- Netflix serves three different list markups across six tabs.
- A title's name is not in an `h1`, a `<title>`, or any metadata tag.

So: open the site in a browser, run the actual selector, and write the number
you saw into the comment. A selector that has never been run against the live
page is not evidence, and a comment asserting one is worse than no comment.

Timing is part of this. The desktop browser and the headset do not render at
the same speed — an episode list read as soon as the synopsis appeared came
back empty on device and full in Chrome. Wait for the thing you need, not for a
thing that usually arrives with it.

## The boundary

Held deliberately, and worth preserving:

- No credential handling. Sign-in happens on the service's own page so Password
  AutoFill can offer a saved password for that domain.
- No DRM handling, no request forgery, no scraping of anything the signed-in
  viewer is not already looking at.
- One documented private-API use — Netflix's own player object, for seeking.
  `ROADMAP.md` records what forced it. Everything touching it fails open.

Every injected script fails open: a renamed hook leaves the page as the stock
site rather than breaking the app.

## Surfaces

On Netflix the app draws browse, search and title detail itself. **On those
routes the web view is never revealed** — every state, including "the reader
failed", has a native surface. Letting the page through is how a viewer ends up
in Netflix's own carousel, which is the bug this app exists to route around.
치지직 and YouTube draw their own grids and feeds the same way.

Account and profile management have no native equivalent and open in Safari
rather than in the window.
