# Development

Fieldpin is a SwiftUI app for iPhone on iOS 17 or later. Use a current Xcode with the iOS 26 SDK or later. The system supplies the tab bar and glass controls on supported versions. Older versions use standard materials. The Xcode project is checked in. XcodeGen 2.49.1 can regenerate it from `project.yml`.

## Run checks

```sh
xcrun swift test --package-path Kit
scripts/check-project.sh
python3 -B scripts/verify.py
scripts/ci.sh
```

The last command builds an unsigned iPhone target, runs the navigation test on a new disposable iOS Simulator, verifies the packaged metadata and saves a simulator ZIP and SHA-256 file under `build/`. A simulated phone cannot check a real Garmin radio or camera. See [testing on devices](DISTRIBUTION.md).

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

Home Assistant uses a commit-pinned [client registration file](home-assistant.html). A fork that changes URL schemes needs its own matching registration, callback check, URL types and Garmin handoff settings. Test sign-in, cancellation, expiration and revocation on an isolated instance. Never publish test credentials or use household equipment as fixtures.

## GitHub Actions

Push to `dev` for [checks](../.github/workflows/ios.yml). Both `dev` and `main` run the secret scanner, source checks, Swift tests, Xcode builds, simulator UI test and app bundle checks. Pull requests run the checks without uploading a build. Push builds keep the simulator artifacts for seven days. GitHub’s macOS and Ubuntu hosted runners need no custom infrastructure.

For a source release, update the version, build date and build number, regenerate the project and update [the release notes](RELEASE.md). After `dev` passes, fast-forward `main` to the same commit. Once both checks pass, the owner can run **Publish Fieldpin source** on `main`. The job verifies the two branch heads, checks both push runs and creates a fresh release tag. It uses only the job’s short-lived repository token. Apple signing stays on the Mac.

## Design

[Fieldpin design system](DESIGN.md) documents colors, type, layout and interaction rules for both platforms.

## Credits

The app code and original artwork are [MIT licensed](../LICENSE). Gabarito is distributed under the [SIL Open Font License](../licenses/gabarito-OFL.txt). Maps use OpenFreeMap, OpenMapTiles and OpenStreetMap. See [map data and test fixtures](ROUTES.md#map-data). The Garmin SDK is fetched by Swift Package Manager and has its own license.
