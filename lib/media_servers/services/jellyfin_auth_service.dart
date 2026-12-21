import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../models/connection.dart';
import '../media/media_server_exceptions.dart';
import '../support/strings.dart';
import '../media/media_browser_dialect.dart';
import '../utils/media_server_http_client.dart';
import '../utils/media_server_timeouts.dart';
import '../utils/log_redaction_manager.dart';
import '../utils/poll_with_backoff.dart';
import 'jellyfin_auth_header.dart';
import 'jellyfin_endpoint_discovery.dart';

class JellyfinQuickConnectInitiation {
  final String code;
  final String secret;
  const JellyfinQuickConnectInitiation({required this.code, required this.secret});
}

class _JellyfinAuthenticationResponse {
  final String accessToken;
  final String userId;
  final String userName;
  final bool isAdministrator;
  final String? primaryImageTag;

  const _JellyfinAuthenticationResponse({
    required this.accessToken,
    required this.userId,
    required this.userName,
    required this.isAdministrator,
    this.primaryImageTag,
  });
}

class JellyfinConnectionAuthService {
  JellyfinConnectionAuthService({
    required this.clientName,
    required this.clientVersion,
    required this.deviceName,
    MediaBrowserDialect dialect = MediaBrowserDialect.jellyfin,
    @visibleForTesting http.Client Function()? testHttpClientFactory,
  }) : dialect = dialect,
       _testHttpClientFactory = testHttpClientFactory,
       _endpointDiscovery = JellyfinEndpointDiscovery(dialect: dialect, testHttpClientFactory: testHttpClientFactory);

  final MediaBrowserDialect dialect;
  final String clientName;
  final String clientVersion;
  final String deviceName;

  final http.Client Function()? _testHttpClientFactory;

  final JellyfinEndpointDiscovery _endpointDiscovery;

  MediaServerHttpClient _buildHttpClient({required String baseUrl, Map<String, String> headers = const {}}) {
    LogRedactionManager.registerServerUrl(baseUrl);
    return MediaServerHttpClient(baseUrl: baseUrl, defaultHeaders: headers, client: _testHttpClientFactory?.call());
  }

  Future<JellyfinServerInfo> probe(String baseUrl) async {
    return _endpointDiscovery.probe(baseUrl);
  }

  Future<JellyfinEndpointRaceResult> raceEndpoints(
    Iterable<String> baseUrls, {
    String? preferredUrl,
    String? expectedMachineId,
    Iterable<String>? baseUrlsToPersist,
    Iterable<String>? baseUrlsToValidate,
    Iterable<Iterable<String>>? baseUrlValidationGroups,
  }) {
    return _endpointDiscovery.raceEndpoints(
      baseUrls,
      preferredUrl: preferredUrl,
      expectedMachineId: expectedMachineId,
      baseUrlsToPersist: baseUrlsToPersist,
      baseUrlsToValidate: baseUrlsToValidate,
      baseUrlValidationGroups: baseUrlValidationGroups,
    );
  }

  Future<JellyfinConnection> authenticateByName({
    required String baseUrl,
    List<String>? baseUrls,
    required String username,
    required String password,
    required String deviceId,
    JellyfinServerInfo? serverInfo,
  }) async {
    final validDeviceId = requireJellyfinDeviceId(deviceId);
    final normalised = _normaliseBaseUrl(baseUrl);
    final info = serverInfo ?? await probe(normalised);

    final authHeader = buildJellyfinAuthHeader(
      clientName: clientName,
      clientVersion: clientVersion,
      deviceName: deviceName,
      deviceId: validDeviceId,
    );
    final client = _buildHttpClient(
      baseUrl: normalised,
      headers: {'Authorization': authHeader, 'Content-Type': 'application/json'},
    );
    try {
      final auth = await _readAuthenticationResponse(
        client.post(
          '/Users/AuthenticateByName',
          body: jsonEncode({'Username': username, 'Pw': password}),
          timeout: MediaServerTimeouts.jellyfinProbe,
        ),
        rejectedStatusCodes: const {401, 403},
        rejectionMessage: 'Invalid username or password',
        rejectionDisplay: t.addServer.invalidCredentials,
        responseLabel: 'Authentication response',
        notJsonMessage: 'Authentication response was not JSON',
        notJsonDisplay: t.addServer.authResponseNotJson,
      );

      return _buildConnection(
        info: info,
        normalisedBaseUrl: normalised,
        baseUrls: baseUrls,
        userId: auth.userId,
        userName: auth.userName,
        accessToken: auth.accessToken,
        deviceId: validDeviceId,
        isAdministrator: auth.isAdministrator,
        primaryImageTag: auth.primaryImageTag,
      );
    } finally {
      client.close();
    }
  }

