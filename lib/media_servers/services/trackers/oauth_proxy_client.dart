import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;

import '../../utils/abortable_http_request.dart';
import '../../../core/logs/app_logger.dart';
import '../../utils/platform_http_client_stub.dart'
    if (dart.library.io) '../../utils/platform_http_client_io.dart'
    as platform;
import '../app_server.dart';
import 'tracker_constants.dart';

class OAuthProxyClient {
  static String get baseUrl => appServerBaseUrl;

  final http.Client _http;

  OAuthProxyClient({http.Client? httpClient}) : _http = httpClient ?? platform.createPlatformClient();

  void dispose() => _http.close();

  Future<OAuthProxyStart> start(String service) async {
    final res = await sendAbortableHttpRequest(
      _http,
      'POST',
      Uri.parse('$baseUrl/auth/start'),
      headers: {'Content-Type': 'application/json'},
      body: json.encode({'service': service}),
      timeout: TrackerConstants.authRequestTimeout,
      operation: 'OAuth proxy start',
    );
    if (res.statusCode != 200) {
      throw OAuthProxyException('OAuth proxy start failed: HTTP ${res.statusCode}');
    }
    final body = json.decode(res.body) as Map<String, dynamic>;
    return OAuthProxyStart(session: body['session'] as String, url: body['url'] as String);
  }

  Future<OAuthProxyResult?> poll(String session, {bool Function()? shouldCancel, Future<void>? onCancel}) async {
    final uri = Uri.parse('$baseUrl/auth/result').replace(queryParameters: {'session': session});
    final deadline = clock.now().add(TrackerConstants.oauthProxySessionTimeout);
    final cancelSentinel = Object();
    final cancelFuture = onCancel?.then((_) => cancelSentinel);
    while (true) {
      if (shouldCancel?.call() ?? false) return null;

      final Object? raced;
      try {
        raced = await Future.any<Object?>([
          sendAbortableHttpRequest(
            _http,
            'GET',
            uri,
            timeout: TrackerConstants.oauthProxyPollTimeout,
            abortTrigger: onCancel,
            operation: 'OAuth proxy poll',
          ),
          ?cancelFuture,
        ]);
      } on TimeoutException {
        continue;
      } catch (e) {
        appLogger.d('oauth proxy: poll transient error', error: e);
        await Future<void>.delayed(TrackerConstants.oauthProxyRetryDelay);
        continue;
      }

      if (identical(raced, cancelSentinel)) return null;
      final res = raced as http.Response;

      if (res.statusCode == 204) continue;
      if (res.statusCode == 410) {
        throw const OAuthProxyException('Session expired or already used');
      }
      if (res.statusCode == 429 && clock.now().isBefore(deadline)) {
        final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
        final delay = retryAfter != null && retryAfter > 0
            ? Duration(seconds: retryAfter)
            : TrackerConstants.oauthProxyRetryDelay;
        await Future.any<Object?>([Future<void>.delayed(delay), ?cancelFuture]);
        continue;
      }
      if (res.statusCode != 200) {
        throw OAuthProxyException('OAuth proxy poll failed: HTTP ${res.statusCode}');
      }
      final body = json.decode(res.body) as Map<String, dynamic>;
      if (body['error'] != null) {
        final err = body['error'];
        if (err == 'access_denied') return null;
        final category = switch (err) {
          'missing_code' => 'missing authorization code',
          'exchange_failed' => 'token exchange failed',
          _ => 'upstream authorization failed',
        };
        throw OAuthProxyException('OAuth proxy failed: $category');
      }
      return OAuthProxyResult(
        accessToken: body['accessToken'] as String,
        refreshToken: body['refreshToken'] as String?,
        expiresIn: (body['expiresIn'] as num?)?.toInt(),
      );
    }
  }
}

class OAuthProxyStart {
  final String session;

  final String url;

  const OAuthProxyStart({required this.session, required this.url});
}

class OAuthProxyResult {
  final String accessToken;
  final String? refreshToken;
  final int? expiresIn;

  const OAuthProxyResult({required this.accessToken, this.refreshToken, this.expiresIn});
}

class OAuthProxyException implements Exception {
  final String message;
  const OAuthProxyException(this.message);
  @override
  String toString() => 'OAuthProxyException: $message';
}
