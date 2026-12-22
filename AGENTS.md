# Aperture

- `StreamingService` is the shell boundary. Keep its switches exhaustive. Read `FRAGMENTATION.md` before sharing code across Netflix, 치지직 and YouTube. Use Netflix as the reference. Keep machine details in the ignored `HANDOFF.md`.
- Sign in on the service page. Never handle credentials or DRM, forge requests or scrape beyond the visible page. Only Netflix seeking uses its private player API. Inject ES5 and fail open on script errors. Keep browse, search and detail surfaces native even if a reader fails. Open account management in Safari.
- Before changing site behavior, read [measurement and surfaces](SITE.md). Before building, testing or installing, follow [device and test procedures](VERIFY.md). Regenerate with `xcodegen generate` after project.yml or source additions. Ask before device deployment. If the headset sleeps, stop and wait for the wearer.


## Code

Match the surrounding style. Comments here explain *why*, usually with the
measurement that settled it, and they are written in prose rather than as
labels. Injected JavaScript is ES5 — `var`, `function`, no arrow functions, no
optional chaining — and every block is wrapped so a failure is silent rather
than fatal.

User-facing strings are Korean.
