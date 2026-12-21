import 'dart:async';

import '../media/ids.dart';

import 'package:clock/clock.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../models/connection.dart';
import '../media/media_server_client.dart';
import '../media/media_server_exceptions.dart';

import 'connectivity_probe.dart';
import 'jellyfin_client.dart';
import 'jellyfin_endpoint_discovery.dart';
import 'plex_client.dart';
import '../models/plex/plex_config.dart';
import '../../core/logs/app_logger.dart';
import '../utils/media_server_timeouts.dart';
import '../utils/active_client_scope.dart';
import '../utils/future_extensions.dart';

import '../support/sentry_stub.dart';

import 'plex_auth_service.dart';
import 'settings_service.dart';
import 'storage_service.dart';

typedef PlexClientFactory =
    Future<PlexClient> Function(
      PlexConfig config, {
      required ServerId serverId,
      required PlexProfileScopeId profileScopeId,
      String? serverName,
      List<String>? prioritizedEndpoints,
      Future<void> Function(String newBaseUrl)? onEndpointChanged,
      VoidCallback? onAllEndpointsExhausted,
      bool? seedTranscoderVideoSupport,
    });

HealthStatus? _refusalFor(Object error) => switch (error) {
  MediaServerAuthException() => HealthStatus.authError,
  MediaServerHttpException(statusCode: 401) => HealthStatus.authError,
  MediaServerHttpException(statusCode: 403) => HealthStatus.accessDenied,
  _ => null,
};

class MultiServerManager {
  MultiServerManager({
    PlexClientFactory plexClientFactory = PlexClient.create,
    Stream<List<ConnectivityResult>> Function()? connectivityChanges,
    Duration connectivityDebounceDuration = const Duration(seconds: 2),
  }) : this._(plexClientFactory, connectivityChanges ?? _defaultConnectivityChanges, connectivityDebounceDuration);

  MultiServerManager._(this._plexClientFactory, this._connectivityChanges, this._connectivityDebounceDuration);

  static Stream<List<ConnectivityResult>> _defaultConnectivityChanges() => ConnectivityProbe.changes;

  final PlexClientFactory _plexClientFactory;
  final Stream<List<ConnectivityResult>> Function() _connectivityChanges;
  final Duration _connectivityDebounceDuration;
  FutureOr<void> Function(JellyfinConnection connection)? onJellyfinConnectionUpdated;

  final Map<String, MediaServerClient> _clients = {};

  final Map<String, PlexServer> _plexServers = {};

  final Map<String, bool> _serverStatus = {};

  final Map<String, HealthStatus> _refusedServers = {};

  final _statusController = StreamController<Map<String, bool>>.broadcast();

  Stream<Map<String, bool>> get statusStream => _statusController.stream;

  void _emitStatus() {
    if (_statusController.isClosed) return;
    _statusController.add(Map.from(_serverStatus));
  }

  final _connectProgressController = StreamController<({String serverId, bool online})>.broadcast();

  Stream<({String serverId, bool online})> get connectProgressStream => _connectProgressController.stream;

  Set<String> get authErrorServerIds => _refusedServerIdsOf(HealthStatus.authError);

  Set<String> get accessDeniedServerIds => _refusedServerIdsOf(HealthStatus.accessDenied);

  Set<String> get refusedServerIds => Set.unmodifiable(_refusedServers.keys.toSet());

  Set<String> _refusedServerIdsOf(HealthStatus kind) => Set.unmodifiable({
    for (final MapEntry(:key, :value) in _refusedServers.entries)
      if (value == kind) key,
  });

  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  final Map<String, Future<void>> _activeOptimizations = {};

  final Map<String, String> _clientIdByServer = {};
  final Map<String, PlexProfileScopeId> _plexScopeByServer = {};

  final Map<String, ({String id, String token})> _plexAccountByServer = {};

  String? _resolveClientIdentifier(ServerId serverId) => _clientIdByServer[serverId];

  void _registerPlexServer(
    String serverId,
    PlexServer server, {
    required String clientIdentifier,
    required String accountId,
    required String accountToken,
    PlexProfileScopeId? scope,
  }) {
    _clientIdByServer[serverId] = clientIdentifier;
    _plexAccountByServer[serverId] = (id: accountId, token: accountToken);
    _plexServers[serverId] = server;
    if (scope != null) _plexScopeByServer[serverId] = scope;
    final client = _clients[serverId];
    if (client is PlexClient) {
      client
        ..plexAccountId = accountId
        ..plexAccountToken = accountToken;
    }
  }

  bool _isActiveJellyfin(String machineId, String compoundId) => _activeJellyfinMachine[machineId] == compoundId;

  final Map<String, JellyfinClient> _jellyfinByCompoundId = {};
  final Map<String, String> _activeJellyfinMachine = {};
  final Map<String, HealthStatus> _jellyfinHealthByCompoundId = {};

  final Map<String, Timer> _reconnectDebounce = {};

  final Set<String> _endpointHealthChecks = {};

  Future<void>? _activeHealthCheck;

  Future<void>? _activeReconnect;
  int _profileRefreshEpoch = 0;
  final Map<String, int> _profileRefreshGenerations = {};

  Future<void> Function(String plexAccountId)? plexServerListRefresher;

  final Map<String, Future<void>> _plexServerListRefreshes = {};
  final Map<String, DateTime> _plexServerListRefreshStartedAt = {};
  static const _plexServerListRefreshInterval = Duration(seconds: 30);

  Timer? _connectivityDebounce;

  final Map<String, Timer> _relayEscapeTimers = {};
  final Map<String, int> _relayEscapeAttempts = {};
  static const _relayEscapeBaseDelay = Duration(seconds: 30);

  List<String> get serverIds => _clients.keys.toList();

  List<String> get registeredServerIds => {..._clients.keys, ..._plexServers.keys, ..._serverStatus.keys}.toList();

  bool isRegisteredForOtherProfile(
    ServerId serverId, {
    required String profileId,
    Set<String> jellyfinConnectionIds = const {},
  }) {
    final client = _clients[serverId];
    if (client is JellyfinClient && !jellyfinConnectionIds.contains(client.connection.id)) return true;
    if (client is PlexClient && client.profileScopeId.profileId != profileId) return true;
    final scope = _plexScopeByServer[serverId];
    return scope != null && scope.profileId != profileId;
  }