  Future<bool> isQuickConnectEnabled(String baseUrl) async {
    if (!dialect.supportsQuickConnect) return false;
    final normalised = _normaliseBaseUrl(baseUrl);
    final client = _buildHttpClient(baseUrl: normalised);
    try {
      final response = await client.get('/QuickConnect/Enabled', timeout: MediaServerTimeouts.jellyfinProbe);
      if (response.statusCode != 200) return false;
      final data = response.data;
      return data is bool ? data : false;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  Future<JellyfinQuickConnectInitiation> initiateQuickConnect({
    required String baseUrl,
    required String deviceId,
  }) async {
    _requireQuickConnectSupport();
    final validDeviceId = requireJellyfinDeviceId(deviceId);
    final normalised = _normaliseBaseUrl(baseUrl);
    final authHeader = buildJellyfinAuthHeader(
      clientName: clientName,
      clientVersion: clientVersion,
      deviceName: deviceName,
      deviceId: validDeviceId,
    );
    final client = _buildHttpClient(baseUrl: normalised, headers: {'Authorization': authHeader});
    try {
      var response = await client.get('/QuickConnect/Initiate', timeout: MediaServerTimeouts.jellyfinProbe);
      if (response.statusCode == 405) {
        response = await client.post('/QuickConnect/Initiate', timeout: MediaServerTimeouts.jellyfinProbe);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw MediaServerAuthException(
          'Quick Connect rejected by server',
          statusCode: response.statusCode,
          display: t.addServer.quickConnectRejected,
        );
      }
      throwIfHttpError(response);
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw MediaServerAuthException('Quick Connect response was not JSON', display: t.addServer.quickConnectNotJson);
      }
      final code = data['Code'] as String?;
      final secret = data['Secret'] as String?;
      if (code == null || secret == null) {
        throw MediaServerAuthException(
          'Quick Connect response missing Code or Secret',
          display: t.addServer.quickConnectMissingFields,
        );
      }
      return JellyfinQuickConnectInitiation(code: code, secret: secret);
    } on MediaServerHttpException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        throw MediaServerAuthException(
          'Quick Connect rejected by server',
          statusCode: e.statusCode,
          display: t.addServer.quickConnectRejected,
        );
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<JellyfinConnection?> authenticateByQuickConnect({
    required String baseUrl,
    List<String>? baseUrls,
    required String secret,
    required String deviceId,
    JellyfinServerInfo? serverInfo,
    Duration timeout = const Duration(minutes: 5),
    bool Function()? shouldCancel,
  }) async {
    _requireQuickConnectSupport();
    final validDeviceId = requireJellyfinDeviceId(deviceId);
    final normalised = _normaliseBaseUrl(baseUrl);
    final info = serverInfo ?? await probe(normalised);
    LogRedactionManager.registerCustomValue(secret);

    final authHeader = buildJellyfinAuthHeader(
      clientName: clientName,
      clientVersion: clientVersion,
      deviceName: deviceName,
      deviceId: validDeviceId,
    );
    final pollClient = _buildHttpClient(baseUrl: normalised, headers: {'Authorization': authHeader});
    bool? approved;
    try {
      approved = await pollWithBackoff<bool>(
        endTime: DateTime.now().add(timeout),
        shouldCancel: shouldCancel,
        probe: () async {
          try {
            final response = await pollClient.get(
              '/QuickConnect/Connect',
              queryParameters: {'secret': secret},
              timeout: MediaServerTimeouts.jellyfinProbe,
            );
            if (response.statusCode == 404) throw const PollTerminatedSignal();
            if (response.statusCode == 401 || response.statusCode == 403) {
              throw MediaServerAuthException(
                'Quick Connect poll rejected by server',
                statusCode: response.statusCode,
                display: t.addServer.quickConnectPollRejected,
              );
            }
            throwIfHttpError(response);
            final data = response.data;
            if (data is Map<String, dynamic> && data['Authenticated'] == true) {
              return true;
            }
            return null;
          } on MediaServerHttpException catch (e) {
            if (e.statusCode == 404) throw const PollTerminatedSignal();
            if (e.statusCode == 401 || e.statusCode == 403) {
              throw MediaServerAuthException(
                'Quick Connect poll rejected by server',
                statusCode: e.statusCode,
                display: t.addServer.quickConnectPollRejected,
              );
            }
            return null;
          }
        },
      );
    } finally {
      pollClient.close();
    }

    if (approved != true) return null;

    final exchangeClient = _buildHttpClient(
      baseUrl: normalised,
      headers: {'Authorization': authHeader, 'Content-Type': 'application/json'},
    );
    try {
      final auth = await _readAuthenticationResponse(
        exchangeClient.post(
          '/Users/AuthenticateWithQuickConnect',
          body: jsonEncode({'Secret': secret}),
          timeout: MediaServerTimeouts.jellyfinProbe,
        ),
        rejectedStatusCodes: const {400, 401, 403},
        rejectionMessage: 'Quick Connect exchange rejected by server',
        rejectionDisplay: t.addServer.quickConnectRejected,
        responseLabel: 'Quick Connect exchange',
        notJsonMessage: 'Quick Connect exchange response was not JSON',
        notJsonDisplay: t.addServer.quickConnectNotJson,
      );

      return _buildConnection(
        info: info,
        normalisedBaseUrl: normalised,
        baseUrls: baseUrls,
        userId: auth.userId,
        userName: auth.userName,
        accessToken: auth.accessToken,
        deviceId: validDeviceId,
        isAdministrator: auth.isAdministrator,
        primaryImageTag: auth.primaryImageTag,
      );
    } finally {
      exchangeClient.close();
    }
  }

  void _requireQuickConnectSupport() {
    if (!dialect.supportsQuickConnect) {
      throw MediaServerAuthException('Quick Connect rejected by server', display: t.addServer.quickConnectRejected);
    }
  }

  static String _normaliseBaseUrl(String input) => JellyfinEndpointDiscovery.normalizeBaseUrl(input);

  static Future<_JellyfinAuthenticationResponse> _readAuthenticationResponse(
    Future<MediaServerResponse> responseFuture, {
    required Set<int> rejectedStatusCodes,
    required String rejectionMessage,
    required String rejectionDisplay,
    required String responseLabel,
    required String notJsonMessage,
    required String notJsonDisplay,
  }) async {
    try {
      final response = await responseFuture;
      if (rejectedStatusCodes.contains(response.statusCode)) {
        throw MediaServerAuthException(rejectionMessage, statusCode: response.statusCode, display: rejectionDisplay);
      }
      throwIfHttpError(response);

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw MediaServerAuthException(notJsonMessage, display: notJsonDisplay);
      }
      final accessToken = data['AccessToken'] as String?;
      final user = data['User'] as Map<String, dynamic>?;
      if (accessToken == null || user == null) {
        throw MediaServerAuthException(
          '$responseLabel missing AccessToken or User',
          display: t.addServer.authResponseIncomplete,
        );
      }
      final userId = user['Id'] as String?;
      final userName = user['Name'] as String?;
      if (userId == null || userName == null) {
        throw MediaServerAuthException(
          '$responseLabel missing User.Id or User.Name',
          display: t.addServer.authResponseIncomplete,
        );
      }
      final policy = user['Policy'] as Map<String, dynamic>?;
      return _JellyfinAuthenticationResponse(
        accessToken: accessToken,
        userId: userId,
        userName: userName,
        isAdministrator: policy?['IsAdministrator'] as bool? ?? false,
        primaryImageTag: JellyfinConnection.readPrimaryImageTag(user),
      );
    } on TimeoutException {
      throw MediaServerUrlException('Server did not respond in time', display: t.addServer.serverTimedOut);
    } on MediaServerHttpException catch (e) {
      final status = e.statusCode;
      if (status != null && rejectedStatusCodes.contains(status)) {
        throw MediaServerAuthException(rejectionMessage, statusCode: status, display: rejectionDisplay);
      }
      rethrow;
    }
  }

  JellyfinConnection _buildConnection({
    required JellyfinServerInfo info,
    required String normalisedBaseUrl,
    List<String>? baseUrls,
    required String userId,
    required String userName,
    required String accessToken,
    required String deviceId,
    required bool isAdministrator,
    required String? primaryImageTag,
  }) {
    final now = DateTime.now();
    return JellyfinConnection(
      id: '${info.machineId}/$userId',
      baseUrl: normalisedBaseUrl,
      baseUrls: baseUrls,
      serverName: info.serverName,
      serverMachineId: info.machineId,
      userId: userId,
      userName: userName,
      accessToken: accessToken,
      deviceId: deviceId,
      dialect: info.dialect ?? dialect,
      isAdministrator: isAdministrator,
      primaryImageTag: primaryImageTag,
      createdAt: now,
      lastAuthenticatedAt: now,
    );
  }
}
