import 'dart:convert';

import 'errors.dart';
import 'paywall.dart';

/// The identified user. [id] is Subfay's customer id, [externalId] your app user id.
class Customer {
  const Customer({required this.id, required this.externalId, this.isNewCustomer = false});

  final String id;
  final String externalId;
  final bool isNewCustomer;

  /// 1.0 name for [externalId].
  @Deprecated('Use externalId.')
  String get externalUserId => externalId;
}

class CustomerProfile {
  const CustomerProfile({
    required this.id,
    required this.externalId,
    this.email,
    this.phone,
    this.displayName,
    this.country,
    this.locale,
    this.firstSeenAt,
    this.lastSeenAt,
    this.isActive,
  });

  final String id;
  final String externalId;
  final String? email;
  final String? phone;
  final String? displayName;
  final String? country;
  final String? locale;
  final DateTime? firstSeenAt;
  final DateTime? lastSeenAt;
  final bool? isActive;
}

/// Fields to change on the customer; null leaves a field as it is.
class CustomerUpdate {
  const CustomerUpdate({this.email, this.phone, this.country, this.locale, this.displayName});

  final String? email;
  final String? phone;
  final String? country;
  final String? locale;
  final String? displayName;

  Map<String, Object> toJson() => {
        if (email != null) 'email': email!,
        if (phone != null) 'phone': phone!,
        if (country != null) 'country': country!,
        if (locale != null) 'locale': locale!,
        if (displayName != null) 'displayName': displayName!,
      };
}

/// An entitlement. [expiresAt] null means it does not expire.
class EntitlementInfo {
  const EntitlementInfo({required this.key, this.isActive = true, this.expiresAt, this.source});

  final String key;
  final bool isActive;
  final DateTime? expiresAt;
  final String? source;

  Map<String, Object?> toJson() => {
        'key': key,
        'isActive': isActive,
        'expiresAt': expiresAt?.toUtc().toIso8601String(),
        'source': source,
      };
}

/// Subfay's verdict on a purchase, after asking Apple or Google.
class ValidatePurchaseResult {
  const ValidatePurchaseResult({
    required this.isValid,
    this.activeEntitlements = const [],
    this.errorMessage,
  });

  final bool isValid;
  final List<EntitlementInfo> activeEntitlements;
  final String? errorMessage;
}

/// What came of `Subfay.instance.purchase`.
sealed class PurchaseResult {
  const PurchaseResult();
}

/// Subfay's server confirmed it; entitlements are already refreshed.
class PurchaseSucceeded extends PurchaseResult {
  const PurchaseSucceeded(this.result);
  final ValidatePurchaseResult result;
}

/// The user closed the store sheet.
class PurchaseCancelled extends PurchaseResult {
  const PurchaseCancelled();
}

/// Waiting for approval (Ask to Buy) or a later payment. It is validated when it completes.
class PurchasePending extends PurchaseResult {
  const PurchasePending();
}

/// The server refused it, e.g. the store does not know the transaction. Nothing was unlocked.
class PurchaseRejected extends PurchaseResult {
  const PurchaseRejected(this.result);
  final ValidatePurchaseResult result;
}

class RestoreItem {
  const RestoreItem({required this.transactionId, required this.productId, this.result, this.error});

  final String transactionId;
  final String productId;
  final ValidatePurchaseResult? result;
  final SubfayException? error;
}

class RestoreResult {
  const RestoreResult({required this.items, required this.entitlements});

  final List<RestoreItem> items;
  final List<String> entitlements;

  int get validCount => items.where((i) => i.result?.isValid == true).length;
}

class ConsumableBalance {
  const ConsumableBalance({required this.productId, required this.balance, this.updatedAt});

  final String productId;
  final int balance;
  final DateTime? updatedAt;
}

class CurrentOffering {
  const CurrentOffering({this.currentPlan, this.plans = const [], this.paywall});

  final CurrentPlanInfo? currentPlan;
  final List<OfferingPlan> plans;
  final PaywallInfo? paywall;

  List<String> get storeProductIds =>
      plans.expand((p) => p.products.map((x) => x.storeProductId)).where((id) => id.isNotEmpty).toSet().toList();
}

class OfferingPlan {
  const OfferingPlan({
    required this.identifier,
    required this.displayName,
    this.planType = '',
    this.grade = 0,
    this.position = 0,
    this.promoBadge,
    this.promoDescription,
    this.originalDisplayPrice,
    this.promoEndDate,
    this.products = const [],
  });

  final String identifier;
  final String displayName;
  final String planType;
  final int grade;
  final int position;
  final String? promoBadge;
  final String? promoDescription;
  final String? originalDisplayPrice;
  final DateTime? promoEndDate;
  final List<OfferingPlanProduct> products;

  String? get storeProductId => products.isEmpty ? null : products.first.storeProductId;
}

class OfferingPlanProduct {
  const OfferingPlanProduct({
    required this.storeProductId,
    this.name = '',
    this.description,
    this.type = 'subscription',
  });

  final String storeProductId;
  final String name;
  final String? description;

  /// "subscription", "consumable" or "non_consumable".
  final String type;

  bool get isConsumable {
    final t = type.toLowerCase();
    return t.contains('consum') && !t.contains('non');
  }
}

