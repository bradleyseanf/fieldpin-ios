# Security

[Report a security issue privately](https://github.com/bradleyseanf/fieldpin-ios/security/advisories/new). Include the affected version and redacted reproduction steps. Exclude tokens, keys, signing profiles, addresses, media, locations and device identifiers.

## Protect your home

Choose a trusted HTTPS server and a dedicated non-administrator account. Check the domain before signing in. A local HTTP address sends credentials without transport encryption. Avoid public or shared Wi-Fi. Check which automations a switch can trigger before sharing it. The watch can act as a remote even while the paired phone is locked.

If you lose the watch, disable sharing in **Controls**, forget the watch and remove its Garmin pairing. If you lose the phone, revoke the session under **Profile → Security** on your server.

## Project safeguards

Fieldpin signs in through Home Assistant with a fresh state value and a PKCE challenge. The public client document lists only the app callback. It contains no secret. The app validates the callback and sends token and API requests directly to the configured origin without following redirects. Credentials use the local Keychain and never go into a watch packet.

Watch requests are limited to the selected device and app, a short-lived session, supported actions and selected favorites. Use current phone and watch versions together. Check [Privacy](PRIVACY.md) for storage and removal details.

The Xcode project omits personal teams. GitHub Actions runs unsigned builds without Apple credentials. Xcode Cloud signs release archives and distributes them to internal TestFlight. Only trusted maintainers should have permission to push release tags. The Garmin iOS SDK is pinned by commit. Keep keys, profiles, clips, device logs and private archives outside the repository.
