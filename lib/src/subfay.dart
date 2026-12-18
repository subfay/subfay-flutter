import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'client.dart';
import 'config.dart';
import 'errors.dart';
import 'in_app_purchase_store.dart';
import 'models.dart';
import 'paywall.dart';
import 'storage.dart';
import 'store.dart';
import 'version.dart';

/// The Subfay SDK.
///
/// ```dart
/// await Subfay.instance.configure(apiKey: 'pk_live_...');
/// await Subfay.instance.identify('user_123');
/// final result = await Subfay.instance.purchase(plan);
/// ```
///
/// The app only gives its publishable key and its user id. The SDK runs the
/// App Store or Google Play purchase, Subfay's server checks it with Apple or
/// Google, and only then is it finished and the entitlement granted. Nothing
/// the app or the device says decides what is unlocked.
class Subfay {
  Subfay._();

  static final Subfay instance = Subfay._();

  /// The SDK version, also sent in the User-Agent.
  static const String version = sdkVersion;

  SubfayClient? _client;
  StreamSubscription<List<String>>? _forward;
  final _entitlements = StreamController<List<String>>.broadcast();

  /// Active entitlement keys, now and whenever they change.
  final ValueNotifier<List<String>> entitlements = ValueNotifier(const []);

  SubfayClient _require() {
    final c = _client;
    if (c == null) throw const NotConfiguredException();
    return c;
  }

  bool get isConfigured => _client != null;

  /// Sets the SDK up. Call once at start, before anything else.
  ///
  /// [apiKey] is the publishable key (`pk_live_…`, or `pk_test_…` with
  /// [Environment.sandbox]). A secret `sk_` key is refused: anyone can read it
  /// out of an app. Throws [InvalidConfigurationException] for a wrong key.
  ///
  /// [storage], [httpClient] and [store] replace the defaults, for tests.
  Future<void> configure({
    required String apiKey,
    Environment environment = Environment.production,
    ConfigOptions options = const ConfigOptions(),
    SubfayStorage? storage,
    http.Client? httpClient,
    StoreBridge? store,
  }) async {
    validateApiKey(apiKey, environment);
    SubfayLogger.level = options.logLevel;
    final next = SubfayClient(
      apiKey: apiKey,
      environment: environment,
      options: options,
      storage: storage ?? SharedPreferencesStorage(),
      httpClient: httpClient ?? http.Client(),
      store: store ?? (options.handlesStoreTransactions && _storeSupported ? InAppPurchaseStore() : null),
    );
    final previous = _client;
    await _forward?.cancel();
    _client = next;
    _forward = next.entitlementsStream.listen(_publish);
    previous?.dispose();
    await next.start();
    _publish(next.cachedEntitlements);
  }

  static bool get _storeSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  void _publish(List<String> keys) {
    entitlements.value = List.unmodifiable(keys);
    if (!_entitlements.isClosed) _entitlements.add(entitlements.value);
  }

  /// Active entitlement keys whenever they change.
  Stream<List<String>> get entitlementsStream => _entitlements.stream;

  // Customer -----------------------------------------------------------------

  /// Signs your user in with Subfay. Call after your own login, with your
  /// stable user id. It is sent to the store with every purchase so store
  /// notifications reach the right customer.
  Future<Customer> identify(String appUserId) => _require().identify(appUserId);

  Customer? get currentCustomer => _client?.currentCustomer;

  /// 1.0 name, kept for upgrading.
  Future<Customer?> getCurrentCustomer() async => currentCustomer;

  Future<void> logout() async => _client?.logout();

  Future<CustomerProfile> getCustomerProfile({bool refresh = false}) => _require().customerProfile(refresh: refresh);

  Future<CustomerProfile> updateCustomer(CustomerUpdate update) => _require().updateCustomer(update);

  // Entitlements -------------------------------------------------------------

  /// Active entitlement keys. Uses the cache while it is fresh.
  Future<List<String>> getEntitlements() => _require().entitlementKeys();

  Future<List<EntitlementInfo>> getEntitlementDetails() => _require().entitlementDetails();

  Future<bool> hasEntitlement(String key) async => (await getEntitlements()).contains(key);

  /// Fetches entitlements from the server now.
  Future<List<String>> syncEntitlements() => _require().syncEntitlements();

  Future<void> refreshIfStale() async => _client?.refreshIfStale();

  /// True when the last refresh failed and cached entitlements are shown.
  bool get isStale => _client?.isStale ?? false;

  // Purchases ----------------------------------------------------------------

  /// Buys a plan from the current offering. Returns after Subfay's server has
  /// accepted or refused it; entitlements are already refreshed then.
  Future<PurchaseResult> purchase(OfferingPlan plan) {
    final product = plan.products.where((p) => p.storeProductId.isNotEmpty);
    if (product.isEmpty) {
      throw StoreException("Plan '${plan.identifier}' has no store product.");
    }
    return _require().purchase(product.first.storeProductId, consumable: product.first.isConsumable);
  }

  /// Buys a store product by id. [consumable] products are consumed (Google
  /// Play) after the server confirms them, so they can be bought again.
  Future<PurchaseResult> purchaseProduct(String productId, {bool? consumable}) =>
      _require().purchase(productId, consumable: consumable);

  /// Sends everything the store says the user owns to Subfay again.
  Future<RestoreResult> restorePurchases() => _require().restore();

  /// For apps that run purchases themselves (handlesStoreTransactions false):
  /// the App Store transaction id, or "packageName|productId|purchaseToken".
  Future<ValidatePurchaseResult> validatePurchase(String transactionId, {String? platform}) =>
      _require().validateExternal(transactionId,
          platform: platform ?? (defaultTargetPlatform == TargetPlatform.android ? 'android' : 'ios'));

  // Offerings ----------------------------------------------------------------

  Future<CurrentOffering?> getCurrentOffering() => _require().currentOffering();

  Future<Map<String, StoreProduct>> getStoreProducts(List<String> ids) => _require().storeProducts(ids);

  /// The current offering with store prices, ready for [SubfayPaywall] or your own screen.
  Future<PaywallState> getPaywall() async {
    final c = _require();
    final offering = await c.currentOffering();
    var prices = const <String, StoreProduct>{};
    if (offering != null) {
      try {
        prices = await c.storeProducts(offering.storeProductIds);
      } catch (e) {
        SubfayLogger.log('Could not load store prices: $e', LogLevel.warning);
      }
    }
    return PaywallState(offering: offering, prices: prices);
  }

  // Balances -----------------------------------------------------------------

  Future<List<ConsumableBalance>> getBalances() => _require().balances();

  Future<int> getBalance(String productId) => _require().balance(productId);

  /// Spends from a balance. [idempotencyKey] names the action (e.g.
  /// "unlock-level-12") so a retry is not charged twice.
  Future<int> consume(String productId, int amount, {required String idempotencyKey, String? reason}) =>
      _require().consume(productId, amount, idempotencyKey, reason: reason);

  /// Drops the configuration. For tests.
  @visibleForTesting
  Future<void> reset() async {
    await _forward?.cancel();
    _forward = null;
    _client?.dispose();
    _client = null;
    entitlements.value = const [];
  }
}