  List<String> get onlineServerIds => _serverStatus.entries.where((e) => e.value).map((e) => e.key).toList();

  List<String> get offlineServerIds => _serverStatus.entries.where((e) => !e.value).map((e) => e.key).toList();

  MediaServerClient? getClient(ServerId serverId) => _clients[serverId];

  MediaServerClient? getClientByScope(String clientScopeId) {
    final jellyfin = getJellyfinClientByCompoundId(clientScopeId);
    if (jellyfin != null) return jellyfin;
    final plexScope = PlexProfileScopeId.tryParse(clientScopeId);
    if (plexScope == null || _plexScopeByServer[plexScope.publicServerId] != plexScope) return null;
    final client = _clients[plexScope.publicServerId];
    return client is PlexClient && client.profileScopeId == plexScope ? client : null;
  }

  Set<String>? _visibleServerIds;

  Set<String>? get visibleServerIds => _visibleServerIds;

  final _visibilityController = StreamController<void>.broadcast();

  Stream<void> get visibilityChanges => _visibilityController.stream;

  void setVisibleServerIds(Set<String>? ids) {
    if (setEquals(_visibleServerIds, ids)) return;
    _visibleServerIds = ids;
    if (!_visibilityController.isClosed) _visibilityController.add(null);
  }

  bool isServerVisible(ServerId serverId) => _visibleServerIds?.contains(serverId) ?? true;

  MediaServerClient? resolveDownloadClient(ServerId serverId, {String? clientScopeId}) {
    if (!isServerVisible(serverId)) return null;
    if (clientScopeId != null && clientScopeId.isNotEmpty) {
      final scoped = getClientByScope(clientScopeId);
      return scoped?.serverId == serverId ? scoped : null;
    }
    return getClient(serverId);
  }

  PlexClient? getPlexClient(ServerId serverId) {
    final client = _clients[serverId];
    return client is PlexClient ? client : null;
  }

  void updatePlexLanguage(String languageCode) {
    for (final client in _clients.values) {
      if (client is PlexClient) {
        client.applyLanguageUpdate(languageCode);
      }
    }
  }

  String? get _currentPlexLanguageCode =>
      SettingsService.instanceOrNull?.read(SettingsService.appLocale).plexLanguageCode;

  @visibleForTesting
  void debugRegisterJellyfinClientForTesting(JellyfinClient client, {bool online = true}) {
    _wireJellyfinConnectionUpdates(client);
    final compoundId = client.connection.id;
    final machineId = client.connection.serverMachineId;
    _jellyfinByCompoundId[compoundId] = client;
    _jellyfinHealthByCompoundId[compoundId] = online ? HealthStatus.online : HealthStatus.offline;
    _clients[machineId] = client;
    _activeJellyfinMachine[machineId] = compoundId;
    _serverStatus[machineId] = online;
  }

  @visibleForTesting
  void debugRegisterClientForTesting(MediaServerClient client, {bool online = true}) {
    _clients[client.serverId] = client;
    _serverStatus[client.serverId] = online;
    if (client is PlexClient) _plexScopeByServer[client.serverId] = client.profileScopeId;
  }

  @visibleForTesting
  void debugMarkAuthErrorForTesting(ServerId serverId) {
    _serverStatus[serverId] = false;
    _refusedServers[serverId] = HealthStatus.authError;
    _emitStatus();
  }

  @visibleForTesting
  void debugMarkAccessDeniedForTesting(ServerId serverId) {
    _serverStatus[serverId] = false;
    _refusedServers[serverId] = HealthStatus.accessDenied;
    _emitStatus();
  }

  @visibleForTesting
  void debugEmitStatusForTesting() => _emitStatus();

  void markPlexConnectionAuthError(PlexAccountConnection connection, {required String profileId}) {
    for (final server in connection.servers) {
      final id = server.clientIdentifier;
      if (isRegisteredForOtherProfile(ServerId(id), profileId: profileId)) {
        final stale = _forgetServer(id);
        if (stale != null) unawaited(_closeClientGracefully(stale));
      }
      _registerPlexServer(
        id,
        server,
        clientIdentifier: connection.clientIdentifier,
        accountId: connection.id,
        accountToken: connection.accountToken,
      );
      _serverStatus[id] = false;
      _refusedServers[id] = HealthStatus.authError;
    }
    _emitStatus();
  }

  String serverDisplayName(ServerId serverId) =>
      _clients[serverId]?.serverName ?? _plexServers[serverId]?.name ?? serverId;

  bool isOwnerOrAdmin(ServerId serverId) {
    final client = _clients[serverId];
    if (client is PlexClient) {
      return _plexServers[serverId]?.owned == true;
    }
    if (client is JellyfinClient) {
      return client.connection.isAdministrator;
    }
    return false;
  }

  Map<String, MediaServerClient> get onlineClients {
    final result = <String, MediaServerClient>{};
    for (final serverId in onlineServerIds) {
      final client = _clients[serverId];
      if (client != null) {
        result[serverId] = client;
      }
    }
    return result;
  }

  Map<String, MediaServerClient> get visibleOnlineClients => {
    for (final entry in onlineClients.entries)
      if (isServerVisible(ServerId(entry.key))) entry.key: entry.value,
  };

  bool isServerOnline(ServerId serverId) => _serverStatus[serverId] ?? false;

  bool isClientOnline(ServerId serverId, {String? clientScopeId}) {
    if (clientScopeId != null && clientScopeId.isNotEmpty) {
      final client = getClientByScope(clientScopeId);
      if (client == null || client.serverId != serverId) return false;
      if (client is JellyfinClient) {
        return _jellyfinHealthByCompoundId[clientScopeId] == HealthStatus.online;
      }
    }
    return isServerOnline(serverId);
  }

