# Subfay Flutter SDK

App Store and Google Play purchases, checked by [Subfay](https://subfay.com)'s
server, with entitlements, offerings and a ready-made paywall.

## How it works

You only add your publishable key and your user id. The SDK runs the purchase
itself (StoreKit 2 on iOS and macOS, Google Play Billing on Android), sends it
to Subfay, and Subfay checks it with Apple or Google before anything is
unlocked. The purchase is finished, acknowledged or consumed only after that.
Entitlements always come from the Subfay server, never from the app.

## Install

```yaml
dependencies:
  subfay: ^2.0.0
```

Needs Flutter 3.41 or later, iOS 15+ for StoreKit 2, and Android API 21+.

## Usage

### 1. Configure

```dart
import 'package:subfay/subfay.dart';

await Subfay.instance.configure(
  apiKey: 'pk_live_xxxxx',              // pk_test_... with Environment.sandbox
  environment: Environment.production,
);
```

`configure` throws `InvalidConfigurationException` when the key does not fit
the environment, and refuses secret `sk_` keys.

### 2. Identify the user

After your own sign-in, with your stable user id:

```dart
await Subfay.instance.identify('user_123');
```

The id goes to the store with every purchase (`appAccountToken` on the App
Store, `obfuscatedAccountId` on Google Play), so store notifications reach the
right customer. The App Store only takes a UUID there; for any other id the SDK
sends Subfay's customer id instead. On Google Play the same happens for ids
longer than 64 characters or containing `@`.

### 3. Show the paywall

```dart
SubfayPaywall(
  onPurchase: (result) {
    if (result is PurchaseSucceeded) Navigator.pop(context);
  },
  onClose: () => Navigator.pop(context),
  fallback: const MyOwnPaywall(),
)
```

It shows the paywall designed in the dashboard with the price the store
reports, and always shows the Terms and Privacy links from the dashboard. A
plan whose price the store did not return cannot be bought. With no paywall in
the dashboard, `fallback` is shown.

### 4. Or buy from your own screen

```dart
final offering = await Subfay.instance.getCurrentOffering();
final plan = offering!.plans.first;

switch (await Subfay.instance.purchase(plan)) {
  case PurchaseSucceeded(:final result):
    unlock(result.activeEntitlements);
  case PurchasePending():
    showMessage('Waiting for approval');   // Ask to Buy, cash payment
  case PurchaseCancelled():
    break;
  case PurchaseRejected(:final result):
    showMessage(result.errorMessage ?? 'Could not confirm the purchase');
}
```

`Subfay.instance.getPaywall()` gives the offering with store prices and the
paywall's selection rules (`PaywallState`) for a screen of your own.

### 5. Check access

```dart
final premium = await Subfay.instance.hasEntitlement('premium');

ValueListenableBuilder<List<String>>(
  valueListenable: Subfay.instance.entitlements,
  builder: (context, keys, _) => keys.contains('premium') ? const Pro() : const Free(),
);
```

`entitlementsStream` gives the same as a stream.

### Restore

```dart
final restored = await Subfay.instance.restorePurchases();
```

### Consumables

Products typed "consumable" in the offering are consumed after Subfay confirms
them. For products bought outside an offering, pass
`ConfigOptions(consumableProductIds: {'coins_100'})` or
`purchaseProduct('coins_100', consumable: true)`. Balances:

```dart
final coins = await Subfay.instance.getBalance('coins_100');
await Subfay.instance.consume('coins_100', 10, idempotencyKey: 'unlock-level-12');
```

### Bringing your own purchase code

Set `ConfigOptions(handlesStoreTransactions: false)` and send each purchase
with `Subfay.instance.validatePurchase(id)`: the App Store transaction id, or
`packageName|productId|purchaseToken` on Google Play. Finishing the
transaction is then your job.

## Upgrading from 1.0

- `identify(externalUserId: 'x')` is now `identify('x')`, and it signs the
  user in on the server. 1.0 created the customer only on the device.
- Entitlements come from `/customers/me/entitlements`; 1.0 called a route the
  server does not have.
- `configure` throws on a wrong or secret key.
- New: `purchase`, `restorePurchases`, `getCurrentOffering`, `SubfayPaywall`,
  balances, customer profile, `entitlements` (ValueNotifier).
- The SDK now depends on `in_app_purchase` and `url_launcher`.

## License

MIT
