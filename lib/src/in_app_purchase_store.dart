import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';

import 'errors.dart';
import 'models.dart';
import 'store.dart';

/// The App Store (StoreKit 2) and Google Play (Billing Library), through the
/// official in_app_purchase plugin. The SDK uses it by default.
///
/// Nothing is finished, acknowledged or consumed here on its own: the SDK
/// calls [finish] only after Subfay's server has confirmed the purchase.
class InAppPurchaseStore implements StoreBridge {
  InAppPurchaseStore({InAppPurchase? iap}) : _iap = iap ?? InAppPurchase.instance {
    _subscription = _iap.purchaseStream.listen(_onPurchases, onError: (Object e) {
      for (final w in _waiting.values) {
        if (!w.isCompleted) w.completeError(StoreException(e.toString()));
      }
      _waiting.clear();
    });
  }

  final InAppPurchase _iap;
  late final StreamSubscription<List<PurchaseDetails>> _subscription;
  final _waiting = <String, Completer<StorePurchaseOutcome>>{};
  final _details = <String, ProductDetails>{};
  void Function(StoreTransaction)? _listener;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  @override
  String get platform => _isAndroid ? 'android' : 'ios';

  @override
  void setUpdateListener(void Function(StoreTransaction transaction)? listener) => _listener = listener;

  @override
  void dispose() => _subscription.cancel();

  @override
  Future<List<StoreProduct>> products(List<String> ids) async {
    final wanted = ids.where((id) => id.isNotEmpty).toSet();
    if (wanted.isEmpty) return const [];
    final response = await _iap.queryProductDetails(wanted);
    if (response.error != null && response.productDetails.isEmpty) {
      throw StoreException(response.error!.message, code: response.error!.code);
    }
    final chosen = <String, ProductDetails>{};
    for (final d in response.productDetails) {
      // Google Play lists one entry per subscription offer; use the base plan.
      final existing = chosen[d.id];
      if (existing == null || (_isBasePlan(d) && !_isBasePlan(existing))) chosen[d.id] = d;
    }
    _details.addAll(chosen);
    return chosen.values.map(_map).toList();
  }

  @override
  Future<StorePurchaseOutcome> purchase(String productId, {String? accountToken, bool consumable = false}) async {
    var details = _details[productId];
    if (details == null) {
      await products([productId]);
      details = _details[productId];
    }
    if (details == null) {
      throw StoreException(
          "The store has no product '$productId'. Check the product id and that it is ready for sale.");
    }
    final waiter = Completer<StorePurchaseOutcome>();
    _waiting[productId] = waiter;
    final param = PurchaseParam(productDetails: details, applicationUserName: accountToken);
    bool started;
    try {
      // Android: never consume before Subfay has validated the purchase.
      started = consumable
          ? await _iap.buyConsumable(purchaseParam: param, autoConsume: !_isAndroid)
          : await _iap.buyNonConsumable(purchaseParam: param);
    } on PlatformException catch (e) {
      _waiting.remove(productId);
      // StoreKit 2: an earlier transaction for this product was never finished.
      if (e.code == 'storekit_duplicate_product_object') return const StorePurchaseAlreadyOwned();
      throw StoreException(e.message ?? e.code, code: e.code);
    }
    if (!started) {
      _waiting.remove(productId);
      if (_isAndroid) {
        final owned = await openPurchases();
        if (owned.any((t) => t.productId == productId && !t.isPending)) return const StorePurchaseAlreadyOwned();
      }
      throw const StoreException('The store could not start the purchase.');
    }
    return waiter.future;
  }

  @override
  Future<List<StoreTransaction>> openPurchases() async {
    if (_isAndroid) {
      final addition = _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
      final response = await addition.queryPastPurchases();
      return response.pastPurchases.map(_transaction).toList();
    }
    final unfinished = await SK2Transaction.unfinishedTransactions();
    return unfinished.map((t) => _sk2(t, finished: false)).toList();
  }

  @override
  Future<List<StoreTransaction>> ownedPurchases() async {
    if (_isAndroid) return openPurchases();
    final result = <StoreTransaction>[...await openPurchases()];
    final seen = result.map((t) => t.key).toSet();
    for (final t in await SK2Transaction.currentEntitlements()) {
      if (seen.add(t.id)) result.add(_sk2(t, finished: true));
    }
    return result;
  }

