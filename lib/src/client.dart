import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'config.dart';
import 'errors.dart';
import 'models.dart';
import 'storage.dart';
import 'store.dart';
import 'version.dart';

const _sessionKey = 'subfay_session_v2';
const _deviceIdKey = 'subfay_device_id';
const _legacyKeys = ['subfay_customer', 'subfay_entitlements', 'subfay_last_sync'];

final _uuidPattern = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

bool isUuid(String value) => _uuidPattern.hasMatch(value);

String newUuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// All of the SDK's work. `Subfay.instance` is a thin wrapper around it.
class SubfayClient {
  SubfayClient({
    required String apiKey,
    required this.environment,
    required this.options,
    required this.storage,
    required http.Client httpClient,
    required this.store,
  }) : api = ApiClient(
          apiKey: apiKey.trim(),
          baseUrl: options.baseUrl ?? environment.baseUrl,
          httpClient: httpClient,
          timeout: options.timeout,
        ) {
    _consumables.addAll(options.consumableProductIds);
  }

  final Environment environment;
  final ConfigOptions options;
  final SubfayStorage storage;
  final StoreBridge? store;
  final ApiClient api;

  final _entitlements = StreamController<List<String>>.broadcast();
  Customer? _identity;
  DateTime? _tokenExpiresAt;
  CustomerProfile? _profile;
  List<EntitlementInfo> _details = const [];
  DateTime _syncedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _stale = false;
  final _purchasing = <String>{};
  final _consumables = <String>{};
  (String, Future<Customer>)? _authTask;
  bool _disposed = false;

  Customer? get currentCustomer => _identity;
  bool get isStale => _stale;
  List<String> get cachedEntitlements => _details.map((e) => e.key).toList();
  Stream<List<String>> get entitlementsStream => _entitlements.stream;

  Future<void> start() async {
    api.deviceId = await _loadOrCreateDeviceId();
    await _restoreSession();
    SubfayLogger.log('SDK $sdkVersion configured for ${environment.name}', LogLevel.info);
    store?.setUpdateListener((t) => handleBackground(t));
  }

  void dispose() {
    _disposed = true;
    store?.setUpdateListener(null);
    store?.dispose();
    _entitlements.close();
  }

  /// What goes into a purchase so Subfay can match store notifications to the
  /// customer. App Store: your user id if it is a UUID, else Subfay's customer
  /// id. Google Play: your user id when it fits (64 characters, no '@'), else
  /// the customer id. The server matches either.
  String? get accountToken {
    final c = _identity;
    if (c == null) return null;
    if (store?.platform == 'ios') {
      if (isUuid(c.externalId)) return c.externalId;
      return isUuid(c.id) ? c.id : null;
    }
    return c.externalId.length <= 64 && !c.externalId.contains('@') ? c.externalId : c.id;
  }

  // Customer -----------------------------------------------------------------

  Future<Customer> identify(String appUserId) async {
    final id = appUserId.trim();
    if (id.isEmpty) throw const ValidationException('A user id is required.');
    SubfayLogger.log('Identifying user $id', LogLevel.debug);

    final sameUser = _identity?.externalId == id;
    final customer = await _authenticate(id);
    if (!sameUser) {
      // Another user's entitlements must not leak into this one.
      _details = const [];
      _syncedAt = DateTime.fromMillisecondsSinceEpoch(0);
      _profile = null;
      _emit();
    }
    await syncEntitlements();

    // Purchases made while nobody was identified, or whose validation failed.
    final s = store;
    if (s != null) {
      unawaited(() async {
        List<StoreTransaction> open;
        try {
          open = await s.openPurchases();
        } catch (_) {
          open = const [];
        }
        for (final t in open) {
          if (!t.isAcknowledged && !t.isPending) await handleBackground(t);
        }
      }());
    }
    return customer;
  }

  Future<void> logout() async {
    _identity = null;
    _tokenExpiresAt = null;
    _profile = null;
    _details = const [];
    _syncedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _stale = false;
    api.token = null;
    await storage.remove(_sessionKey);
    _emit();
    SubfayLogger.log('User logged out', LogLevel.info);
  }

  Future<CustomerProfile> customerProfile({bool refresh = false}) async {
    _requireIdentity();
    if (!refresh && _profile != null) return _profile!;
    final o = await _customerCall(() => api.obj('GET', '/customers/me', customer: true));
    if (o == null) throw const ServerException(200, 'Empty profile.');
    return _profile = Parse.profile(o);
  }

