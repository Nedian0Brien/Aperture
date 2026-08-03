# Working on Aperture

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

---

## The headset has to be on someone's head

A Vision Pro that has been taken off goes to sleep and stops answering
`devicectl`. Installs and launches then fail with errors that read like tooling
faults and are not:

```
ERROR: A connection to a remote process could not be established.
       (com.apple.dt.CoreDeviceError error 4000)
The file service client failed to read data from the network socket because
       the socket was closed unexpectedly. (NSPOSIXErrorDomain error 60)
```

`devicectl list devices` still reports the device as `available (paired)`, so
that is no help either.

**Retrying does not fix this.** The fix is the wearer putting the headset back
on. If a deploy fails this way, say so and stop — do not loop. Ask before
deploying at all, since it costs someone their attention.

Nothing below needs the headset, so do all of it first and batch the device
work into a single pass:

- `xcodebuild … build` for the device or simulator destination
- the simulator test run
- every check against netflix.com, chzzk.naver.com or youtube.com in a browser

Pulling `apdiag.log` with `devicectl device copy from` is the one exception
worth a retry or two: it also fails transiently while the device is awake.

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

## Build, test, generate

```bash
# tests (boot the simulator first if it has shut down)
xcodebuild -project Aperture.xcodeproj -scheme Aperture -configuration Debug \
  -destination 'platform=visionOS Simulator,id=<SIM_ID>' test
```

- `xcodegen generate` after any `project.yml` change **or any new source file**.
- Build the device target before a simulator test run; if the simulator has
  shut down, `xcodebuild … test` blocks forever and anything after it never
  runs. Boot it with `xcrun simctl bootstatus <SIM_ID> -b`.
- Device build, install, launch and log commands, with this machine's
  identifiers, are in `HANDOFF.md`.

## Tests

518 cases, and the suite cannot reach any of the three sites — it asserts the
shape of the injected scripts and the pure Swift around them. That is still
worth a lot: it catches a selector updated in one place and left stale in
another, which is the failure mode that hides longest here. When you learn
something from the live page, leave a test that fails if someone quietly undoes
it.

The bundle does have a test host, deliberately. Dropping it makes a cold run
noticeably faster, but the suite now covers `NetflixWebSession` and
`ChzzkWebSession`, and a hostless bundle cannot reach them without compiling
most of the app into itself. That trade was worth it when the suite was nine
URL assertions; it is not now.

### The test plan is what keeps a run under a minute

`TestPlans/Aperture.xctestplan` holds the test target, its parallelism, its
ordering and the coverage target. The scheme only points at it, so
**`project.yml` no longer carries `testTargets` or `gatherCoverageData`** —
change those in the plan.

It is there for one line:

```json
"diagnosticCollectionPolicy" : "Never"
```

Without it, the moment *any* test fails Xcode tries to pull a sysdiagnose off
the visionOS simulator, hangs, and only gives up on its own 600-second
timeout. Measured on this machine with four tests failing: **10m41s with the
default policy, 30s with `Never`.** The tests themselves take 0.29s — every
other second of the old run was that hung collector, which is why disabling
parallel testing and coverage changed nothing (10m18s).

The capitalisation is load-bearing and there is no error message worth
reading. `"never"`, `"NEVER"`, `"none"`, `0`, `1` and `2` are all rejected with
`Tests cannot be run because the test plan "Aperture" could not be read.` Only
`"Never"` is accepted. `xcodebuild -showTestPlans` does *not* validate the
file, so it reports success on a plan that `test` will refuse — check with a
real `test` run, and redirect to a file rather than piping to `head`, or
stdout buffering swallows the error line.

`xcodebuild`'s `-collect-test-diagnostics never` does the same thing per
invocation and overrides the plan. The plan is preferred because it covers ⌘U
in Xcode too.

## Code

Match the surrounding style. Comments here explain *why*, usually with the
measurement that settled it, and they are written in prose rather than as
labels. Injected JavaScript is ES5 — `var`, `function`, no arrow functions, no
optional chaining — and every block is wrapped so a failure is silent rather
than fatal.

User-facing strings are Korean.
