import 'errors.dart';

/// Sandbox takes a `pk_test_` key, production a `pk_live_` key. One API host.
enum Environment {
  production,
  sandbox;

  String get baseUrl => 'https://api.subfay.com';
  String get keyPrefix => this == Environment.sandbox ? 'pk_test_' : 'pk_live_';
}

enum LogLevel { verbose, debug, info, warning, error, none }

/// Options for `Subfay.instance.configure`. Every one has a default.
class ConfigOptions {
  const ConfigOptions({
    this.staleAfter = const Duration(minutes: 5),
    this.logLevel = LogLevel.info,
    this.timeout = const Duration(seconds: 30),
    this.baseUrl,
    this.handlesStoreTransactions = true,
    this.consumableProductIds = const {},
  });

  /// How long cached entitlements are trusted before they are fetched again.
  final Duration staleAfter;
  final LogLevel logLevel;
  final Duration timeout;

  /// Overrides the API host, for staging or a local server.
  final String? baseUrl;

  /// When true (default) the SDK runs App Store and Google Play purchases
  /// itself and completes them only after Subfay's server accepts them. Turn
  /// off only if another library already does; then send each purchase with
  /// `Subfay.instance.validatePurchase`.
  final bool handlesStoreTransactions;

  /// Products consumed after each purchase (coins, credits) so they can be
  /// bought again. Products marked consumable in the dashboard offering are
  /// added automatically.
  final Set<String> consumableProductIds;
}

void validateApiKey(String apiKey, Environment environment) {
  final key = apiKey.trim();
  if (key.isEmpty) {
    throw const InvalidConfigurationException('An API key is required.');
  }
  if (key.startsWith('sk_')) {
    throw const InvalidConfigurationException('Refusing to use a secret key in an app. Pass the publishable pk_ key; '
        'the sk_ key belongs on your server only.');
  }
  if (!key.startsWith('pk_')) {
    final shown = key.length > 8 ? key.substring(0, 8) : key;
    throw InvalidConfigurationException("Unrecognised API key '$shown…'. Expected a publishable key beginning "
        'with pk_live_ or pk_test_.');
  }
  if (!key.startsWith(environment.keyPrefix)) {
    throw InvalidConfigurationException('Key/environment mismatch: environment is ${environment.name} but the '
        'key does not start with ${environment.keyPrefix}.');
  }
}

class SubfayLogger {
  static LogLevel level = LogLevel.info;
  static void Function(LogLevel level, String message) sink =
      (_, message) => print('[Subfay] $message'); // ignore: avoid_print

  static void log(String message, LogLevel at) {
    if (level == LogLevel.none || at.index < level.index) return;
    sink(at, message);
  }
}
