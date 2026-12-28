# Development

Fieldpin is a SwiftUI app for iPhone on iOS 17 or later. Use a current Xcode with the iOS 26 SDK or later. The system supplies the tab bar and glass controls on supported versions. Older versions use standard materials. The Xcode project is checked in. XcodeGen 2.49.1 can regenerate it from `project.yml`.

## Run your own build

1. Download the [source ZIP](https://github.com/bradleyseanf/fieldpin-ios/archive/refs/heads/main.zip), unzip it and open `Fieldpin.xcodeproj`. Wait for Garmin’s SDK to resolve.
2. Select the Fieldpin target. Under **Signing & Capabilities**, choose your team and a unique bundle identifier for your own build. Keep automatic signing on.
3. Connect your iPhone, choose it as the run destination and press Run. Follow Apple’s [Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) if prompted. If iOS asks for trust, confirm only your own developer under **Settings → General → VPN & Device Management**.

A free [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/) needs a new build after seven days. The simulator download from GitHub Actions runs in Xcode’s Simulator.

## Run checks

```sh
xcrun swift test --package-path Kit
bash Tests/FinderLink/run.sh
bash Tests/MovieLifecycle/run.sh
bash Tests/AreaBoundary/run.sh
bash Tests/AreaIntegration/run.sh
BOUNDARY_FAKES=Tests/AreaBoundary/Fakes.swift bash Tests/AreaIntegration/run.sh
scripts/check-project.sh
python3 -B scripts/verify.py
scripts/ci.sh
scripts/test-tips.sh
```

The camera tests use an isolated receiver and capture engine. They simulate late replies, dropped connections and paused camera requests. The map tests use temporary directories and simulated location changes. They exercise consent, restore after unlock, boundary events, lost permissions, storage failures and interrupted transfers without accessing your maps or location.

`scripts/ci.sh` builds an unsigned iPhone target, runs the navigation test on a new disposable iOS Simulator, verifies the packaged metadata and saves a simulator ZIP and SHA-256 file under `build/`. A simulated phone cannot check a real Garmin radio or camera. See [testing on devices](DISTRIBUTION.md).

The [optional tip tests](SUPPORT.md) run in a separate, simulator-only host. A production build contains no test offers. The standard simulator ZIP is checked for embedded test bundles, signing material and local development logs.

## Components

| Folder | Responsibility |
| --- | --- |
| `Fieldpin/App` | First run, tab navigation, help and watch app links |
| `Fieldpin/Bridge` | Keychain, Garmin pairing and delivery |
| `Fieldpin/Camera` | AVFoundation, Photos, camera gestures and Shortcuts |
| `Fieldpin/Routes` | Location permission, area storage and optional planned courses |
| `Fieldpin/Home` | System browser sign-in, selected favorites and controls |
| `Kit` | Packet validation, map and image codecs, Home Assistant client and unit tests |

The watch opens the connection through the [Garmin iOS SDK](https://github.com/garmin/connectiq-companion-app-sdk-ios). Update both the dependency revision and lockfile together. The watch peers and corresponding manifest UUIDs are defined in `Packet.swift`. Each peer accepts a restricted set of operations. Frames, commands and map transfers carry short-lived state. No API key or publisher service is required.

Wayloom advertises offline name support with `i = 2` on an area request. WM2 adds a bounded dictionary and one name index per line to the same compact geometry as WM1. On older watches Fieldpin sends WM1 unchanged. Both versions require an exact length and SHA-256 match. The watch checks position locally. No reverse geocoding service is involved.

Stillcue requests short bursts with one transfer in flight. The binary path requires confirmation of a byte-array probe. Version 7 carries a full opening image, then measured motion and changed regions at display resolution. The receiver confirms a reference before the next burst. Losing a reference requires a new complete view. Older versions keep their original binary and text fallbacks. See [the watch protocol](https://github.com/bradleyseanf/garmin-stillcue/blob/main/docs/DEVELOPMENT.md#camera-checks).

For local development only, defining `FIELD_RADIO_CHECK` in the phone target for Swift and Objective-C enables short protected cache logs for USB diagnostics. They contain fixed state names, sizes, delivery codes, intervals and counts of distinct preview updates drawn by the watch. Intermediate motion positions do not increase the count. No image data, locations, credentials, device IDs or message bodies are logged. Leave it undefined in distributed builds.

Home Assistant uses a commit-pinned [client registration file](home-assistant.html). A fork that changes URL schemes needs its own matching registration, callback check, URL types and Garmin handoff settings. Test sign-in, cancellation, expiration and revocation on an isolated instance. Never publish test credentials or use household equipment as fixtures.

## GitHub Actions

Push to `dev` for [checks](../.github/workflows/ios.yml). Both `dev` and `main` run the secret scanner, source checks, Swift tests, Xcode builds, simulator UI test and app bundle checks. Tip tests run in an isolated simulator when an iOS 27.1 or newer runtime is available. The build log flags a skip on older runners. Pull requests run the checks without uploading a build. Push builds keep the simulator artifacts for seven days. GitHub’s macOS and Ubuntu hosted runners need no custom infrastructure.

For a source release, update the version, build date and build number, regenerate the project and update [the release notes](RELEASE.md). After `dev` passes, fast-forward `main` to the same commit. A successful owner push to `main` automatically publishes the source release after the build job passes. The job verifies both branch heads, the successful `dev` run and the current `main` build. It leaves existing tags in place. The owner can retry with **Publish Fieldpin source** on `main`. It uses only the job’s short-lived repository token. Apple signing stays on the Mac.

Dependabot groups GitHub Actions updates and checks the local Swift package each Monday. The Garmin SDK is pinned separately in Xcode, so [the SDK check](../scripts/check-sdk.py) compares that revision with Garmin’s latest stable tag. Review any changes before updating the XcodeGen spec and lockfile. CodeQL checks Swift, workflow files and Python on pushes, pull requests and a weekly schedule.

## Design

[Fieldpin design system](DESIGN.md) documents colors, type, layout and interaction rules for both platforms.

## Credits

The app code and original artwork are [MIT licensed](../LICENSE). Gabarito is distributed under the [SIL Open Font License](../licenses/gabarito-OFL.txt). Maps use OpenFreeMap, OpenMapTiles and OpenStreetMap. See [map data and test fixtures](ROUTES.md#map-data). The Garmin SDK is fetched by Swift Package Manager and has its own license.
