# Fieldpin privacy policy

Effective 27 December 2026

Fieldpin has no sign-up, advertising, tracking, analytics or publisher-operated backend. The developer receives no photos, routes, sensor histories, credentials or Home Assistant state through the apps. No user data is sold.

## Your devices

Pairing opens Garmin Connect. Fieldpin uses Garmin’s Connect IQ SDK to talk to your chosen watch over Bluetooth. The watch selection and Home connection stay in this iPhone’s non-synchronizing Keychain. **Watch → Forget watch** removes the pairing and turns off Home access for that watch. Garmin Connect is a separate app with [its own privacy policy](https://www.garmin.com/privacy/connect/).

Routes and imported map geometry are processed locally. Saved personal routes use protected app files excluded from device backups. Use the route menu to remove a saved copy and remove watch copies separately. Deleting a copy does not change the original file in Files. The watch uses its GPS for navigation and does not send a track back to Fieldpin.

## Camera

Camera permission is requested when you open the camera. Photos permission is add-only. The microphone and low-resolution watch previews are optional and start off. Only the open camera screen can take pictures. Previews go to your selected watch and stay in memory. Temporary movie files are cleared after saving or on the next launch following an interruption.

Full photos and videos go to Apple Photos. They follow your Photos settings, including iCloud Photos if enabled. Delete them in Photos. Revoke camera, microphone, Photos or Bluetooth permission in iPhone Settings.

## Home Assistant

If you set up Home, the iPhone sends requests directly to the HTTPS server you enter. Its administrator manages the server’s data and logs. The token stays on the phone. Only the favorites you select share their labels, supported controls and status with the watch. Sharing can work while the iPhone is locked. Turn it off in Home at any time.

Use **Home → Remove connection** to delete the local connection and favorites. Revoke the token in your Home Assistant profile, especially before changing phones. Deleting an app alone may leave Keychain entries in place.

## Contact and changes

External links open only when selected. The linked service’s privacy policy applies. Policy updates appear on this page with their effective date. For support, [contact the maintainer](https://github.com/bradleyseanf/fieldpin-ios/issues/new). Keep personal details out of public issues. Use a [private security report](https://github.com/bradleyseanf/fieldpin-ios/security/advisories/new) for sensitive software concerns.
