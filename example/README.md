# Subfay Flutter sample

A Flutter app that runs each Subfay flow on its own screen, the way Stripe's
samples do: open a screen, press its button, and read the call and its result in
the log underneath. Every flow is one file in `lib/flows/`.

| Screen | Status |
| --- | --- |
| 1. Configure | Works |
| 2. Identify | Works |
| 3. Entitlements (has, all, sync, live stream) | Works |
| 4. Paywall | Not in the Flutter SDK yet |
| 5. Purchase | Not in the Flutter SDK yet |
| 6. Restore | Not in the Flutter SDK yet |
| 7. Balances | Not in the Flutter SDK yet |

The Flutter SDK currently covers configure, identify and entitlements. Paywall,
purchase, restore and balances are being added; their screens are already in the app
and say "not yet available". When the SDK adds a flow, replace its `NotYetScreen` in
`lib/main.dart` with a screen in `lib/flows/`.

## Set up your app in the Subfay dashboard

1. Create the app with the same bundle id (iOS) and package name (Android) as your app.
2. Add your products with their exact store product ids and attach them to entitlements
   (for example `premium`).
3. Create an offering, add plans and mark it as current.
4. Copy the **publishable** key: `pk_test_…` for Sandbox, `pk_live_…` for Production.
   Never put an `sk_` key in an app.
5. App Store: in App Store Connect → App Information → App Store Server Notifications, paste
   the URL from the Subfay dashboard and choose **Version 2**. Google Play: set up Real-time
   developer notifications with the topic from the dashboard.

## Run

Needs Flutter 3.47 or later (the sample uses `package:material_ui`).

```bash
cd example
flutter pub get
flutter run --dart-define=SUBFAY_API_KEY=pk_test_your_key
```

Set the bundle id / package name to your app's (`ios/Runner.xcodeproj`, `android/app/build.gradle.kts`)
before testing purchases. The sample uses the SDK in this repo; in your app run
`flutter pub add subfay`.

## How the pieces fit

- The app never decides access. Subfay's server checks each purchase with Apple or Google and
  grants the entitlements; the app reads them.
- Identify before buying, so the purchase and the store's later notifications land on the same customer.
- Finish a store transaction only after Subfay says it is valid.
