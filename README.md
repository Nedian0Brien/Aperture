# Netflix Vision

Netflix Vision is a visionOS shell around Netflix's website. SwiftUI owns the spatial window and native controls; one long-lived `WKWebView` owns sign-in, profiles, catalogue pages, cookies and protected playback.

That boundary is deliberate. Netflix provides neither a public catalogue/playback API nor a public FairPlay path for third-party native clients. The app does not scrape credentials, inspect DRM material or store a Netflix password.

## Current experience

- The system tab bar (a native visionOS glass ornament with gaze-expansion labels) for Search, Home, TV Shows, Movies, New & Popular and My List
- A glass account ornament at the window's top-trailing corner: Account, Manage Profiles, Settings and Sign Out with confirmation
- A Settings sheet for maintenance: reload, open the current page in Safari, and Clear Sign-In Data
- Cinema treatment during playback: surroundings dim and all app chrome hides on watch pages
- One persistent web session, so Netflix cookies and an accepted sign-in survive app relaunches
- The real Netflix HTTPS sign-in form, which can participate in visionOS Password AutoFill
- Web state tracked by key-value observation, so tab selection, progress and restoration follow Netflix's single-page routing
- Inline media, AirPlay and element fullscreen settings, with media paused when the app truly enters the background
- Netflix-only top-level navigation, safe child-frame handling, and external links (web, mail, App Store) opened by the system
- Web-content-process recovery and last-page restoration that excludes sign-in, account, billing, payment and watch URLs
- A registered `netflixvision://` URL scheme for deep links into home, sections, search and titles

## Signing in

When signed out, the app shows a native welcome surface with a single Sign In button that opens Netflix's real HTTPS login form; tabs and the account menu stay hidden until a signed-in page loads. visionOS Password AutoFill offers saved netflix.com passwords from iCloud Keychain (or a third-party credential provider) via the passwords key on the system keyboard — matching is by page domain and needs no entitlement. The shared-web-credential path (`webcredentials:` associated domains) is impossible for a third-party shell: it would require Netflix's `apple-app-site-association` file to list this app. The app never reads the suggested password, and Settings > Clear Sign-In Data removes Netflix site data only — it never touches passwords saved in Keychain.

Password AutoFill is not forced or emulated. Whether a saved password appears is decided by visionOS, the selected password provider and Netflix's current form markup.

## Architecture

| Layer | Responsibility |
| --- | --- |
| `NetflixVisionApp.swift` | Owns the spatial window and the session for the life of the app. |
| `NetflixExperienceView.swift` | The system `TabView`, account ornament, Settings sheet, launch state and recovery UI. |
| `PersistentNetflixWebView.swift` | Hosts the single `WKWebView`, re-parenting it into whichever tab is selected. |
| `NetflixWebSession.swift` | Configures WebKit, observes web state, and owns navigation, playback behavior and process recovery. |
| `NetflixURLPolicy.swift` | Restricts routes, builds searches and deep links, and filters pages that may be restored. |
| `NetflixTab.swift` | Maps tab selection to Netflix destinations and back from observed URLs. |

The web view is created in `UIViewRepresentable.makeUIView`, rather than during SwiftUI app initialization. Delayed content touches are disabled to avoid a visionOS Simulator UIKit abort before ordinary webpage clicks reach WebKit.

## Requirements

- Xcode 26 with the visionOS 26 SDK (last checked with Xcode 26.6)
- visionOS 26 Simulator, or Apple Vision Pro with Developer Mode enabled
- An Apple development team for a signed device build
- A Netflix account for sign-in and service access

The checked-in Xcode project builds as-is. If `project.yml` changes, install XcodeGen and run `xcodegen generate` before building.

## Build and test

Build for Apple Vision Pro Simulator:

```bash
xcodebuild \
  -project NetflixVision.xcodeproj \
  -scheme NetflixVision \
  -configuration Debug \
  -destination 'platform=visionOS Simulator,name=Apple Vision Pro' \
  -derivedDataPath .build/DerivedData \
  build
```

Run the tests:

```bash
xcodebuild \
  -project NetflixVision.xcodeproj \
  -scheme NetflixVision \
  -configuration Debug \
  -destination 'platform=visionOS Simulator,name=Apple Vision Pro' \
  -derivedDataPath .build/DerivedData \
  test
```

## Simulator playback limitation