  Future<CustomerProfile> updateCustomer(CustomerUpdate update) async {
    _requireIdentity();
    final o = await _customerCall(() => api.obj('PATCH', '/customers/me', body: update.toJson(), customer: true));
    if (o == null) throw const ServerException(200, 'Empty profile.');
    return _profile = Parse.profile(o);
  }

  // Entitlements -------------------------------------------------------------

  Future<List<String>> entitlementKeys() async {
    await refreshIfStale();
    return cachedEntitlements;
  }

  Future<List<EntitlementInfo>> entitlementDetails() async {
    await refreshIfStale();
    return List.unmodifiable(_details);
  }

  Future<List<String>> syncEntitlements() async {
    _requireIdentity();
    try {
      final list = await _customerCall(() => api.array('GET', '/customers/me/entitlements', customer: true));
      final items = mapObjects(list, Parse.entitlement);
      final active = keepFurthestExpiry(items.where((e) => e.isActive && e.key.isNotEmpty).toList());
      _details = active;
      _syncedAt = DateTime.now();
      _stale = false;
      _emit();
      await _persist();
      return cachedEntitlements;
    } on SubfayException catch (e) {
      if (!e.isTransient) rethrow;
      SubfayLogger.log('Entitlement refresh failed, keeping cache: ${e.message}', LogLevel.warning);
      _stale = true;
      return cachedEntitlements;
    }
  }

  Future<void> refreshIfStale() async {
    if (_identity == null) return;
    if (DateTime.now().difference(_syncedAt) < options.staleAfter) return;
    try {
      await syncEntitlements();
    } on SubfayException {
      // Keep the cache; the caller gets what is known.
    }
  }

  // Purchases ----------------------------------------------------------------

  Future<PurchaseResult> purchase(String productId, {bool? consumable}) async {
    final id = productId.trim();
    final s = store;
    if (s == null) {
      throw const InvalidConfigurationException(
          'Purchases are off (handlesStoreTransactions is false). Validate with validatePurchase.');
    }
    final customer = _identity;
    if (customer == null) throw const NotIdentifiedException();
    if (consumable == true) _consumables.add(id);
    if (!_purchasing.add(id)) throw const PurchaseInProgressException();
    try {
      SubfayLogger.log('Purchasing $id', LogLevel.debug);
      final outcome = await s.purchase(id, accountToken: accountToken, consumable: _consumables.contains(id));
      final StoreTransaction transaction;
      switch (outcome) {
        case StorePurchaseCancelled():
          return const PurchaseCancelled();
        case StorePurchasePending():
          return const PurchasePending();
        case StorePurchaseSuccess(transaction: final t):
          transaction = t;
        case StorePurchaseAlreadyOwned():
          final owned = (await s.openPurchases()).where((t) => t.productId == id && !t.isPending);
          if (owned.isEmpty) {
            throw const StoreException(
                'The store says this product is already owned, but no purchase was found. Try Restore.');
          }
          transaction = owned.first;
      }
      final verdict = await _validate(s.platform, transaction.transactionId, customer.externalId);
      if (!verdict.isValid) {
        SubfayLogger.log('Server rejected ${transaction.productId}: ${verdict.errorMessage}', LogLevel.warning);
        return PurchaseRejected(verdict);
      }
      await _finish(s, transaction);
      await _syncAfterPurchase();
      return PurchaseSucceeded(verdict);
    } finally {
      _purchasing.remove(id);
    }
  }

  Future<RestoreResult> restore() async {
    final s = store;
    if (s == null) {
      throw const InvalidConfigurationException('Purchases are off; restore needs the store.');
    }
    final customer = _identity;
    if (customer == null) throw const NotIdentifiedException();
    final items = <RestoreItem>[];
    final seen = <String>{};
    for (final t in await s.ownedPurchases()) {
      if (t.isPending || !seen.add(t.key)) continue;
      try {
        final verdict = await _validate(s.platform, t.transactionId, customer.externalId);
        if (verdict.isValid) await _finish(s, t);
        items.add(RestoreItem(transactionId: t.transactionId, productId: t.productId, result: verdict));
      } on SubfayException catch (e) {
        if (e is AuthenticationException) rethrow;
        items.add(RestoreItem(transactionId: t.transactionId, productId: t.productId, error: e));
      }
    }
    await _syncAfterPurchase();
    return RestoreResult(items: items, entitlements: cachedEntitlements);
  }

