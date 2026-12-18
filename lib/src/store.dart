import 'models.dart';

/// One purchase as the store reports it.
class StoreTransaction {
  const StoreTransaction({
    required this.transactionId,
    required this.productId,
    required this.key,
    this.isAcknowledged = false,
    this.isPending = false,
    this.native,
  });

  /// What Subfay's `/iap/validate` takes: the App Store transaction id, or
  /// "packageName|productId|purchaseToken" on Google Play.
  final String transactionId;
  final String productId;

  /// Identifies the purchase across reports (transaction id or purchase token).
  final String key;

  /// Google Play: already acknowledged. Always false on the App Store.
  final bool isAcknowledged;

  /// Paid later (cash, Ask to Buy). Not validated until it completes.
  final bool isPending;

  /// The store's own object, needed to finish it.
  final Object? native;
}

sealed class StorePurchaseOutcome {
  const StorePurchaseOutcome();
}

class StorePurchaseSuccess extends StorePurchaseOutcome {
  const StorePurchaseSuccess(this.transaction);
  final StoreTransaction transaction;
}

class StorePurchaseCancelled extends StorePurchaseOutcome {
  const StorePurchaseCancelled();
}

class StorePurchasePending extends StorePurchaseOutcome {
  const StorePurchasePending();
}

/// Google Play: the user already owns it (an earlier purchase was never finished).
class StorePurchaseAlreadyOwned extends StorePurchaseOutcome {
  const StorePurchaseAlreadyOwned();
}

/// The App Store or Google Play, as the SDK needs it. The default is
/// `InAppPurchaseStore`; tests pass a fake.
abstract class StoreBridge {
  /// "ios" or "android", as Subfay's server expects.
  String get platform;

  Future<List<StoreProduct>> products(List<String> ids);

  /// Starts the store's purchase sheet. [accountToken] goes in as
  /// appAccountToken (App Store, must be a UUID) or obfuscatedAccountId (Google Play).
  Future<StorePurchaseOutcome> purchase(String productId, {String? accountToken, bool consumable = false});

  /// Purchases not finished yet: unfinished App Store transactions, or
  /// Google Play purchases the app still owns.
  Future<List<StoreTransaction>> openPurchases();

  /// Everything the user owns now, for restore.
  Future<List<StoreTransaction>> ownedPurchases();

  /// Finishes (App Store), acknowledges or consumes (Google Play).
  Future<void> finish(StoreTransaction transaction, {bool consume = false});

  /// Purchases that arrive outside [purchase]: renewals, Ask to Buy
  /// approvals, pending payments that completed, offer codes.
  void setUpdateListener(void Function(StoreTransaction transaction)? listener);

  void dispose();
}
