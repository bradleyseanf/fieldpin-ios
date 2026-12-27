# Install Fieldpin

Use an iPhone on iOS 17 or later, a Venu 4 paired with [Garmin Connect](https://apps.apple.com/app/id583446403), and a Mac with a recent Xcode. Download a [ZIP of the source](https://github.com/bradleyseanf/fieldpin-ios/archive/refs/heads/dev.zip) and open `Fieldpin.xcodeproj`. Xcode resolves Garmin’s SDK.

Choose the Fieldpin app target, then **Signing & Capabilities**. Select your team and a unique bundle ID for your build. Keep automatic signing on. Connect your iPhone, choose it as the destination and press Run. Apple may ask you to enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device). Trust only your own developer entry under **Settings → General → VPN & Device Management** if prompted. A [personal team](https://developer.apple.com/help/account/basics/about-your-developer-account) requires a new build after seven days.

## Pair once

Open Fieldpin and tap **Choose watch**. Select your Venu in Garmin Connect and confirm in Fieldpin. Allow Bluetooth. If the watch is missing, first sync it in Garmin Connect, disconnect its USB cable and return to Fieldpin. Leave Bluetooth on and avoid force-quitting the app.

## Camera

Open Camera in Fieldpin. Enable watch previews or video audio in the top right if desired. Tap **Open camera**, allow the requested permissions and open Stillcue on the watch. Keep the iPhone camera open and unlocked. The camera also works from the phone itself. A preview is occasional and grayscale. Closing the camera ends remote access.

## Home

Enter the HTTPS origin and a long-lived access token from the Security tab of your Home Assistant profile. Use a dedicated non-admin account. Pick up to eight safe favorites and save. Confirm **Share with Roomtap** is on for the watch you chose. Enable local network access for a LAN server. Use a valid certificate and a hostname reachable from your iPhone. Keep the token private.

## Help

Use [Issues](https://github.com/bradleyseanf/fieldpin-ios/issues) for feedback. Include the app version and watch size. Omit photos, addresses, tokens and device IDs. See the [map guide](ROUTES.md) and [privacy policy](../PRIVACY.md).