Simulator browsing, sign-in and catalogue navigation work. Netflix protected video does not: visionOS Simulator lacks the device FairPlay playback path required by Netflix. Netflix may show error `S7702-1003` when playback starts. That error is expected in Simulator and does not prove that routing, cookies or account sign-in failed.

Only a physical Apple Vision Pro can answer whether Netflix's current website permits protected playback in this app. Physical installation and launch are verified; protected device playback remains unverified until a title is played on the headset.

## Pair, install and launch on Apple Vision Pro

Keep the headset awake, unlocked and on the same network as the Mac. Open Settings > General > Remote Devices on Apple Vision Pro, then add the nearby headset in Xcode's Devices and Simulators window (Device Hub in newer Xcode builds). Approve the pairing and Developer Mode prompts on the headset.

If Xcode 26.6 does not list the headset even though it appears under Remote Devices, Safari can establish the missing remote-development trust:

1. In Safari > Settings > Advanced, enable **Show features for web developers**.
2. Keep Remote Devices open on Apple Vision Pro.
3. In Safari, open Develop > Inspect Apps and Devices and select Apple Vision Pro under Connected Devices.
4. Return to Xcode or `devicectl`. The headset should now appear as a persistent visionOS destination.

Safari may say **Enable Web Inspector on device** after selection. Web Inspector is only needed to inspect web pages; it is not required to install this app. This pairing route was verified with Xcode 26.6 and visionOS 26.5.

Once CoreDevice can see the headset, list and pair it from Terminal if needed:

```bash
xcrun devicectl list devices
xcrun devicectl manage pair --device '<VISION_PRO_NAME_OR_ID>'
```

Build a signed device app. Replace the placeholder with the identifier shown by `devicectl`:

```bash
xcodebuild \
  -project NetflixVision.xcodeproj \
  -scheme NetflixVision \
  -configuration Debug \
  -destination 'platform=visionOS,id=<VISION_PRO_ID>' \
  -derivedDataPath .build/DeviceDerivedData \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  build
```

Install and launch it:

```bash
xcrun devicectl device install app \
  --device '<VISION_PRO_ID>' \
  .build/DeviceDerivedData/Build/Products/Debug-xros/NetflixVision.app

xcrun devicectl device process launch \
  --device '<VISION_PRO_ID>' \
  --terminate-existing \
  com.supersimpleapps.netflixvision
```

If signing fails, select the `NetflixVision` target in Xcode, choose a development team under Signing & Capabilities, then rebuild.

## Verification status

Status on 20 July 2026, after the TabView rebuild:

- Simulator build, launch, sign-in and catalogue browsing have been checked; `DesignResources/Validation/web-experience-tabview.png` captures the shipped experience with the native tab ornament and URL-synced selection.
- The automated suite passes: 6 URL-policy test functions (11 executions including parameterized runs). The suite covers routing policy only; the web session layer is verified manually.
- An earlier fully native mock-catalog layer (71% of the codebase) was unreachable from the app entry point and has been deleted; earlier validation screenshots depicted that dead layer and were removed with it.
- A signed arm64 device build succeeds for Apple Vision Pro running visionOS 26.5. Physical pairing, Developer Mode, installation and launch are verified.
- Netflix protected playback on physical hardware has not yet been confirmed. This remains the open existential question: play any title on device to answer it.

## Account and privacy

Netflix credentials go straight into Netflix's HTTPS page. The app stores no Netflix username or password in its own models, files or preferences. WebKit's default website-data store keeps Netflix cookies and site data so a session can survive relaunches.

`Clear Sign-In Data` (in Settings) removes this app's Netflix website data and its saved restoration URL. It does not change the Netflix account or sign out other devices. The saved restoration URL never includes query strings, fragments, or sensitive account, login, payment, password and playback routes.

The custom URL scheme is `netflixvision://`. It accepts only the Netflix routes defined by `NetflixURLPolicy`, which also makes the app scriptable from Shortcuts:

- `netflixvision://home`, `netflixvision://tv`, `netflixvision://movies`, `netflixvision://latest`, `netflixvision://my-list`
- `netflixvision://search` and `netflixvision://search?q=alien`
- `netflixvision://watch/81234567` (numeric title IDs only)

## Acknowledgements and legal

Netflix and its associated names, logos and marks are trademarks of Netflix, Inc. This is an unofficial, independent app and is not affiliated with, sponsored by or endorsed by Netflix.

Netflix owns and operates the service, website and streamed content. Use requires your own account and remains subject to Netflix's terms, regional availability, website changes and DRM policy. No claim is made that protected playback will remain available through an embedded web view.