  Future<PlexClient> _createClientForServer({
    required PlexServer server,
    required String clientIdentifier,
    required PlexProfileScopeId profileScopeId,
  }) async {
    final serverId = server.clientIdentifier;
    final stopwatch = Stopwatch()..start();

    final storage = await StorageService.getInstance();
    final cachedEndpoint = storage.getServerEndpoint(ServerId(serverId));

    bool? observedTranscoderVideo;

    final streamIterator = StreamIterator(
      server.findBestWorkingConnection(
        preferredUri: cachedEndpoint,
        clientIdentifier: clientIdentifier,
        onTranscoderCapability: (b) => observedTranscoderVideo = b,
      ),
    );

    if (!await streamIterator.moveNext()) {
      throw Exception('No working connection found');
    }

    final workingConnection = streamIterator.current;
    final baseUrl = workingConnection.uri;
    final firstConnectionMs = stopwatch.elapsedMilliseconds;

    final prioritizedEndpoints = server.prioritizedEndpointUrls(preferredFirst: baseUrl);
    final config = await PlexConfig.create(
      baseUrl: baseUrl,
      token: server.accessToken,
      clientIdentifier: clientIdentifier,
      languageCode: _currentPlexLanguageCode,
    );

    final client = await _plexClientFactory(
      config,
      serverId: ServerId(serverId),
      profileScopeId: profileScopeId,
      serverName: server.name,
      prioritizedEndpoints: prioritizedEndpoints,
      onEndpointChanged: (newUrl) async {
        appLogger.i('Endpoint changed for ${server.name} after failover: $newUrl');
        await _savePreferredEndpoint(ServerId(serverId), storage, newUrl, capturedServer: server);
        _syncRelayEscape(ServerId(serverId));
      },
      onAllEndpointsExhausted: () => _onServerEndpointsExhausted(ServerId(serverId)),
      seedTranscoderVideoSupport: observedTranscoderVideo,
    );
    final account = _plexAccountByServer[serverId];
    client
      ..plexAccountId = account?.id
      ..plexAccountToken = account?.token;

    await _savePreferredEndpoint(ServerId(serverId), storage, baseUrl, capturedServer: server);

    appLogger.i(
      'Connected ${server.name}',
      error: {
        'uri': baseUrl,
        'hadCachedEndpoint': cachedEndpoint != null,
        'firstConnectionMs': firstConnectionMs,
        'totalMs': stopwatch.elapsedMilliseconds,
      },
    );

    _drainOptimizationStream(streamIterator, client: client, server: server, storage: storage);

    return client;
  }

  Future<void> _savePreferredEndpoint(
    ServerId serverId,
    StorageService storage,
    String url, {
    PlexServer? capturedServer,
  }) async {
    bool isRelay(PlexServer? server) => server?.networkClassForUrl(url) == PlexNetworkClass.relay;
    if (isRelay(_plexServers[serverId]) || isRelay(capturedServer)) {
      appLogger.d('Refusing to persist relay endpoint as preferred for $serverId');
      return;
    }
    await storage.saveServerEndpoint(serverId, url);
  }

  Future<bool> _promoteEndpoint({
    required PlexClient client,
    required PlexServer server,
    required StorageService storage,
    required String newUrl,
  }) async {
    final serverId = ServerId(server.clientIdentifier);
    bool isCurrent() {
      final registered = _clients[serverId];
      return identical(_plexServers[serverId], server) && (registered == null || identical(registered, client));
    }

    if (!isCurrent()) return false;
    await _savePreferredEndpoint(serverId, storage, newUrl, capturedServer: server);
    if (!isCurrent()) return false;
    final newEndpoints = server.prioritizedEndpointUrls(preferredFirst: newUrl);
    await client.updateEndpointPreferences(newEndpoints, switchToFirst: true);
    final current = isCurrent();
    if (current) _syncRelayEscape(serverId);
    return current;
  }

  void _drainOptimizationStream(
    StreamIterator<PlexConnection> streamIterator, {
    required PlexClient client,
    required PlexServer server,
    required StorageService storage,
  }) {
    () async {
      try {
        while (await streamIterator.moveNext()) {
          final serverId = ServerId(server.clientIdentifier);
          final registered = _clients[serverId];
          if (!identical(_plexServers[serverId], server) || (registered != null && !identical(registered, client))) {
            appLogger.d('Stopping stale endpoint optimization for ${server.name}');
            break;
          }
          final connection = streamIterator.current;
          final newUrl = connection.uri;

          if (newUrl == client.config.baseUrl) {
            appLogger.d('Background optimization confirmed current endpoint for ${server.name}');
            continue;
          }

          appLogger.i(
            'Background optimization found better endpoint for ${server.name}',
            error: {'from': client.config.baseUrl, 'to': newUrl, 'type': connection.displayType},
          );

          await _promoteEndpoint(client: client, server: server, storage: storage, newUrl: newUrl);
        }
      } catch (e, stackTrace) {
        appLogger.w('Background connection optimization failed for ${server.name}', error: e, stackTrace: stackTrace);
      } finally {
        await streamIterator.cancel();
      }
    }();
  }

  void removeServer(ServerId serverId) {
    final jellyfinCompoundIds = _jellyfinByCompoundId.entries
        .where((entry) => entry.value.connection.serverMachineId == serverId)
        .map((entry) => entry.key)
        .toList();
    final activeClient = _forgetServer(serverId);
    if (jellyfinCompoundIds.isNotEmpty) {
      final closed = <JellyfinClient>{};
      for (final compoundId in jellyfinCompoundIds) {
        final client = _jellyfinByCompoundId.remove(compoundId);
        _jellyfinHealthByCompoundId.remove(compoundId);
        if (client != null && closed.add(client)) {
          unawaited(_closeClientGracefully(client));
        }
      }
    } else if (activeClient != null) {
      unawaited(_closeClientGracefully(activeClient));
    }
    _emitStatus();
    appLogger.i('Removed server: $serverId');
  }

  MediaServerClient? _forgetServer(String serverId) {
    _reconnectDebounce.remove(serverId)?.cancel();
    _stopRelayEscape(serverId);
    final client = _clients.remove(serverId);
    _activeJellyfinMachine.remove(serverId);
    _plexServers.remove(serverId);
    _clientIdByServer.remove(serverId);
    _plexAccountByServer.remove(serverId);
    _plexScopeByServer.remove(serverId);
    _serverStatus.remove(serverId);
    _refusedServers.remove(serverId);
    return client;
  }

