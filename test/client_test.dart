import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:subfay/src/client.dart';
import 'package:subfay/src/config.dart';
import 'package:subfay/subfay.dart';

import 'fakes.dart';

const customerId = '6f1c1e1a-1111-4b8e-9a51-0e6c3bfa0001';

Map<String, Object?> ent(String key, {bool active = true, String? expiresAt}) =>
    {'key': key, 'isActive': active, 'expiresAt': expiresAt};

void main() {
  test('refuses secret and mismatched keys', () {
    expect(() => validateApiKey('sk_live_x', Environment.production), throwsA(isA<InvalidConfigurationException>()));
    expect(() => validateApiKey('pk_test_x', Environment.production), throwsA(isA<InvalidConfigurationException>()));
    expect(() => validateApiKey('pk_live_x', Environment.sandbox), throwsA(isA<InvalidConfigurationException>()));
    expect(() => validateApiKey('', Environment.production), throwsA(isA<InvalidConfigurationException>()));
    validateApiKey('pk_test_x', Environment.sandbox);
    validateApiKey(' pk_live_x ', Environment.production);
  });

  test('identify uses the server and the customer route', () async {
    final server = FakeServer()..standard(entitlements: [ent('premium')]);
    final c = await makeClient(server);
    final customer = await c.identify('user_1');
    expect(customer.id, customerId);
    expect(customer.externalId, 'user_1');

    final identify = server.calls('POST', '/customers/identify').single;
    expect(identify.body!['externalId'], 'user_1');
    expect(identify.body!['deviceId'], isNotEmpty);
    expect(identify.headers['X-API-Key'], 'pk_live_test');
    expect(identify.headers['X-Device-Id'], identify.body!['deviceId']);
    expect(identify.headers['Authorization'], isNull);

    final e = server.calls('GET', '/customers/me/entitlements').single;
    expect(e.headers['Authorization'], 'Bearer token-user_1');
    expect(e.headers['User-Agent'], startsWith('Subfay-Flutter/2.'));
    expect(await c.entitlementKeys(), ['premium']);
    expect(server.calls('GET', '/entitlements/user_1'), isEmpty);
  });

  test('inactive entitlements are dropped and duplicates keep the furthest expiry', () async {
    final server = FakeServer()
      ..standard(entitlements: [
        ent('pro', expiresAt: '2030-01-01T00:00:00Z'),
        ent('pro', expiresAt: '2031-01-01T00:00:00Z'),
        ent('old', active: false),
        ent('lifetime'),
      ]);
    final c = await makeClient(server);
    await c.identify('u');
    final details = await c.entitlementDetails();
    expect(details.map((e) => e.key), ['pro', 'lifetime']);
    expect(details.first.expiresAt, DateTime.utc(2031));
  });

  test('a rejected token identifies again and retries once', () async {
    final server = FakeServer()..standard();
    var calls = 0;
    server.on('GET', '/customers/me/entitlements', (_) {
      calls++;
      return calls == 2 ? FakeServer.fail(401, 'expired') : FakeServer.ok([ent('pro')]);
    });
    final c = await makeClient(server);
    await c.identify('u');
    expect(await c.syncEntitlements(), ['pro']);
    expect(server.calls('POST', '/customers/identify').length, 2);
    expect(calls, 3);
  });

  test('offline keeps the cache, and the session survives a restart', () async {
    final storage = MemoryStorage();
    final server = FakeServer()..standard(entitlements: [ent('pro')]);
    final c = await makeClient(server, storage: storage);
    await c.identify('u');

    server.offline = true;
    expect(await c.syncEntitlements(), ['pro']);
    expect(c.isStale, isTrue);

    final again = await makeClient(server, storage: storage);
    expect(again.currentCustomer!.externalId, 'u');
    expect(again.cachedEntitlements, ['pro']);
    expect(again.api.deviceId, c.api.deviceId);
  });

  test('switching user clears the old entitlements; logout clears the session', () async {
    final server = FakeServer()..standard();
    server.on('GET', '/customers/me/entitlements',
        (r) => FakeServer.ok(r.headers['Authorization'] == 'Bearer token-a' ? [ent('pro')] : []));
    final storage = MemoryStorage();
    final c = await makeClient(server, storage: storage);
    final seen = <List<String>>[];
    c.entitlementsStream.listen(seen.add);
    await c.identify('a');
    expect(c.cachedEntitlements, ['pro']);
    await c.identify('b');
    expect(c.cachedEntitlements, isEmpty);
    await c.logout();
    expect(c.currentCustomer, isNull);
    expect(await storage.getString('subfay_session_v2'), isNull);
    await settle();
    expect(seen.last, isEmpty);
  });

  test('purchase validates with the server, then acknowledges', () async {
    final server = FakeServer()..standard();
    server.on(
        'POST',
        '/iap/validate',
        (_) => FakeServer.ok({
              'isValid': true,
              'activeEntitlements': [ent('pro')]
            }));
    final store = FakeStore()..outcome = StorePurchaseSuccess(tx('pro_monthly', 'tok1'));
    final c = await makeClient(server, store: store);
    await c.identify('user_1');
    server.data('GET', '/customers/me/entitlements', [ent('pro')]);

    final result = await c.purchase('pro_monthly');
    expect(result, isA<PurchaseSucceeded>());
    expect(store.purchases.single.$2, 'user_1');
    final v = server.calls('POST', '/iap/validate').single.body!;
    expect(v, {'platform': 'android', 'transactionId': 'com.example.app|pro_monthly|tok1', 'appUserId': 'user_1'});
    expect(store.finished, [('tok1', false)]);
    expect(c.cachedEntitlements, ['pro']);
  });

  test('a consumable is consumed', () async {
    final server = FakeServer()..standard();
    server.data('POST', '/iap/validate', {'isValid': true});
    final store = FakeStore()..outcome = StorePurchaseSuccess(tx('coins', 't'));
    final c = await makeClient(server, store: store);
    await c.identify('u');
    await c.purchase('coins', consumable: true);
    expect(store.finished, [('t', true)]);
  });

  test('a rejected purchase, or the server being down, leaves it unfinished', () async {
    final server = FakeServer()..standard();
    server.data('POST', '/iap/validate', {'isValid': false, 'errorMessage': 'Unknown token'});
    final store = FakeStore()..outcome = StorePurchaseSuccess(tx('pro', 't'));
    final c = await makeClient(server, store: store);
    await c.identify('u');
    final r = await c.purchase('pro');
    expect(r, isA<PurchaseRejected>());
    expect((r as PurchaseRejected).result.errorMessage, 'Unknown token');
    expect(store.finished, isEmpty);

    server.on('POST', '/iap/validate', (_) => FakeServer.fail(503, 'down'));
    await expectLater(c.purchase('pro'), throwsA(isA<ServerException>()));
    expect(store.finished, isEmpty);
  });

  test('cancelled and pending purchases are not validated', () async {
    final server = FakeServer()..standard();
    final store = FakeStore();
    final c = await makeClient(server, store: store);
    await c.identify('u');
    expect(await c.purchase('pro'), isA<PurchaseCancelled>());
    store.outcome = const StorePurchasePending();
    expect(await c.purchase('pro'), isA<PurchasePending>());
    expect(server.calls('POST', '/iap/validate'), isEmpty);
  });

  test('already owned validates the owned purchase', () async {
    final server = FakeServer()..standard();
    server.data('POST', '/iap/validate', {'isValid': true});
    final store = FakeStore()
      ..outcome = const StorePurchaseAlreadyOwned()
      ..open = [tx('pro', 'old')];
    final c = await makeClient(server, store: store);
    await c.identify('u');
    await settle();
    store.finished.clear();
    server.requests.clear();
    expect(await c.purchase('pro'), isA<PurchaseSucceeded>());
    expect(server.calls('POST', '/iap/validate').single.body!['transactionId'], 'com.example.app|pro|old');
    expect(store.finished, [('old', false)]);
  });

  test('account token: Google Play takes the app user id unless it is long or an email', () async {
    final server = FakeServer()..standard();
    final store = FakeStore();
    final c = await makeClient(server, store: store);
    await c.identify('user_1');
    expect(c.accountToken, 'user_1');
    await c.identify('someone@example.com');
    expect(c.accountToken, customerId);
    await c.identify('x' * 65);
    expect(c.accountToken, customerId);
  });

  test('account token: the App Store needs a UUID', () async {
    final server = FakeServer()..standard();
    final c = await makeClient(server, store: FakeStore(platform: 'ios'));
    await c.identify('user_1');
    expect(c.accountToken, customerId);
    await c.identify('A1B2C3D4-0000-4000-8000-000000000001');
    expect(c.accountToken, 'A1B2C3D4-0000-4000-8000-000000000001');
  });

  test('iOS purchases are sent with platform ios and the transaction id', () async {
    final server = FakeServer()..standard();
    server.data('POST', '/iap/validate', {'isValid': true});
    final store = FakeStore(platform: 'ios')
      ..outcome = const StorePurchaseSuccess(
          StoreTransaction(transactionId: '2000000123', productId: 'pro', key: '2000000123'));
    final c = await makeClient(server, store: store);
    await c.identify('u');
    await c.purchase('pro');
    final v = server.calls('POST', '/iap/validate').single.body!;
    expect(v['platform'], 'ios');
    expect(v['transactionId'], '2000000123');
    expect(store.finished, [('2000000123', false)]);
  });

  test('restore validates each purchase once', () async {
    final server = FakeServer()..standard();
    server.on('POST', '/iap/validate', (r) {
      final good = (r.body!['transactionId'] as String).endsWith('good');
      return FakeServer.ok({'isValid': good, 'errorMessage': good ? null : 'Refunded'});
    });
    final store = FakeStore()
      ..owned = [tx('pro', 'good'), tx('pro', 'good'), tx('old', 'bad'), tx('p', 'wait', pending: true)];
    final c = await makeClient(server, store: store);
    await c.identify('u');
    final r = await c.restore();
    expect(r.items.length, 2);
    expect(r.validCount, 1);
    expect(store.finished, [('good', false)]);
  });

  test('a purchase made while signed out is validated after identify', () async {
    final server = FakeServer()..standard();
    server.data('POST', '/iap/validate', {'isValid': true});
    final store = FakeStore()..open = [tx('pro', 'early'), tx('pro', 'done', acknowledged: true)];
    final c = await makeClient(server, store: store);
    store.listener!(tx('pro', 'ignored'));
    await settle();
    expect(server.calls('POST', '/iap/validate'), isEmpty);

    await c.identify('u');
    await settle();
    expect(server.calls('POST', '/iap/validate').map((r) => r.body!['transactionId']), ['com.example.app|pro|early']);
    expect(store.finished, [('early', false)]);

    store.listener!(tx('pro', 'renewal'));
    await settle();
    expect(store.finished.last, ('renewal', false));
  });

  test('offering sends the customer id and marks consumables', () async {
    final server = FakeServer()..standard();
    server.data('GET', '/offerings/current', {
      'currentPlan': {'identifier': 'basic', 'grade': 1},
      'plans': [
        {
          'identifier': 'coins',
          'displayName': 'Coins',
          'products': [
            {'storeProductId': 'coins_100', 'type': 'consumable'}
          ]
        },
        {
          'identifier': 'pro',
          'grade': 2,
          'products': [
            {'storeProductId': 'pro_monthly', 'type': 'subscription'}
          ]
        }
      ],
      'paywall': {'template': 'comparison', 'config': '{"version":1}'}
    });
    server.data('POST', '/iap/validate', {'isValid': true});
    final store = FakeStore()..outcome = StorePurchaseSuccess(tx('coins_100', 't'));
    final c = await makeClient(server, store: store);
    await c.identify('u');
    final o = await c.currentOffering();
    expect(server.calls('GET', '/offerings/current').single.query, 'customerId=$customerId');
    expect(o!.plans.map((p) => p.identifier), ['coins', 'pro']);
    expect(o.currentPlan!.identifier, 'basic');
    expect(o.paywall!.parsedConfig, isNotNull);
    expect(o.storeProductIds, ['coins_100', 'pro_monthly']);
    await c.purchase('coins_100');
    expect(store.purchases.single.$3, isTrue);
    expect(store.finished, [('t', true)]);
  });

  test('no current offering is null', () async {
    final server = FakeServer()..standard();
    server.on('GET', '/offerings/current', (_) => FakeServer.fail(404, 'none'));
    final c = await makeClient(server);
    expect(await c.currentOffering(), isNull);
  });

  test('balances and error mapping', () async {
    final server = FakeServer()..standard();
    server.data('GET', '/customers/me/balances', [
      {'productId': 'coins', 'balance': 40}
    ]);
    server.data('GET', '/customers/me/balances/coins', {'productId': 'coins', 'balance': 40});
    server.data('POST', '/customers/me/balances/coins/consume', {'newBalance': 30});
    final c = await makeClient(server);
    await c.identify('u');
    expect((await c.balances()).single.balance, 40);
    expect(await c.balance('coins'), 40);
    expect(await c.consume('coins', 10, 'level-1', reason: 'unlock'), 30);
    final body = server.calls('POST', '/customers/me/balances/coins/consume').single.body!;
    expect(body, {'amount': 10, 'idempotencyKey': 'level-1', 'reason': 'unlock'});

    server.on('POST', '/customers/me/balances/coins/consume',
        (_) => FakeServer.fail(400, 'Not enough', code: 'INSUFFICIENT_BALANCE'));
    await expectLater(c.consume('coins', 999, 'k'), throwsA(isA<InsufficientBalanceException>()));
    server.on('POST', '/customers/me/balances/coins/consume', (_) => FakeServer.fail(409, 'reused'));
    await expectLater(c.consume('coins', 1, 'k'), throwsA(isA<ConflictException>()));
    server.on('POST', '/customers/me/balances/coins/consume',
        (_) => FakeServer.fail(429, 'slow down', headers: {'retry-after': '7'}));
    await expectLater(
        c.consume('coins', 1, 'k'), throwsA(isA<RateLimitedException>().having((e) => e.retryAfterSeconds, 's', 7)));
    server.on('POST', '/customers/me/balances/coins/consume', (_) => FakeServer.fail(403, 'device'));
    await expectLater(c.consume('coins', 1, 'k'), throwsA(isA<ForbiddenException>()));
    await expectLater(c.consume('coins', 0, 'k'), throwsA(isA<ValidationException>()));
  });

  test('calls before identify', () async {
    final server = FakeServer()..standard();
    final c = await makeClient(server);
    await expectLater(c.syncEntitlements(), throwsA(isA<NotIdentifiedException>()));
    await expectLater(c.purchase('pro'), throwsA(isA<NotIdentifiedException>()));
    expect(await c.entitlementKeys(), isEmpty);
    final off = await makeClient(server, noStore: true);
    await off.identify('u');
    await expectLater(off.purchase('pro'), throwsA(isA<InvalidConfigurationException>()));
  });

  test('a second purchase of the same product while one runs is refused', () async {
    final server = FakeServer()..standard();
    final store = _SlowStore();
    final c = await makeClient(server, store: store);
    await c.identify('u');
    final first = c.purchase('pro');
    await expectLater(c.purchase('pro'), throwsA(isA<PurchaseInProgressException>()));
    store.release();
    expect(await first, isA<PurchaseCancelled>());
  });

  test('the 1.0 local session is dropped', () async {
    final storage = MemoryStorage();
    await storage.setString('subfay_customer', '{"id":"local"}');
    final server = FakeServer()..standard();
    final c = await makeClient(server, storage: storage);
    expect(c.currentCustomer, isNull);
    expect(await storage.getString('subfay_customer'), isNull);
  });

  test('uuid helpers', () {
    expect(isUuid(newUuid()), isTrue);
    expect(isUuid('user_1'), isFalse);
  });
}

class _SlowStore extends FakeStore {
  final _gate = Completer<StorePurchaseOutcome>();

  void release() => _gate.complete(const StorePurchaseCancelled());

  @override
  Future<StorePurchaseOutcome> purchase(String productId, {String? accountToken, bool consumable = false}) =>
      _gate.future;
}