class CurrentPlanInfo {
  const CurrentPlanInfo({required this.identifier, this.displayName, this.planType, this.grade = 0});

  final String identifier;
  final String? displayName;
  final String? planType;
  final int grade;
}

class PaywallInfo {
  const PaywallInfo({this.template, this.config});

  final String? template;

  /// The dashboard's paywall JSON, as sent.
  final String? config;

  PaywallConfig? get parsedConfig => PaywallConfig.parse(config);
}

/// A store product with the user's localized price.
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.title,
    required this.description,
    required this.displayPrice,
    required this.price,
    this.currencyCode,
    this.isSubscription = false,
  });

  final String id;
  final String title;
  final String description;

  /// Formatted by the store, e.g. "₺99,99".
  final String displayPrice;
  final double price;
  final String? currencyCode;
  final bool isSubscription;
}

// JSON helpers -------------------------------------------------------------

String? str(Map<String, dynamic> o, String name) {
  final v = o[name];
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

int integer(Map<String, dynamic> o, String name) {
  final v = o[name];
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

bool? boolean(Map<String, dynamic> o, String name) {
  final v = o[name];
  if (v is bool) return v;
  if (v is String) return v == 'true' ? true : (v == 'false' ? false : null);
  return null;
}

DateTime? date(String? raw) => raw == null ? null : DateTime.tryParse(raw);

List<T> mapObjects<T>(Object? value, T? Function(Map<String, dynamic>) f) {
  if (value is! List) return const [];
  final out = <T>[];
  for (final item in value) {
    if (item is Map<String, dynamic>) {
      final v = f(item);
      if (v != null) out.add(v);
    }
  }
  return out;
}

class Parse {
  static EntitlementInfo? entitlement(Map<String, dynamic> o) {
    final key = str(o, 'key');
    if (key == null) return null;
    return EntitlementInfo(
      key: key,
      isActive: boolean(o, 'isActive') ?? true,
      expiresAt: date(str(o, 'expiresAt') ?? str(o, 'activeUntil')),
      source: str(o, 'source'),
    );
  }

  static ValidatePurchaseResult validate(Object? data) {
    if (data is! Map<String, dynamic>) {
      return const ValidatePurchaseResult(isValid: false, errorMessage: 'Empty response.');
    }
    return ValidatePurchaseResult(
      isValid: boolean(data, 'isValid') ?? false,
      activeEntitlements: mapObjects(data['activeEntitlements'], entitlement),
      errorMessage: str(data, 'errorMessage'),
    );
  }

  static CustomerProfile profile(Map<String, dynamic> o) => CustomerProfile(
        id: str(o, 'id') ?? '',
        externalId: str(o, 'externalId') ?? '',
        email: str(o, 'email'),
        phone: str(o, 'phone'),
        displayName: str(o, 'displayName'),
        country: str(o, 'country'),
        locale: str(o, 'locale'),
        firstSeenAt: date(str(o, 'firstSeenAt')),
        lastSeenAt: date(str(o, 'lastSeenAt')),
        isActive: boolean(o, 'isActive'),
      );

  static ConsumableBalance? balance(Map<String, dynamic> o) {
    final id = str(o, 'productId');
    if (id == null) return null;
    return ConsumableBalance(productId: id, balance: integer(o, 'balance'), updatedAt: date(str(o, 'updatedAt')));
  }

  static CurrentOffering offering(Map<String, dynamic> o) {
    CurrentPlanInfo? current;
    final c = o['currentPlan'];
    if (c is Map<String, dynamic> && str(c, 'identifier') != null) {
      current = CurrentPlanInfo(
        identifier: str(c, 'identifier')!,
        displayName: str(c, 'displayName'),
        planType: str(c, 'planType'),
        grade: integer(c, 'grade'),
      );
    }
    final plans = mapObjects(o['plans'], (p) {
      final identifier = str(p, 'identifier');
      if (identifier == null) return null;
      return OfferingPlan(
        identifier: identifier,
        displayName: str(p, 'displayName') ?? identifier,
        planType: str(p, 'planType') ?? '',
        grade: integer(p, 'grade'),
        position: integer(p, 'position'),
        promoBadge: str(p, 'promoBadge'),
        promoDescription: str(p, 'promoDescription'),
        originalDisplayPrice: str(p, 'originalDisplayPrice'),
        promoEndDate: date(str(p, 'promoEndDate')),
        products: mapObjects(p['products'], (pr) {
          final id = str(pr, 'storeProductId');
          if (id == null) return null;
          return OfferingPlanProduct(
            storeProductId: id,
            name: str(pr, 'name') ?? '',
            description: str(pr, 'description'),
            type: str(pr, 'type') ?? 'subscription',
          );
        }),
      );
    });
    PaywallInfo? paywall;
    final w = o['paywall'];
    if (w is Map<String, dynamic>) {
      final raw = w['config'];
      paywall = PaywallInfo(
        template: str(w, 'template'),
        config: raw is String ? raw : (raw is Map ? jsonEncode(raw) : null),
      );
    }
    return CurrentOffering(currentPlan: current, plans: plans, paywall: paywall);
  }
}