  Future<void> _closeClientGracefully(
    MediaServerClient client, {
    Duration drainTimeout = const Duration(seconds: 2),
  }) async {
    if (client case final GracefullyCloseable graceful) {
      await graceful.closeGracefully(drainTimeout: drainTimeout);
    } else {
      client.close();
    }
  }

  Future<Set<String>> refreshTokensForProfile(
    PlexAccountConnection connection, {
    required String profileId,
    Duration timeout = MediaServerTimeouts.perServerConnect,
  }) async {
    final accountId = connection.id;
    final epoch = _profileRefreshEpoch;
    final generation = (_profileRefreshGenerations[accountId] ?? 0) + 1;
    _profileRefreshGenerations[accountId] = generation;
    bool isStale() => epoch != _profileRefreshEpoch || _profileRefreshGenerations[accountId] != generation;
    if (connection.servers.isEmpty) {
      if (!isStale()) _profileRefreshGenerations.remove(accountId);
      return const {};
    }
    final bound = <String>{};
    final futures = connection.servers.map((server) async {
      final serverId = server.clientIdentifier;
      final profileScopeId = buildPlexProfileScopeId(serverId: ServerId(serverId), profileId: profileId);
      final existing = _clients[serverId];
      if (existing is PlexClient && ((_serverStatus[serverId] ?? false) || _refusedServers.containsKey(serverId))) {
        try {
          final applied = await existing.applyProfileUpdate(
            newToken: server.accessToken,
            newProfileScopeId: profileScopeId,
          );
          if (!applied || isStale() || !identical(_clients[serverId], existing)) return;

          _registerPlexServer(
            serverId,
            server,
            clientIdentifier: connection.clientIdentifier,
            accountId: connection.id,
            accountToken: connection.accountToken,
            scope: profileScopeId,
          );
          _refusedServers.remove(serverId);
          _serverStatus[serverId] = true;
          bound.add(serverId);
          _connectProgressController.add((serverId: serverId, online: true));
        } catch (e, stackTrace) {
          if (isStale() || !identical(_clients[serverId], existing)) return;
          appLogger.e('refreshTokensForProfile: failed to refresh ${server.name}', error: e, stackTrace: stackTrace);
          _serverStatus[serverId] = false;
          _markRefusal(serverId, e);
          _connectProgressController.add((serverId: serverId, online: false));
        }
        return;
      }

      if (existing is PlexClient && existing.profileScopeId != profileScopeId) {
        final stale = _forgetServer(serverId);
        if (stale != null) unawaited(_closeClientGracefully(stale));
      }
      _registerPlexServer(
        serverId,
        server,
        clientIdentifier: connection.clientIdentifier,
        accountId: connection.id,
        accountToken: connection.accountToken,
        scope: profileScopeId,
      );
      try {
        final client =
            await _createClientForServer(
              server: server,
              clientIdentifier: connection.clientIdentifier,
              profileScopeId: profileScopeId,
            ).timeoutReleasingLate(
              timeout,
              operation: 'connect to ${server.name}',
              releaseLate: _closeClientGracefully,
            );
        if (isStale() || !identical(_plexServers[serverId], server)) {
          unawaited(_closeClientGracefully(client));
          return;
        }
        final oldClient = _clients[serverId];
        if (oldClient != null) unawaited(_closeClientGracefully(oldClient));
        _clients[serverId] = client;
        _serverStatus[serverId] = true;
        _refusedServers.remove(serverId);
        bound.add(serverId);
        _syncRelayEscape(ServerId(serverId));
        _connectProgressController.add((serverId: serverId, online: true));
      } catch (e, stackTrace) {
        if (isStale() || !identical(_plexServers[serverId], server)) return;
        appLogger.e('refreshTokensForProfile: failed to connect ${server.name}', error: e, stackTrace: stackTrace);
        _serverStatus[serverId] = false;
        _markRefusal(serverId, e);
        _connectProgressController.add((serverId: serverId, online: false));
      }
    });
    await Future.wait(futures);
    if (isStale()) return const {};
    _emitStatus();
    if (bound.isNotEmpty && _connectivitySubscription == null) {
      _startNetworkMonitoring();
    }
    _profileRefreshGenerations.remove(accountId);
    return bound;
  }

