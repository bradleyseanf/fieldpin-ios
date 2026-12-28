# Optional tips

Open **Watch → About Fieldpin → Buy me a coffee**. Only a real StoreKit offer enables the purchase button. The amount comes from StoreKit. Each tip is a single purchase. Every feature stays free on the phone and watch.

Fieldpin starts a transaction listener at launch and looks up the product when you open Buy me a coffee. Apple handles confirmation and payment. Fieldpin keeps only the current status in memory. It has no tip account, server, analytics or purchase history.

## Test locally

Run `scripts/test-tips.sh` with an iOS 27.1 or later simulator installed for an isolated test. For interactive testing, choose the **FieldpinCoffeeTests** scheme on an iPhone simulator. **Product → Test** runs the [StoreKitTest session](https://developer.apple.com/documentation/storekittest/sktestsession) serially. **Product → Run** uses the same [local configuration](../Tests/StoreKit/Coffee.storekit) for manual checks. The US test storefront uses $4.99 for a single tip. This configuration creates no App Store product and makes no real charges.

The normal **Fieldpin** scheme has no test products. **FieldpinCoffeeHost** is a separate simulator app. It loads the test bundle and checks for an Xcode transaction environment before testing the production tip code. If [StoreKit Testing fails to save its configuration on iOS 26.5](https://developer.apple.com/forums/thread/826971), choose a newer simulator runtime.

The suite creates transactions through `SKTestSession.buyProduct` only. It supplies the local purchase, cancellation, failure, pending and failed verification results at the purchase boundary. A local StoreKit transaction completes the pending case through the app’s update listener. Use the manual checks for the confirmation sheet and Ask to Buy.

### Manual checks

1. Open About and select Buy me a coffee. Check the price, the optional tip explanation and the layout at large text sizes.
2. Tap twice quickly. Check for one confirmation sheet. Cancel and confirm that the button returns. Complete a test tip and check for a single inline thank-you.
3. Simulate Ask to Buy. Close About while approval is pending, then approve in Xcode. Reopen About and check the acknowledgment. A pending request cannot start a second purchase during that session.
4. Simulate a failure, an interrupted purchase and a refund. Only a verified, matching, unrevoked tip should receive thanks. Relaunch to check that unfinished transactions are handled. No test should change feature access.
5. With the test product removed or purchases restricted, check that no price or purchase action appears. Verify the reason and the retry option when appropriate.

## Before accepting real tips

The publisher handles the following privately. Keep credentials, account details and signing files out of the repository.

1. Review [Apple’s purchase setup](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/overview-for-configuring-in-app-purchases/) and [App Review Guideline 3.1.1](https://developer.apple.com/app-store/review/guidelines/#in-app-purchase). The Account Holder completes the Paid Apps Agreement, tax and banking details. Check the bundle ID and In-App Purchase capability for the signed app.
2. In App Store Connect, confirm the [consumable](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-consumable-or-non-consumable-in-app-purchases/) with ID `com.bradleyseanf.fieldpin.coffee`. Check the US $4.99 price, regional prices, localization, tax category and availability. Test in Apple’s sandbox with the local configuration disabled. Submit the first in-app purchase with a new app version and explain the optional tip in the review notes.
3. The [Connect IQ Agreement](https://developer.garmin.com/downloads/connect-iq/sdks/agreement.html) counts solicited tips connected to a Connect IQ app as monetization. Check applicable Garmin disclosures for the iPhone companion even though the watch apps remain free.
4. The [Open Home Foundation’s logo rules](https://contributors.home-assistant.io/brand/name-and-logo/#trademark-and-permission) require written permission for commercial use. They do not explicitly address free software with optional tips. Keep the logo separate from payment prompts and confirm permission with the Foundation or omit the logo before accepting tips.
