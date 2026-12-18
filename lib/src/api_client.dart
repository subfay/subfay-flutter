import 'dart:async' as async;
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'errors.dart';
import 'version.dart';

/// The HTTP layer. Every request carries the publishable key and the device id
/// the customer token is bound to; customer calls also carry the token.
class ApiClient {
  ApiClient({
    required this.apiKey,
    required String baseUrl,
    required this.httpClient,
    required this.timeout,
  }) : baseUrl = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;

  final String apiKey;
  final String baseUrl;
  final http.Client httpClient;
  final Duration timeout;
  String? token;
  String? deviceId;

  /// The payload: a Map, a List, or null for an empty answer.
  Future<Object?> send(String method, String path, {Object? body, required bool customer}) async {
    final token = this.token;
    if (customer && (token == null || token.isEmpty)) throw const NotIdentifiedException();

    final request = http.Request(method, Uri.parse(baseUrl + path));
    request.headers['X-API-Key'] = apiKey;
    request.headers['Accept'] = 'application/json';
    request.headers['User-Agent'] = 'Subfay-Flutter/$sdkVersion';
    final device = deviceId;
    if (device != null && device.isNotEmpty) request.headers['X-Device-Id'] = device;
    if (customer) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      final streamed = await httpClient.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on async.TimeoutException {
      throw const TimeoutException();
    } on SubfayException {
      rethrow;
    } catch (e) {
      throw NetworkException(e.toString());
    }

    Object? parsed;
    if (response.body.trim().isNotEmpty) {
      try {
        parsed = jsonDecode(response.body);
      } catch (_) {
        parsed = null;
      }
    }
    final envelope = parsed is Map<String, dynamic> ? parsed : null;
    if (response.statusCode < 200 || response.statusCode > 299) {
      throw errorFor(response.statusCode, envelope, response.headers);
    }
    if (response.body.trim().isEmpty) return null;

    // Most endpoints answer { success, data }; a few send the payload bare.
    if (envelope != null && (envelope.containsKey('success') || envelope.containsKey('data'))) {
      return envelope['data'];
    }
    if (parsed == null) throw ServerException(response.statusCode, 'Unexpected response.');
    return parsed;
  }

  Future<Map<String, dynamic>?> obj(String method, String path, {Object? body, required bool customer}) async {
    final r = await send(method, path, body: body, customer: customer);
    return r is Map<String, dynamic> ? r : null;
  }

  Future<List<dynamic>?> array(String method, String path, {required bool customer}) async {
    final r = await send(method, path, customer: customer);
    return r is List ? r : null;
  }

  static SubfayException errorFor(int status, Map<String, dynamic>? envelope, Map<String, String> headers) {
    String? text(String name) {
      final v = envelope?[name];
      return v is String && v.isNotEmpty ? v : null;
    }

    final message = text('error') ?? text('message') ?? 'Request failed with status $status.';
    final code = text('errorCode');
    switch (status) {
      case 400:
        if (code == 'INSUFFICIENT_BALANCE' || message.toLowerCase().contains('insufficient balance')) {
          return InsufficientBalanceException(message);
        }
        return ValidationException(message, code: code);
      case 401:
        return AuthenticationException(message);
      case 403:
        return ForbiddenException(message, code: code);
      case 404:
        return NotFoundException(message);
      case 409:
        return ConflictException(message);
      case 429:
        String? retry;
        headers.forEach((k, v) {
          if (k.toLowerCase() == 'retry-after') retry = v;
        });
        return RateLimitedException(retry == null ? null : int.tryParse(retry!.trim()));
      default:
        return ServerException(status, message);
    }
  }
}
