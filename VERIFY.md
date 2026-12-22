# Aperture verification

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
