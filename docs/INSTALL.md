# Install Fieldpin

You need an iPhone on iOS 17 or later. Add your watch to [Garmin Connect](https://apps.apple.com/app/id583446403) and sync it once. You can use the phone features without a watch.

## On your iPhone

Until a public Apple download is available, install with a Mac and Xcode.

1. Download the [source ZIP](https://github.com/bradleyseanf/fieldpin-ios/archive/refs/heads/main.zip), unzip it and open `Fieldpin.xcodeproj`. Wait for Garmin’s SDK to resolve.
2. Select the Fieldpin target. Under **Signing & Capabilities**, choose your team and a unique bundle identifier for your own build. Keep automatic signing on.
3. Connect your iPhone, choose it as the run destination and press Run. Follow Apple’s [Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) if prompted. If iOS asks for trust, confirm only your own developer under **Settings → General → VPN & Device Management**.

A free [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/) needs a new build after seven days. The simulator download from GitHub Actions runs in Xcode’s Simulator.

## On your watch

Install each watch app once. Open the [Wayloom](https://github.com/bradleyseanf/garmin-wayloom#install), [Stillcue](https://github.com/bradleyseanf/garmin-stillcue#install), [Roomtap](https://github.com/bradleyseanf/garmin-roomtap#install) or [Thermlet](https://github.com/bradleyseanf/garmin-thermlet#install) instructions. [Find your exact model and size](https://bradleyseanf.github.io/fieldpin-ios/watches/). Unzip the download and copy only the matching program into GARMIN/APPS over USB. Both Venu 4 sizes also have direct downloads. Disconnect the watch after copying.

## Pair once

Tap **Choose watch** during setup. Select your watch in Garmin Connect and tap its name when you return to Fieldpin. Allow Bluetooth. Check **Watch** to see its current status. To pair later, return to the same tab.

If Garmin Connect opens without a choice, sync the watch there, make sure it is out of USB mode and return to Fieldpin. Tap **Try again**. Keep Bluetooth on and avoid force-quitting Fieldpin.

## Maps

Open **Maps** and tap **Use my area** once. Allow location, keep Fieldpin open and open Wayloom on your wrist. After **Map saved** you can leave your phone behind. Wayloom also draws a live trail without downloaded streets. Turn on **Automatic map sync** if you want to replace your area as you travel. [Map help](ROUTES.md)

## Camera

Open **Camera** in Fieldpin, tap **Open camera** and allow camera and add-to-Photos access. Keep that screen open and your iPhone unlocked. Open Stillcue on the watch. It controls Fieldpin’s camera. Apple’s Camera app is separate.

Tap the white shutter for a photo. Drag the zoom dial on the phone or tap the zoom value on the watch. Tap a face on your phone to follow focus on supported cameras. The watch shows a center crop. Use the arrows on your phone to see the full composition. **Camera options** lets you change **Live view** or enable **Video sound**. The watch view updates over Bluetooth and can lag behind the phone. Hold the phone steady to let fine detail fill in. Photo quality is independent of the watch view.

After setup you can say “Open the Fieldpin camera” to Siri. Unlock the phone if asked. The shortcut opens the camera without firing the shutter. [Watch controls](https://github.com/bradleyseanf/garmin-stillcue/blob/main/docs/CAMERA.md)

## Home Assistant

Open **Controls**. Enter your server address, such as `homeassistant.local`, a private IP or an HTTPS domain. Sign in on your server. Allow Local Network access for a local installation. Prefer HTTPS. A bare local address defaults to unencrypted HTTP on port 8123. Only continue over HTTP on trusted Wi-Fi.

Home Assistant checks a public GitHub file to verify where Fieldpin can receive its sign-in response. Your password goes to your server. Fieldpin saves the resulting credentials in this iPhone’s Keychain and sends them only to that server.

Choose up to eight safe favorites and enable **Share with Roomtap**. On the phone, tap a lamp’s name, set its brightness and color and tap **Apply**. On the watch, tap or drag the brightness bar. Hold a color lamp or tap the rainbow to choose a color. [Roomtap help](https://github.com/bradleyseanf/garmin-roomtap/blob/main/docs/HOME.md)

## Help

Tap the information button on **Home** for your version and build. [Report a problem](https://github.com/bradleyseanf/fieldpin-ios/issues) with the version, watch model and steps. Keep names, photos, locations, personal URLs, tokens and device IDs out of public reports. See [Privacy](../PRIVACY.md) and [Security](../SECURITY.md).
