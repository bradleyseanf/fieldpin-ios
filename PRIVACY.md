# Fieldpin privacy policy

Effective 28 December 2026

Fieldpin uses no publisher account, relay, tracking, advertising or analytics service. The developer receives no photos, routes, thermometer history, access credentials or Home Assistant state through Fieldpin. No personal data is sold. You choose which services to use.

## Your watch

Pairing opens Garmin Connect. You confirm your selection in Fieldpin. Garmin’s Connect IQ SDK communicates with the watch over Bluetooth. [Garmin Connect has its own privacy policy](https://www.garmin.com/privacy/connect/).

Your watch choice, camera preferences and Home Assistant connection use the iPhone’s non-synchronizing Keychain. This allows communication after the first unlock following a restart. **Watch → Forget watch** disconnects Fieldpin and disables Roomtap sharing. Saved maps have separate copies on each device. Delete watch copies on the watch, especially before giving it to someone else.

## Maps

**Use my area** and **Update my area** request a location while you use Fieldpin. Your phone downloads public tiles directly from [OpenFreeMap](https://openfreemap.org/). The provider receives your IP address, an app identifier and tile coordinates that reveal the approximate area. Fieldpin sends the provider no precise GPS fix, live trail, imported route or watch identity.

[OpenFreeMap’s privacy policy](https://openfreemap.org/privacy/) explains its log retention. Normal access logs omit IP addresses and map URLs. If a download fails, error logs can contain both the requested map URL and your IP address for seven days. Security incident logs may include IP addresses for up to 30 days. Apple’s privacy label accounts for this possible link between network information, approximate area and diagnostics.

**Automatic map sync** starts off. If you enable it for your chosen watch, Fieldpin checks the area when you open Maps. With Always location permission, Precise Location and Background App Refresh, the phone can also wake Fieldpin near the edge of the saved area to make the same tile requests. Fieldpin monitors one boundary and uses low-power significant-movement events to recover missed boundary wakes. A recent, sufficiently accurate fix is required for each download; movement events are not stored or sent as a trail. It keeps only the current area. Switch sync off in **Maps** to stop automatic checks and downloads. Forgetting or changing watches also ends this permission in Fieldpin.

**Workout map** sends your saved area to the separately installed Wayloom Workout field on the selected watch when that screen is visible. This choice is stored in this iPhone’s Keychain. It starts off for new setups. If this watch already confirmed a saved workout map in an earlier version, Fieldpin keeps sharing enabled. Turning it off stops future transfers and leaves the existing watch copy in place. It never enables background location.

With permission, opening Maps can refresh the selected watch’s starting point once. Tapping the target on Wayloom while waiting for GPS can also request a refresh with Maps open. This iPhone estimate is rounded to a 50 m grid, stays in memory and expires after two minutes. The estimate itself needs no network request. Automatic map sync can independently refresh the area. The watch uses its own GPS for tracking. The standalone Wayloom trail ends when you exit. The standalone app and workout field keep their own offline map copies. If you use the optional workout field, Garmin controls activity recording and any sharing you enabled in Garmin Connect.

The saved area contains simplified streets, paths, available names and water, an approximate map center, the date and transfer information for your chosen watch. Maps and imported courses use protected local files excluded from iPhone backups. With automatic sync enabled, iOS can make the map available while locked after the first unlock following a restart. Remove the map in **Maps**. Original imports remain in Files. Deleting a phone copy leaves the watch copy in place.

## Camera

Fieldpin asks for camera and add-only Photos access when you open the viewfinder. The microphone is optional and starts off. The color live view defaults to on with a paired watch. You can disable it before opening the camera. Remote capture is limited to the open Fieldpin camera and selected watch. Viewfinder frames are held in memory. Focus uses on-device camera metadata and does not identify people or store face details.

Full photos and videos go to Apple Photos and follow your Photos settings, including iCloud Photos if enabled. Temporary video files are cleared after saving or at the next launch after an interruption. Delete media in Photos. Change camera, Photos, microphone, Bluetooth, local network or location permissions in iPhone Settings.

## Home Assistant

When you sign in, your Home Assistant server can retrieve Fieldpin’s [public registration document](https://raw.githubusercontent.com/bradleyseanf/fieldpin-ios/745af78d1486bd8b9621b633abddbf3b3754a873/docs/home-assistant.html) from GitHub. GitHub can see that request, including the requester’s IP address. The document describes where to return after sign-in. Fieldpin sends GitHub no password, sign-in code or token. You sign in on your own server in a system browser sheet.

Fieldpin stores the server address, credentials, favorites and sharing choice in the iPhone Keychain. It sends credentials only to that server. Use HTTPS whenever possible. HTTP on a private network is unencrypted. Anyone able to observe that traffic may be able to read or alter it. Your server operator controls its data and logs.

You can choose up to eight favorites. Only selected labels, states and supported controls are shared with Roomtap. Your watch never receives the server token. **Share with Roomtap** allows control while the iPhone is locked if the Bluetooth connection is available. Switch it off in **Controls** to stop sharing.

Choose **Remove connection** to delete the local connection and favorites. Fieldpin also asks the server to revoke access. If that fails, end the Fieldpin session under **Profile → Security** in Home Assistant. Do this before giving away a device. Keychain entries may survive app deletion.

## Optional tips

Opening Buy me a coffee checks for a one-time tip in Apple’s App Store. If available, the price is supplied by Apple. Payment and purchase history stay with Apple. Fieldpin verifies the transaction on the device and keeps no separate purchase history. A tip unlocks no features.

## Contact

External links and services have their own privacy policies. Updates to this policy appear here with their effective date. Email [Fieldpin support](https://bradleyseanf.github.io/fieldpin-ios/privacy/#contact) for privacy questions. Please omit sign-in details and exact locations. Use a [private security report](https://github.com/bradleyseanf/fieldpin-ios/security/advisories/new) for sensitive software concerns.