  /// For apps that run purchases themselves (handlesStoreTransactions false).
  Future<ValidatePurchaseResult> validateExternal(String transactionId, {required String platform}) async {
    final customer = _identity;
    if (customer == null) throw const NotIdentifiedException();
    final verdict = await _validate(platform, transactionId, customer.externalId);
    if (verdict.isValid) await _syncAfterPurchase();
    return verdict;
  }

  /// A purchase that arrived outside [purchase]: validate, then finish. Left
  /// open when nobody is identified or the server cannot be reached; it is
  /// tried again after the next identify.
  Future<void> handleBackground(StoreTransaction t) async {
    final customer = _identity;
    final s = store;
    if (customer == null || s == null || _disposed) return;
    if (t.isPending || _purchasing.contains(t.productId)) return;
    try {
      final verdict = await _validate(s.platform, t.transactionId, customer.externalId);
      if (verdict.isValid) {
        await _finish(s, t);
        await _syncAfterPurchase();
      }
    } catch (e) {
      SubfayLogger.log('Could not validate ${t.productId} yet: $e', LogLevel.warning);
    }
  }

  Future<void> _finish(StoreBridge s, StoreTransaction t) async {
    final consume = _consumables.contains(t.productId);
    if (t.isAcknowledged && !consume) return;
    try {
      await s.finish(t, consume: consume);
    } catch (e) {
      // On Google Play the server acknowledges too; an App Store transaction
      // left open is offered again and validated again.
      SubfayLogger.log('Could not finish ${t.productId}: $e', LogLevel.warning);
    }
  }

  Future<ValidatePurchaseResult> _validate(String platform, String transactionId, String appUserId) async {
    final data = await api.send('POST', '/iap/validate',
        body: {'platform': platform, 'transactionId': transactionId, 'appUserId': appUserId}, customer: false);
    return Parse.validate(data);
  }

  Future<void> _syncAfterPurchase() async {
    if (_identity == null) return;
    try {
      await syncEntitlements();
    } on SubfayException {
      _stale = true;
    }
  }

  // Offerings ----------------------------------------------------------------

  Future<CurrentOffering?> currentOffering() async {
    var path = '/offerings/current';
    final id = _identity?.id;
    if (id != null && isUuid(id)) path += '?customerId=$id';
    CurrentOffering? offering;
    try {
      final o = await api.obj('GET', path, customer: false);
      offering = o == null ? null : Parse.offering(o);
    } on NotFoundException {
      offering = null;
    }
    for (final plan in offering?.plans ?? const <OfferingPlan>[]) {
      for (final p in plan.products) {
        if (p.isConsumable) _consumables.add(p.storeProductId);
      }
    }
    return offering;
  }

  Future<Map<String, StoreProduct>> storeProducts(List<String> ids) async {
    final s = store;
    if (s == null || ids.isEmpty) return const {};
    final products = await s.products(ids);
    return {for (final p in products) p.id: p};
  }

  // Balances -----------------------------------------------------------------

  Future<List<ConsumableBalance>> balances() async {
    _requireIdentity();
    final list = await _customerCall(() => api.array('GET', '/customers/me/balances', customer: true));
    return mapObjects(list, Parse.balance);
  }

  Future<int> balance(String productId) async {
    _requireIdentity();
    final path = '/customers/me/balances/${Uri.encodeComponent(productId)}';
    final o = await _customerCall(() => api.obj('GET', path, customer: true));
    return o == null ? 0 : integer(o, 'balance');
  }

  Future<int> consume(String productId, int amount, String idempotencyKey, {String? reason}) async {
    _requireIdentity();
    if (productId.trim().isEmpty) throw const ValidationException('A product id is required.');
    if (amount <= 0) throw const ValidationException('Amount must be positive.');
    if (idempotencyKey.trim().isEmpty) throw const ValidationException('An idempotency key is required.');
    final path = '/customers/me/balances/${Uri.encodeComponent(productId)}/consume';
    final body = {'amount': amount, 'idempotencyKey': idempotencyKey, if (reason != null) 'reason': reason};
    final o = await _customerCall(() => api.obj('POST', path, body: body, customer: true));
    return o == null ? 0 : integer(o, 'newBalance');
  }

  // Internals ----------------------------------------------------------------