  Future<bool> addJellyfinConnection(JellyfinConnection connection) async {
    try {
      final existing = _jellyfinByCompoundId[connection.id];
      if (existing != null && canReuseJellyfinClient(live: existing.connection, incoming: connection)) {
        return await _reuseJellyfinClient(existing);
      }

      var resolvedConnection = connection;
      var endpointSelectionValidated = false;
      if (connection.baseUrls.length > 1) {
        try {
          final endpoint = await JellyfinEndpointDiscovery(dialect: connection.dialect).raceEndpoints(
            connection.baseUrls,
            preferredUrl: connection.baseUrl,
            expectedMachineId: connection.serverMachineId,
            baseUrlsToValidate: const [],
          );
          resolvedConnection = connection.copyWith(
            baseUrl: endpoint.activeBaseUrl,
            baseUrls: endpoint.reconcilePreviouslyStoredBaseUrls(connection.baseUrls),
            serverName: endpoint.serverInfo.serverName,
          );
          endpointSelectionValidated = true;
        } catch (e, st) {
          appLogger.w(
            '${connection.dialect.productName} endpoint race failed; using only the stored active endpoint',
            error: e.runtimeType,
            stackTrace: st,
          );
          resolvedConnection = connection.copyWith(baseUrl: connection.baseUrl, baseUrls: [connection.baseUrl]);
        }
      }

      final exhaustedMachineId = resolvedConnection.serverMachineId;
      final exhaustedCompoundId = resolvedConnection.id;
      final client = await JellyfinClient.create(
        resolvedConnection,
        onAllEndpointsExhausted: () => _onJellyfinEndpointsExhausted(exhaustedMachineId, exhaustedCompoundId),
      );
      _wireJellyfinConnectionUpdates(
        client,
        baseUrlsForPersistence: endpointSelectionValidated ? null : connection.baseUrls,
      );
      if (endpointSelectionValidated &&
          (resolvedConnection.baseUrl != connection.baseUrl ||
              !listEquals(resolvedConnection.baseUrls, connection.baseUrls))) {
        try {
          await onJellyfinConnectionUpdated?.call(resolvedConnection);
        } catch (e, st) {
          appLogger.w('Failed to persist reconciled Jellyfin endpoints', error: e.runtimeType, stackTrace: st);
        }
      }
      final compoundId = resolvedConnection.id;
      final machineId = resolvedConnection.serverMachineId;

      final oldClient = _jellyfinByCompoundId[compoundId];
      if (oldClient != null) unawaited(_closeClientGracefully(oldClient));
      _jellyfinByCompoundId[compoundId] = client;

      _clients[machineId] = client;
      _activeJellyfinMachine[machineId] = compoundId;

      final health = await client.checkHealth();
      final healthy = health == HealthStatus.online;
      _jellyfinHealthByCompoundId[compoundId] = health;
      _applyHealth(ServerId(machineId), health);

      appLogger.i(
        'Added ${resolvedConnection.dialect.productName} server: '
        '${resolvedConnection.serverName}${healthy ? '' : ' (unhealthy)'}',
      );
      return healthy;
    } catch (e, stackTrace) {
      appLogger.e(
        'Failed to add ${connection.dialect.productName} server ${connection.serverName}',
        error: e,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  @visibleForTesting
  static bool canReuseJellyfinClient({required JellyfinConnection live, required JellyfinConnection incoming}) {
    return live.dialect == incoming.dialect &&
        live.accessToken == incoming.accessToken &&
        live.deviceId == incoming.deviceId &&
        setEquals(live.baseUrls.toSet(), incoming.baseUrls.toSet());
  }

  Future<bool> _reuseJellyfinClient(JellyfinClient client) async {
    final compoundId = client.connection.id;
    final machineId = client.connection.serverMachineId;
    final rebound = !_isActiveJellyfin(machineId, compoundId);
    _clients[machineId] = client;
    _activeJellyfinMachine[machineId] = compoundId;

    final health = await client.checkHealth();
    _jellyfinHealthByCompoundId[compoundId] = health;
    if (!_isActiveJellyfin(machineId, compoundId)) {
      appLogger.d('Ignoring stale Jellyfin reuse result for ${client.connection.serverName}');
      return health == HealthStatus.online;
    }
    _applyHealth(ServerId(machineId), health);
    if (rebound) {
      _emitStatus();
    }
    final healthy = health == HealthStatus.online;
    appLogger.i(
      'Reusing existing Jellyfin client for ${client.connection.serverName}'
      '${healthy ? '' : ' (unhealthy)'} (connection unchanged)',
    );
    return healthy;
  }

  void _wireJellyfinConnectionUpdates(JellyfinClient client, {List<String>? baseUrlsForPersistence}) {
    client.onConnectionUpdated = (updated) async {
      if (_jellyfinByCompoundId[updated.id] != client) {
        appLogger.d('Ignoring stale Jellyfin connection update for ${updated.serverName}');
        return;
      }
      final persist = onJellyfinConnectionUpdated;
      if (persist != null) {
        try {
          final connectionToPersist = baseUrlsForPersistence == null
              ? updated
              : updated.copyWith(baseUrls: baseUrlsForPersistence);
          await Future.sync(() => persist(connectionToPersist));
        } catch (e, st) {
          appLogger.w('Failed to persist Jellyfin connection update', error: e, stackTrace: st);
        }
      }
      _emitStatus();
    };
  }

  JellyfinClient? getJellyfinClientByCompoundId(String compoundId) => _jellyfinByCompoundId[compoundId];

  void removeJellyfinConnection(JellyfinConnection connection) {
    final compoundId = connection.id;
    final machineId = connection.serverMachineId;
    final client = _jellyfinByCompoundId.remove(compoundId);
    _jellyfinHealthByCompoundId.remove(compoundId);
    if (client != null) unawaited(_closeClientGracefully(client));
    if (_isActiveJellyfin(machineId, compoundId)) {
      _forgetServer(machineId);
      _emitStatus();
    }
  }

  void updateServerStatus(ServerId serverId, bool isOnline) =>
      _applyHealth(serverId, isOnline ? HealthStatus.online : HealthStatus.offline);

  void _applyHealth(ServerId serverId, HealthStatus status) {
    final isOnline = status == HealthStatus.online;
    final refusal = status == HealthStatus.authError || status == HealthStatus.accessDenied ? status : null;
    final prevOnline = _serverStatus[serverId];
    final prevRefusal = _refusedServers[serverId];

    _serverStatus[serverId] = isOnline;
    if (refusal != null) {
      _refusedServers[serverId] = refusal;
    } else {
      _refusedServers.remove(serverId);
    }

    final changed = prevOnline != isOnline || prevRefusal != refusal;
    if (changed) {
      _emitStatus();
      switch (refusal) {
        case HealthStatus.authError:
          appLogger.w('Server $serverId auth rejected — token expired or revoked');
        case HealthStatus.accessDenied:
          appLogger.w('Server $serverId refused this account (HTTP 403)');
        case _:
          appLogger.d('Server $serverId status changed to: $isOnline');
      }
    }

    if (isOnline && _connectivitySubscription == null && _clients.containsKey(serverId)) {
      _startNetworkMonitoring();
    }
  }

  void _markRefusal(String serverId, Object error) {
    final refusal = _refusalFor(error);
    if (refusal != null) _refusedServers[serverId] = refusal;
  }

  Future<void> checkServerHealth() async {
    if (_activeHealthCheck != null) return _activeHealthCheck!;

    _activeHealthCheck = _doCheckServerHealth();
    try {
      await _activeHealthCheck;
    } finally {
      _activeHealthCheck = null;
    }
  }

  Future<void> _doCheckServerHealth() async {
    appLogger.d('Checking health for ${_clients.length} servers');

    final healthChecks = _clients.entries.map((entry) async {
      final serverId = entry.key;
      final client = entry.value;
      final expectedJellyfinCompoundId = client is JellyfinClient ? client.connection.id : null;

      final status = await client.checkHealth();
      if (client is JellyfinClient) {
        final compoundId = expectedJellyfinCompoundId ?? client.connection.id;
        _jellyfinHealthByCompoundId[compoundId] = status;
        if (!_isActiveJellyfin(serverId, compoundId)) {
          appLogger.d('Ignoring stale Jellyfin health result for ${client.connection.serverName}');
          return;
        }
      }
      if (!identical(_clients[serverId], client)) {
        appLogger.d('Ignoring stale health result for $serverId');
        return;
      }
      _applyHealth(ServerId(serverId), status);
      if (status != HealthStatus.online) {
        appLogger.w('Server $serverId health check failed: ${status.name}');
      }
    });

    await Future.wait(healthChecks);
  }

  void _startNetworkMonitoring() {
    if (_connectivitySubscription != null) {
      appLogger.d('Network monitoring already active');
      return;
    }

    appLogger.i('Starting network monitoring for all servers');
    try {
      _connectivitySubscription = _connectivityChanges().listen(
        (results) {
          final status = results.isNotEmpty ? results.first : ConnectivityResult.none;

          _connectivityDebounce?.cancel();
          _connectivityDebounce = Timer(_connectivityDebounceDuration, () {
            _connectivityDebounce = null;

            appLogger.d(
              'Connectivity change detected, re-optimizing all servers',
              error: {
                'status': status.name,
                'interfaces': results.map((r) => r.name).toList(),
                'serverCount': _plexServers.length,
              },
            );

            _reoptimizeAllServers(reason: 'connectivity:${status.name}');
            checkServerHealth();
          });
        },
        onError: (error, stackTrace) {
          appLogger.w('Connectivity listener error', error: error, stackTrace: stackTrace);
        },
      );
    } catch (e) {
      appLogger.w('Connectivity monitoring unavailable', error: e);
    }
  }

  void _stopNetworkMonitoring() {
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _connectivityDebounce?.cancel();
    _connectivityDebounce = null;
    appLogger.i('Stopped network monitoring');
  }

  Future<void> _runServerTask(
    String serverId,
    Future<void> Function() taskBuilder, {
    Duration? timeout,
    String? timeoutLabel,
  }) {
    if (_activeOptimizations.containsKey(serverId)) return Future<void>.value();

    var task = taskBuilder();
    if (timeout != null) {
      task = task.timeout(timeout, onTimeout: () => appLogger.d('$timeoutLabel timed out for $serverId'));
    }
    final registered = task.whenComplete(() {
      _activeOptimizations.remove(serverId);
    });
    _activeOptimizations[serverId] = registered;
    return registered;
  }

  void _reoptimizeAllServers({required String reason}) {
    for (final entry in _plexServers.entries) {
      final serverId = entry.key;
      final server = entry.value;

      if (_activeOptimizations.containsKey(serverId)) {
        appLogger.d('Optimization already running for ${server.name}, skipping', error: {'reason': reason});
        continue;
      }

      unawaited(
        _runServerTask(
          serverId,
          () => isServerOnline(ServerId(serverId))
              ? _reoptimizeServer(serverId: ServerId(serverId), server: server, reason: reason)
              : _reconnectServer(ServerId(serverId), server),
        ),
      );
    }

    for (final entry in _activeJellyfinMachine.entries) {
      final serverId = entry.key;
      if (isServerOnline(ServerId(serverId))) continue;

      final client = _jellyfinByCompoundId[entry.value];
      if (client == null) continue;

      unawaited(_runServerTask(serverId, () => _reconnectJellyfinServer(serverId, client)));
    }
  }

  Future<void> _reoptimizeServer({
    required ServerId serverId,
    required PlexServer server,
    required String reason,
  }) async {
    final storage = await StorageService.getInstance();
    final raw = _clients[serverId];
    final client = raw is PlexClient ? raw : null;
    if (raw != null && client == null) {
      return;
    }
    final cachedEndpoint = storage.getServerEndpoint(serverId);

    try {
      appLogger.d('Starting connection optimization for ${server.name}', error: {'reason': reason});

      await for (final connection in server.findBestWorkingConnection(
        preferredUri: cachedEndpoint,
        clientIdentifier: _resolveClientIdentifier(serverId),
      )) {
        final newUrl = connection.uri;

        if (client != null && client.config.baseUrl == newUrl) {
          appLogger.d('Already using optimal endpoint for ${server.name}: $newUrl');
          continue;
        }

        if (client != null) {
          final promoted = await _promoteEndpoint(client: client, server: server, storage: storage, newUrl: newUrl);
          if (!promoted) return;
          appLogger.i('Switched ${server.name} to better endpoint: $newUrl', error: {'type': connection.displayType});
        } else {
          if (_plexServers[serverId] != server) return;
          await _savePreferredEndpoint(serverId, storage, newUrl, capturedServer: server);
          if (_plexServers[serverId] != server) return;
          appLogger.i('Updated optimal endpoint for ${server.name}: $newUrl', error: {'type': connection.displayType});
        }
      }
    } catch (e, stackTrace) {
      appLogger.w('Connection optimization failed for ${server.name}', error: e, stackTrace: stackTrace);
    }
  }

  bool _isOnRelay(ServerId serverId) {
    final client = _clients[serverId];
    final server = _plexServers[serverId];
    return client is PlexClient &&
        server != null &&
        server.networkClassForUrl(client.config.baseUrl) == PlexNetworkClass.relay;
  }

  Future<void> reoptimizeDemotedServers({required String reason}) {
    final futures = <Future<void>>[];
    for (final entry in _plexServers.entries) {
      final serverId = ServerId(entry.key);
      final server = entry.value;
      final client = _clients[serverId];
      if (client is! PlexClient || !isServerOnline(serverId)) continue;
      if (_activeOptimizations.containsKey(serverId)) continue;
      final activeClass = server.networkClassForUrl(client.config.baseUrl);
      if (activeClass != PlexNetworkClass.remote && activeClass != PlexNetworkClass.relay) continue;
      if (!server.connections.any((c) => c.local && !c.relay)) continue;

      appLogger.i(
        'Re-optimizing ${server.name}: on ${activeClass.name} endpoint while a local one is published',
        error: {'reason': reason},
      );
      futures.add(
        _runServerTask(serverId, () => _reoptimizeServer(serverId: serverId, server: server, reason: reason)),
      );
    }
    return Future.wait(futures);
  }

  void _syncRelayEscape(ServerId serverId) {
    if (!_isOnRelay(serverId)) {
      _stopRelayEscape(serverId);
      return;
    }
    if (_relayEscapeTimers.containsKey(serverId)) return;
    final attempt = _relayEscapeAttempts[serverId] ?? 0;
    final delay = _relayEscapeDelay(attempt);
    appLogger.i(
      'Connected via relay, scheduling direct-endpoint re-probe',
      error: {'serverId': serverId, 'attempt': attempt, 'delaySeconds': delay.inSeconds},
    );
    _relayEscapeTimers[serverId] = Timer(delay, () {
      _relayEscapeTimers.remove(serverId);
      unawaited(_runRelayEscape(serverId));
    });
  }

  void _stopRelayEscape(String serverId) {
    _relayEscapeTimers.remove(serverId)?.cancel();
    _relayEscapeAttempts.remove(serverId);
  }

  Duration _relayEscapeDelay(int attempt) => _relayEscapeBaseDelay * (1 << attempt.clamp(0, 2));

  @visibleForTesting
  bool debugHasPendingRelayEscapeForTesting(ServerId serverId) => _relayEscapeTimers.containsKey(serverId);

  @visibleForTesting
  Future<void> debugFireRelayEscapeForTesting(ServerId serverId) {
    _relayEscapeTimers.remove(serverId)?.cancel();
    return _runRelayEscape(serverId);
  }

  Future<void> _runRelayEscape(ServerId serverId) async {
    final server = _plexServers[serverId];
    if (server == null || !_isOnRelay(serverId) || !isServerOnline(serverId)) {
      _stopRelayEscape(serverId);
      return;
    }
    _relayEscapeAttempts[serverId] = (_relayEscapeAttempts[serverId] ?? 0) + 1;
    await _runServerTask(serverId, () => _reoptimizeServer(serverId: serverId, server: server, reason: 'relay-escape'));
    _syncRelayEscape(serverId);
  }

  Future<void> _reconnectServer(ServerId serverId, PlexServer server) async {
    final clientId = _resolveClientIdentifier(serverId);
    if (clientId == null) {
      appLogger.w('Cannot reconnect ${server.name}: no client identifier cached');
      return;
    }
    final profileScopeId = _plexScopeByServer[serverId];
    if (profileScopeId == null) {
      appLogger.w('Cannot reconnect ${server.name}: no Plex profile scope cached');
      return;
    }

    try {
      appLogger.d('Attempting reconnection for ${server.name}');
      final client = await _createClientForServer(
        server: server,
        clientIdentifier: clientId,
        profileScopeId: profileScopeId,
      );
      if (!identical(_plexServers[serverId], server) ||
          _resolveClientIdentifier(serverId) != clientId ||
          _plexScopeByServer[serverId] != profileScopeId) {
        unawaited(_closeClientGracefully(client));
        appLogger.d('Ignoring stale reconnection result for ${server.name}');
        return;
      }

      final oldClient = _clients[serverId];
      if (oldClient != null) unawaited(_closeClientGracefully(oldClient));
      _clients[serverId] = client;
      _syncRelayEscape(serverId);
      updateServerStatus(serverId, true);
      appLogger.i('Successfully reconnected to ${server.name}');
    } catch (e) {
      appLogger.d('Reconnection failed for ${server.name}: $e');
      if (identical(_plexServers[serverId], server)) await _refreshPlexServerList(serverId);
    }
  }

  Future<void> _refreshPlexServerList(ServerId serverId) {
    final refresher = plexServerListRefresher;
    final accountId = _plexAccountByServer[serverId]?.id;
    if (refresher == null || accountId == null) return Future<void>.value();
    final inFlight = _plexServerListRefreshes[accountId];
    if (inFlight != null) return inFlight;
    final now = clock.now();
    final startedAt = _plexServerListRefreshStartedAt[accountId];
    if (startedAt != null && now.difference(startedAt) < _plexServerListRefreshInterval) {
      return Future<void>.value();
    }
    _plexServerListRefreshStartedAt[accountId] = now;
    final refresh = Future<void>.sync(() => refresher(accountId))
        .catchError((Object error, StackTrace stackTrace) {
          appLogger.w('Plex server list refresh failed for $serverId', error: error, stackTrace: stackTrace);
        })
        .whenComplete(() {
          _plexServerListRefreshes.remove(accountId);
        });
    _plexServerListRefreshes[accountId] = refresh;
    return refresh;
  }

  Future<void> _reconnectJellyfinServer(String machineId, JellyfinClient client) async {
    final expectedCompoundId = client.connection.id;
    try {
      appLogger.d(
        'Attempting reconnection for ${client.connection.dialect.productName} server '
        '${client.connection.serverName}',
      );
      final status = await client.checkHealth();
      _jellyfinHealthByCompoundId[expectedCompoundId] = status;
      if (!_isActiveJellyfin(machineId, expectedCompoundId)) {
        appLogger.d('Ignoring stale Jellyfin reconnection result for ${client.connection.serverName}');
        return;
      }
      _applyHealth(ServerId(machineId), status);
      if (status == HealthStatus.online) {
        appLogger.i('Successfully reconnected to ${client.connection.serverName}');
      } else {
        appLogger.d('Reconnection probe for ${client.connection.serverName} returned ${status.name}');
      }
    } catch (e) {
      appLogger.d('Reconnection failed for ${client.connection.serverName}: $e');
    }
  }

  Future<void> reconnectOfflineServers({bool forceRediscovery = false}) async {
    if (_activeReconnect != null) return _activeReconnect!;

    _activeReconnect = _doReconnectOfflineServers(forceRediscovery: forceRediscovery);
    try {
      await _activeReconnect;
    } finally {
      _activeReconnect = null;
    }
  }

  Future<void> _doReconnectOfflineServers({required bool forceRediscovery}) async {
    final offline = offlineServerIds;
    if (offline.isEmpty) return;

    appLogger.d('Attempting reconnection for ${offline.length} offline servers');
    unawaited(
      Sentry.addBreadcrumb(
        Breadcrumb(message: 'Reconnecting ${offline.length} offline server(s)', category: 'servers'),
      ),
    );

    if (forceRediscovery) {
      final storage = await StorageService.getInstance();
      await Future.wait(offline.map((id) => storage.clearServerEndpoint(ServerId(id))));
      _plexServerListRefreshStartedAt.clear();
    }

    final futures = offline.map((serverId) {
      final server = _plexServers[serverId];
      if (server != null) {
        return _runServerTask(
          serverId,
          () => _reconnectServer(ServerId(serverId), server),
          timeout: const Duration(seconds: 15),
          timeoutLabel: 'Reconnection',
        );
      }

      final activeCompoundId = _activeJellyfinMachine[serverId];
      final jellyfinClient = activeCompoundId != null ? _jellyfinByCompoundId[activeCompoundId] : null;
      if (jellyfinClient == null) return Future<void>.value();

      return _runServerTask(
        serverId,
        () => _reconnectJellyfinServer(serverId, jellyfinClient),
        timeout: const Duration(seconds: 15),
        timeoutLabel: 'Jellyfin reconnection',
      );
    });

    await Future.wait(futures);
  }

  void _onServerEndpointsExhausted(ServerId serverId) {
    if (_endpointHealthChecks.contains(serverId)) return;

    _reconnectDebounce[serverId]?.cancel();
    _reconnectDebounce[serverId] = Timer(const Duration(seconds: 5), () {
      _reconnectDebounce.remove(serverId);
      unawaited(_verifyServerEndpointsExhausted(serverId));
    });
  }

  Future<void> _verifyServerEndpointsExhausted(ServerId serverId) async {
    final client = _clients[serverId];
    if (client == null || !_endpointHealthChecks.add(serverId)) return;

    try {
      final health = await client.checkHealth();
      if (!identical(_clients[serverId], client)) return;

      if (client is JellyfinClient) {
        _jellyfinHealthByCompoundId[client.connection.id] = health;
      }

      if (health == HealthStatus.online) {
        _applyHealth(serverId, health);
        appLogger.d('Endpoint exhaustion not confirmed for $serverId; health probe succeeded');
        return;
      }

      _applyHealth(serverId, health);
      if (health == HealthStatus.authError || health == HealthStatus.accessDenied) return;

      final plexServer = _plexServers[serverId];
      final jellyfinClient = client is JellyfinClient ? client : null;
      if (plexServer == null && jellyfinClient == null) return;

      appLogger.i('Health probe confirmed $serverId offline, triggering reconnection');

      unawaited(
        _runServerTask(
          serverId,
          () => plexServer != null
              ? _reconnectServer(serverId, plexServer)
              : _reconnectJellyfinServer(serverId, jellyfinClient!),
        ),
      );
    } finally {
      _endpointHealthChecks.remove(serverId);
    }
  }

  void _onJellyfinEndpointsExhausted(String machineId, String compoundId) {
    if (!_isActiveJellyfin(machineId, compoundId)) {
      appLogger.d('Ignoring endpoint exhaustion from inactive Jellyfin client', error: compoundId);
      return;
    }
    _onServerEndpointsExhausted(ServerId(machineId));
  }

  @visibleForTesting
  Future<void> debugVerifyServerEndpointsExhaustedForTesting(ServerId serverId) =>
      _verifyServerEndpointsExhausted(serverId);

  @visibleForTesting
  void debugTriggerEndpointsExhaustedForTesting(ServerId serverId) => _onServerEndpointsExhausted(serverId);

  void disconnectAll() {
    unawaited(disconnectAllGracefully(drainTimeout: const Duration(seconds: 2)));
  }

  Future<void> disconnectAllGracefully({Duration drainTimeout = const Duration(seconds: 5)}) async {
    appLogger.i('Gracefully disconnecting all servers');
    final clients = _detachAllClients();
    await Future.wait(
      clients.map((client) => _closeClientGracefully(client, drainTimeout: drainTimeout)),
      eagerError: false,
    );
  }

  Set<MediaServerClient> _detachAllClients() {
    ++_profileRefreshEpoch;
    _profileRefreshGenerations.clear();
    _stopNetworkMonitoring();
    for (final timer in _reconnectDebounce.values) {
      timer.cancel();
    }
    _reconnectDebounce.clear();
    for (final timer in _relayEscapeTimers.values) {
      timer.cancel();
    }
    _relayEscapeTimers.clear();
    _relayEscapeAttempts.clear();
    _activeHealthCheck = null;
    _activeReconnect = null;
    final clients = <MediaServerClient>{..._clients.values, ..._jellyfinByCompoundId.values};
    _clients.clear();
    _jellyfinByCompoundId.clear();
    _activeJellyfinMachine.clear();
    _jellyfinHealthByCompoundId.clear();
    _plexServers.clear();
    _serverStatus.clear();
    _refusedServers.clear();
    _clientIdByServer.clear();
    _plexAccountByServer.clear();
    _plexScopeByServer.clear();
    _plexServerListRefreshStartedAt.clear();
    _activeOptimizations.clear();
    if (!_statusController.isClosed) {
      _statusController.add({});
    }
    return clients;
  }

  Future<void> shutdown({Duration drainTimeout = const Duration(seconds: 5)}) async {
    if (!_statusController.isClosed) unawaited(_statusController.close());
    if (!_connectProgressController.isClosed) unawaited(_connectProgressController.close());
    if (!_visibilityController.isClosed) unawaited(_visibilityController.close());
    await disconnectAllGracefully(drainTimeout: drainTimeout);
  }

  void dispose() {
    disconnectAll();
    if (!_statusController.isClosed) {
      _statusController.close();
    }
    if (!_connectProgressController.isClosed) {
      _connectProgressController.close();
    }
    if (!_visibilityController.isClosed) {
      _visibilityController.close();
    }
  }
}
