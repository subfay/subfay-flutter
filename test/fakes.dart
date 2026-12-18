import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:subfay/src/client.dart';
import 'package:subfay/src/config.dart';
import 'package:subfay/subfay.dart';

class Recorded {
  Recorded(this.method, this.path, this.query, this.headers, this.body);
  final String method;
  final String path;
  final String query;
  final Map<String, String> headers;
  final Map<String, dynamic>? body;
}

/// A fake Subfay server: routes answer with a status and JSON; every request is recorded.
class FakeServer {
  final _routes = <String, http.Response Function(Recorded)>{};
  final requests = <Recorded>[];
  bool offline = false;

  late final http.Client client = MockClient((request) async {
    if (offline) throw const SocketException('offline');
    final r = Recorded(
      request.method,
      request.url.path,
      request.url.query,
      request.headers,
      request.body.isEmpty ? null : jsonDecode(request.body) as Map<String, dynamic>,
    );
    requests.add(r);
    final handler = _routes['${r.method} ${r.path}'];
    return handler == null ? fail(404, 'No route for ${r.method} ${r.path}') : handler(r);
  });

  void on(String method, String path, http.Response Function(Recorded) handler) => _routes['$method $path'] = handler;

  void data(String method, String path, Object? data, {int status = 200}) =>
      on(method, path, (_) => ok(data, status: status));

  List<Recorded> calls(String method, String path) =>
      requests.where((r) => r.method == method && r.path == path).toList();

  void standard({String customerId = '6f1c1e1a-1111-4b8e-9a51-0e6c3bfa0001', List<Object> entitlements = const []}) {
    on('POST', '/customers/identify', (r) {
      final external = r.body?['externalId'] as String? ?? '';
      return ok({
        'customerId': customerId,
        'externalId': external,
        'token': 'token-$external',
        'isNewCustomer': false,
        'expiresAt': '2099-01-01T00:00:00Z',
      });
    });
    data('GET', '/customers/me/entitlements', entitlements);
  }

  static http.Response ok(Object? data, {int status = 200}) =>
      http.Response(jsonEncode({'success': status < 400, 'data': data}), status,
          headers: {'content-type': 'application/json'});

  static http.Response fail(int status, String error, {String? code, Map<String, String> headers = const {}}) =>
      http.Response(jsonEncode({'success': false, 'error': error, if (code != null) 'errorCode': code}), status,
          headers: {'content-type': 'application/json', ...headers});
}

class FakeStore implements StoreBridge {
  FakeStore({this.platform = 'android'});

  @override
  final String platform;
  List<StoreProduct> productList = [];
  StorePurchaseOutcome outcome = const StorePurchaseCancelled();
  List<StoreTransaction> open = [];
  List<StoreTransaction>? owned;
  final purchases = <(String, String?, bool)>[];
  final finished = <(String, bool)>[];
  void Function(StoreTransaction)? listener;

  @override
  Future<List<StoreProduct>> products(List<String> ids) async => productList.where((p) => ids.contains(p.id)).toList();

  @override
  Future<StorePurchaseOutcome> purchase(String productId, {String? accountToken, bool consumable = false}) async {
    purchases.add((productId, accountToken, consumable));
    return outcome;
  }

  @override
  Future<List<StoreTransaction>> openPurchases() async => open;

  @override
  Future<List<StoreTransaction>> ownedPurchases() async => owned ?? open;

  @override
  Future<void> finish(StoreTransaction transaction, {bool consume = false}) async =>
      finished.add((transaction.key, consume));

  @override
  void setUpdateListener(void Function(StoreTransaction transaction)? listener) => this.listener = listener;

  @override
  void dispose() {}
}

StoreTransaction tx(String product, String token,
        {bool acknowledged = false, bool pending = false, String package = 'com.example.app'}) =>
    StoreTransaction(
      transactionId: '$package|$product|$token',
      productId: product,
      key: token,
      isAcknowledged: acknowledged,
      isPending: pending,
    );

Future<SubfayClient> makeClient(
  FakeServer server, {
  StoreBridge? store,
  bool noStore = false,
  SubfayStorage? storage,
  ConfigOptions options = const ConfigOptions(logLevel: LogLevel.none),
}) async {
  SubfayLogger.level = LogLevel.none;
  final c = SubfayClient(
    apiKey: 'pk_live_test',
    environment: Environment.production,
    options: options,
    storage: storage ?? MemoryStorage(),
    httpClient: server.client,
    store: noStore ? null : (store ?? FakeStore()),
  );
  await c.start();
  return c;
}

/// Lets fire-and-forget work (background validation) finish.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));
