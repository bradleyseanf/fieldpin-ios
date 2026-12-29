# Set up Fieldpin

## On your iPhone

Fieldpin Watch Tools needs iOS 17 or later. The [App Store listing](https://apps.apple.com/app/id6852918972) will open at release. Open the [iPhone download page](https://bradleyseanf.github.io/fieldpin-ios/support/#iphone) on your phone. If you’re joining the beta, tap **View in TestFlight**, then **Install**.

Add your watch in [Garmin Connect](https://apps.apple.com/app/id583446403) and sync once.

## On your watch

Choose only the downloads you want. Open each listing in Connect IQ, tap **Install** when available, then sync in Garmin Connect. Check each listing for watch compatibility. Wayloom and Wayloom Workout install separately.

| Connect IQ | What it does |
| --- | --- |
| [Wayloom](https://apps.garmin.com/apps/608603db-51bb-4feb-8157-151a5f462a45) | Standalone app from your watch’s app list. Shows your GPS trail and optional saved streets. |
| [Wayloom Workout](https://apps.garmin.com/apps/743b9615-a5d4-4a7c-8662-09d160ec1c02) | Separate activity data field. Adds a map screen to Garmin’s native Run or Walk; no standalone Wayloom app required. [Workout setup](ROUTES.md#during-a-garmin-workout) |
| [Stillcue](https://apps.garmin.com/apps/799e2635-d4a8-4829-9fa4-aff3f39fd952) | Controls Fieldpin’s camera. |
| [Roomtap](https://apps.garmin.com/apps/01de8160-8d2b-46c3-bc3c-032e045e9646) | Controls selected Home Assistant devices. |
| [Thermlet](https://apps.garmin.com/apps/6cdc0493-a0ca-4983-b8e7-6560962c509d) | Checks the watch sensor without a phone. |

[Check watch compatibility](https://bradleyseanf.github.io/fieldpin-ios/watches/)

## Pair once

Tap **Choose watch** during setup. Select your watch in Garmin Connect and tap its name when you return to Fieldpin. Allow Bluetooth. Check **Watch** to see its current status. To pair later, return to the same tab.

If Garmin Connect opens without a choice, sync the watch there and return to Fieldpin. Tap **Try again**. Keep Bluetooth on and avoid force-quitting Fieldpin.

## Maps

### Wayloom (standalone)

Open **Maps** and tap **Use my area** once. Allow location, keep Fieldpin open and open Wayloom on your wrist. After **Map saved** you can leave your phone behind. Wayloom also draws a live trail without downloaded streets.

### Wayloom Workout (activity data field)

In Fieldpin, open **Watch → Wayloom Workout**. Install the data field and sync in Garmin Connect. If the watch prompts you, select **Run** or **Walk** and Garmin adds the map screen. If you can’t find it, tap **Map screen missing?** in Fieldpin for the [manual steps](ROUTES.md#during-a-garmin-workout).

For optional streets, save your area in Maps and turn on **Workout map**. Show the field near your phone until Fieldpin says **Map synced**. Each download keeps its own saved map. Turn on **Automatic map sync** to refresh your area as you travel. [Map help](ROUTES.md)

## Camera

Open **Camera** in Fieldpin, tap **Open camera** and allow camera and add-to-Photos access. Keep that screen open and your iPhone unlocked. Open Stillcue on the watch. It controls Fieldpin’s camera. Apple’s Camera app is separate.

Tap the white shutter for a photo. Drag the zoom dial on the phone or tap the zoom value on the watch. Tap a face on your phone to follow focus on supported cameras. The watch shows a center crop. Use the arrows on your phone to see the full composition. **Camera options** lets you change **Live view** or enable **Video sound**. The watch view updates over Bluetooth and can lag behind the phone. Hold the phone steady to let fine detail fill in. Photo quality is independent of the watch view.

After setup you can say “Open the Fieldpin camera” to Siri. Unlock the phone if asked. The shortcut opens the camera without firing the shutter. [Watch controls](https://github.com/bradleyseanf/garmin-stillcue/blob/main/docs/CAMERA.md)

## Home Assistant

Open **Controls**. Enter your server address, such as `homeassistant.local`, a private IP or an HTTPS domain. Sign in on your server. Allow Local Network access for a local installation. Prefer HTTPS. A bare local address defaults to unencrypted HTTP on port 8123. Only continue over HTTP on trusted Wi-Fi.

Home Assistant checks a public GitHub file to verify where Fieldpin can receive its sign-in response. Your password goes to your server. Fieldpin saves the resulting credentials in this iPhone’s Keychain and sends them only to that server.

Choose up to eight safe favorites and enable **Share with Roomtap**. On the phone, tap a lamp’s name, set its brightness and color and tap **Apply**. On the watch, tap or drag the brightness bar. Hold a color lamp or tap the rainbow to choose a color. [Roomtap help](https://github.com/bradleyseanf/garmin-roomtap/blob/main/docs/HOME.md)

## Optional tip

Open **Watch → About Fieldpin → Buy me a coffee**. Apple shows the price before you confirm. The tip is optional and every tool stays free. If purchases aren’t available, you can check again later.

## Help

Tap the information button on **Home** for your version and build. [Report a problem](https://github.com/bradleyseanf/fieldpin-ios/issues) with the version, watch model and steps. Keep names, photos, locations, personal URLs, tokens and device IDs out of public reports. See [Privacy](../PRIVACY.md) and [Security](../SECURITY.md).
