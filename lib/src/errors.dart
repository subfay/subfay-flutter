/// Every error the SDK throws. Switch on the subtype, or read [message].
sealed class SubfayException implements Exception {
  const SubfayException(this.message);

  final String message;

  /// A network failure, a timeout, a 5xx or a 429: trying again later may work.
  bool get isTransient =>
      this is NetworkException || this is TimeoutException || this is ServerException || this is RateLimitedException;

  @override
  String toString() => '$runtimeType: $message';
}

/// No connection, DNS failure or a dropped response.
class NetworkException extends SubfayException {
  const NetworkException(super.message);
}

/// The request took longer than [ConfigOptions.timeout].
class TimeoutException extends SubfayException {
  const TimeoutException() : super('The request timed out.');
}

/// The API key or the customer token was rejected (401).
class AuthenticationException extends SubfayException {
  const AuthenticationException(super.message);
}

/// The key is missing, malformed, a secret key, or for the other environment.
class InvalidConfigurationException extends SubfayException {
  const InvalidConfigurationException(super.message);
}

/// A 5xx, or an answer the SDK could not read.
class ServerException extends SubfayException {
  const ServerException(this.statusCode, String message) : super(message);
  final int statusCode;
}

/// The request was refused (403), e.g. a device the customer is not allowed on.
class ForbiddenException extends SubfayException {
  const ForbiddenException(super.message, {this.code});
  final String? code;
}

/// The thing asked for does not exist (404).
class NotFoundException extends SubfayException {
  const NotFoundException(super.message);
}

/// The API rejected the request's content (400).
class ValidationException extends SubfayException {
  const ValidationException(super.message, {this.code});
  final String? code;
}

/// The request clashed with an earlier one, e.g. a reused idempotency key (409).
class ConflictException extends SubfayException {
  const ConflictException(super.message);
}

/// Too many requests (429). [retryAfterSeconds] when the server said.
class RateLimitedException extends SubfayException {
  const RateLimitedException(this.retryAfterSeconds) : super('Too many requests.');
  final int? retryAfterSeconds;
}

/// A consume asked for more than the balance holds.
class InsufficientBalanceException extends SubfayException {
  const InsufficientBalanceException(super.message);
}

/// Called before `Subfay.instance.configure`.
class NotConfiguredException extends SubfayException {
  const NotConfiguredException() : super('Subfay is not configured. Call Subfay.instance.configure first.');
}

/// Needs a customer; call `Subfay.instance.identify` first.
class NotIdentifiedException extends SubfayException {
  const NotIdentifiedException() : super('No user is identified. Call Subfay.instance.identify first.');
}

/// The App Store or Google Play could not run the purchase.
class StoreException extends SubfayException {
  const StoreException(super.message, {this.code});
  final String? code;
}

/// A purchase of this product is already running.
class PurchaseInProgressException extends SubfayException {
  const PurchaseInProgressException() : super('A purchase of this product is already in progress.');
}
