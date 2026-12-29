# Before a public iPhone release

GitHub publishes source. [Fieldpin Release](DEVELOPMENT.md#release-to-testflight) sends versioned builds to internal TestFlight. Public testers use TestFlight and customers install Fieldpin from the App Store.

## Test the release build

Use an iPhone with a current Garmin Connect installation and test both Venu 4 sizes plus button-only, MIP and rectangular models. Start from a clean install and repeat once as an upgrade. Keep recorded results separate from public source.

| Test | A passing result |
| --- | --- |
| Setup | Cancel, select, confirm, relaunch and forget a watch. A replacement watch needs a new sharing choice. |
| Privacy | Deny each permission, then restore it. Verify that the UI remains usable. No camera access after leaving the viewfinder. |
| Wayloom | With only the standalone watch app installed, download a public area, interrupt and resume the transfer, get a fresh outdoor fix, disconnect the phone and exit the map with Back. |
| Maps on the move | Check a street, a trail and an ambiguous intersection. Pan away and recenter. Test an upgrade from a nameless area. Check opt-in, foreground-only updates, a real boundary crossing, a locked phone, switching watches and opting out. |
| Wayloom Workout | With only the data field installed, verify a GPS trail in a native Garmin activity. Turn on Workout map. Show the one-field screen in an activity. Check the sync confirmation and verify Garmin records only one activity. Then install both and confirm each keeps its own map. Turn the switch off, replace the area and confirm the field keeps its old map. |
| Stillcue | Test selfie, rear lens, the dial, local tap focus, timer, shutter, Photos, silent video and microphone. Check live view after slow delivery, stop, reconnect and lock. |
| Roomtap | Use a separate safe test system. Verify sign-in, cancellation, a dimmer, color selection, a delayed light response, lost connectivity, token renewal and sign-out. |
| Accessibility | Check VoiceOver, larger Dynamic Type, high contrast, Reduce Motion, and light and dark appearance. |

## Optional tips

The free app works without a product in App Store Connect. [Test and prepare the tip](SUPPORT.md) before making the listing available. Keep test products out of a distribution archive.

## Apple distribution

1. Confirm the version, build number and source commit in Xcode Cloud and App Store Connect. For a local archive, select the intended Apple Developer Program team in Xcode and validate the Release archive in Organizer.
2. Check that each Connect IQ link opens its intended public listing for a signed-out user. The submitted store IDs in the app differ from the watch manifest IDs. Release verification checks both the source and built Info.plist. Recheck the encryption declaration if any dependency or networking practice changes.
3. Verify the archive, [third-party SDK requirements](https://developer.apple.com/support/third-party-SDK-requirements/) and combined privacy report. Review permission descriptions, Home Assistant network access, the area request, device-side focus, keychain use, map credits and photo storage against [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/).
4. Check app name availability, support and privacy URLs, age rating, export compliance and distribution territories in App Store Connect. Provide genuine, current screenshots. Keep any device details and household or location data out of them.
5. In App Review notes, explain the watch pairing steps, external hardware and Bluetooth background mode. Apple needs [access to account-based and hardware-dependent features](https://developer.apple.com/app-store/review/guidelines/). Arrange isolated reviewer access or agree on a review method with Apple. Keep credentials out of the repository and public metadata.
6. Test the processed build in [internal TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/). For a public beta, choose the external group and complete any required beta review. To ship, select the tested build in the App Store version and submit it for App Review.

Review [Garmin’s submission process](https://developer.garmin.com/connect-iq/submit-an-app/) separately for all five Connect IQ listings: the four standalone watch products and the separately installed Wayloom Workout data field. A signed Connect IQ package stays with its publisher until submission.
