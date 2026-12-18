## 2.0.0

- The SDK now runs App Store (StoreKit 2) and Google Play purchases itself:
  `purchase`, `purchaseProduct`, `restorePurchases`.
- Every purchase is checked by the Subfay server before access is granted; it
  is finished, acknowledged or consumed only after that. Purchases left open
  are checked again after the next `identify`, and renewals are picked up.
- The app user id goes to the store as `appAccountToken` / `obfuscatedAccountId`.
- `identify` signs in on the server, with a 24 hour token that renews by itself.
- Entitlements come from `/customers/me/entitlements` (fixes the 1.0 route).
- Offerings and `SubfayPaywall` with store prices and Terms/Privacy links.
- Consumable balances and customer profile.
- `configure` refuses secret keys and keys that do not match the environment.

## 1.0.0

- Initial release: configure, identify customers, check and stream entitlements,
  with local persistence via `shared_preferences`.