  @override
  Future<void> finish(StoreTransaction transaction, {bool consume = false}) async {
    final native = transaction.native;
    if (native is GooglePlayPurchaseDetails) {
      if (consume) {
        final addition = _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
        final result = await addition.consumePurchase(native);
        if (result.responseCode != BillingResponse.ok) {
          throw StoreException('Consume failed: ${result.responseCode} ${result.debugMessage ?? ''}');
        }
      } else {
        await _iap.completePurchase(native);
      }
    } else if (native is PurchaseDetails) {
      await _iap.completePurchase(native);
    } else if (native is SK2Transaction) {
      await SK2Transaction.finish(int.parse(native.id));
    }
  }

  void _onPurchases(List<PurchaseDetails> purchases) {
    for (final d in purchases) {
      var waiter = _waiting.remove(d.productID);
      if (waiter == null && d.productID.isEmpty && _waiting.length == 1) {
        // Google Play reports some failures without a product.
        final only = _waiting.keys.first;
        waiter = _waiting.remove(only);
      }
      switch (d.status) {
        case PurchaseStatus.pending:
          if (waiter != null && !waiter.isCompleted) waiter.complete(const StorePurchasePending());
        case PurchaseStatus.canceled:
          if (waiter != null && !waiter.isCompleted) waiter.complete(const StorePurchaseCancelled());
        case PurchaseStatus.error:
          if (waiter != null && !waiter.isCompleted) {
            final message = d.error?.message ?? 'The purchase failed.';
            if (message.contains('itemAlreadyOwned')) {
              waiter.complete(const StorePurchaseAlreadyOwned());
            } else {
              waiter.completeError(StoreException(message, code: d.error?.code));
            }
          }
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final t = _transaction(d);
          if (waiter != null && !waiter.isCompleted) {
            waiter.complete(t.isPending ? const StorePurchasePending() : StorePurchaseSuccess(t));
          } else {
            _listener?.call(t);
          }
      }
    }
  }

  StoreTransaction _transaction(PurchaseDetails d) {
    if (d is GooglePlayPurchaseDetails) {
      final w = d.billingClientPurchase;
      return StoreTransaction(
        transactionId: '${w.packageName}|${d.productID}|${w.purchaseToken}',
        productId: d.productID,
        key: w.purchaseToken,
        isAcknowledged: w.isAcknowledged,
        isPending: w.purchaseState == PurchaseStateWrapper.pending,
        native: d,
      );
    }
    final id = d.purchaseID ?? '';
    return StoreTransaction(transactionId: id, productId: d.productID, key: id, native: d);
  }

  StoreTransaction _sk2(SK2Transaction t, {required bool finished}) => StoreTransaction(
        transactionId: t.id,
        productId: t.productId,
        key: t.id,
        isAcknowledged: finished,
        native: t,
      );

  static bool _isBasePlan(ProductDetails d) {
    if (d is! GooglePlayProductDetails) return true;
    final index = d.subscriptionIndex;
    final offers = d.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null) return true;
    return offers[index].offerId == null;
  }

  static StoreProduct _map(ProductDetails d) {
    var displayPrice = d.price;
    var price = d.rawPrice;
    var currency = d.currencyCode;
    var subscription = false;
    if (d is GooglePlayProductDetails) {
      subscription = d.productDetails.productType == ProductType.subs;
      final index = d.subscriptionIndex;
      final offers = d.productDetails.subscriptionOfferDetails;
      if (index != null && offers != null && offers[index].pricingPhases.isNotEmpty) {
        // The recurring price, not a trial or intro phase.
        final phase = offers[index].pricingPhases.last;
        displayPrice = phase.formattedPrice;
        price = phase.priceAmountMicros / 1000000.0;
        currency = phase.priceCurrencyCode;
      }
    } else if (d is AppStoreProduct2Details) {
      subscription = d.sk2Product.type == SK2ProductType.autoRenewable;
    }
    return StoreProduct(
      id: d.id,
      title: d.title,
      description: d.description,
      displayPrice: displayPrice,
      price: price,
      currencyCode: currency,
      isSubscription: subscription,
    );
  }
}