  Future<Customer> _authenticate(String externalId) {
    // Calls arriving together for the same user share one identify request.
    final running = _authTask;
    if (running != null && running.$1 == externalId) return running.$2;
    final task = () async {
      final body = <String, Object>{'externalId': externalId};
      final device = api.deviceId;
      if (device != null) body['deviceId'] = device;
      final o = await api.obj('POST', '/customers/identify', body: body, customer: false);
      final token = o == null ? null : str(o, 'token');
      if (o == null || token == null) {
        throw const ServerException(200, 'The identify response had no token.');
      }
      final warning = str(o, 'deviceWarning');
      if (warning != null) SubfayLogger.log('Device warning: $warning', LogLevel.warning);
      final customer = Customer(
        id: str(o, 'customerId') ?? '',
        externalId: str(o, 'externalId') ?? externalId,
        isNewCustomer: boolean(o, 'isNewCustomer') ?? false,
      );
      api.token = token;
      _identity = customer;
      _tokenExpiresAt = date(str(o, 'expiresAt'));
      await _persist();
      return customer;
    }();
    _authTask = (externalId, task);
    task.whenComplete(() {
      if (identical(_authTask?.$2, task)) _authTask = null;
    }).ignore();
    return task;
  }

  /// Runs a call that needs the customer token. The token lasts 24 hours;
  /// when it has run out, or the server rejects it, the same user is
  /// identified again and the call retried once.
  Future<T> _customerCall<T>(Future<T> Function() call) async {
    final externalId = _identity?.externalId;
    final expiry = _tokenExpiresAt;
    final expired = expiry != null && !expiry.isAfter(DateTime.now().add(const Duration(minutes: 1)));
    if (externalId != null && (expired || (api.token ?? '').isEmpty)) await _authenticate(externalId);
    try {
      return await call();
    } on AuthenticationException {
      if (externalId == null) rethrow;
      SubfayLogger.log('Customer token rejected; identifying again', LogLevel.debug);
      await _authenticate(externalId);
      return await call();
    }
  }

  void _requireIdentity() {
    if (_identity == null) throw const NotIdentifiedException();
  }

  void _emit() {
    if (!_entitlements.isClosed) _entitlements.add(cachedEntitlements);
  }

  Future<String> _loadOrCreateDeviceId() async {
    // The server binds the customer token to a device; without a stable id
    // every reinstall-free restart would look like a new device.
    final saved = await storage.getString(_deviceIdKey);
    if (saved != null && saved.isNotEmpty) return saved;
    final id = newUuid();
    await storage.setString(_deviceIdKey, id);
    return id;
  }

  Future<void> _restoreSession() async {
    // 1.0 kept a customer invented on the device; it never matched the server.
    for (final k in _legacyKeys) {
      await storage.remove(k);
    }
    final raw = await storage.getString(_sessionKey);
    if (raw == null) return;
    try {
      final o = jsonDecode(raw) as Map<String, dynamic>;
      final token = o['token'] as String;
      final c = o['identity'] as Map<String, dynamic>;
      api.token = token;
      _identity = Customer(id: c['id'] as String, externalId: c['externalId'] as String);
      _tokenExpiresAt = date(o['tokenExpiresAt'] as String?);
      _details = mapObjects(o['entitlements'], Parse.entitlement);
      _syncedAt = DateTime.fromMillisecondsSinceEpoch((o['syncedAt'] as num?)?.toInt() ?? 0);
      _stale = true;
      _emit();
    } catch (_) {
      await storage.remove(_sessionKey);
    }
  }

  Future<void> _persist() async {
    final customer = _identity;
    final token = api.token;
    if (customer == null || token == null) return;
    await storage.setString(
        _sessionKey,
        jsonEncode({
          'token': token,
          'tokenExpiresAt': _tokenExpiresAt?.toUtc().toIso8601String(),
          'identity': {'id': customer.id, 'externalId': customer.externalId},
          'entitlements': _details.map((e) => e.toJson()).toList(),
          'syncedAt': _syncedAt.millisecondsSinceEpoch,
        }));
  }
}

/// A renewal that overlaps the term it replaces arrives as two grants of one
/// key; keep the one that lasts longest (null expiry = lifetime).
List<EntitlementInfo> keepFurthestExpiry(List<EntitlementInfo> items) {
  final best = <String, EntitlementInfo>{};
  for (final item in items) {
    final current = best[item.key];
    if (current == null) {
      best[item.key] = item;
      continue;
    }
    final currentExpiry = current.expiresAt;
    if (currentExpiry == null) continue;
    if (item.expiresAt == null || item.expiresAt!.isAfter(currentExpiry)) best[item.key] = item;
  }
  return best.values.toList();
}
