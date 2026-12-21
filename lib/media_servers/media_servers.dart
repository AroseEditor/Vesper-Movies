
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import 'models/connection.dart';
import 'media/media_server_exceptions.dart';
import 'media/ids.dart';
import 'media/media_backend.dart';
import 'media/media_browser_dialect.dart';
import 'media/media_server_client.dart';
import 'models/plex/plex_config.dart';
import 'models/plex/plex_home_user.dart';
import 'services/jellyfin_auth_header.dart';
import 'services/jellyfin_auth_service.dart';
import 'services/jellyfin_client.dart';
import 'services/jellyfin_endpoint_discovery.dart';
import 'services/jellyfin_lan_discovery_service.dart';
import 'services/plex_auth_service.dart';
import 'services/plex_client.dart';
import 'utils/active_client_scope.dart';
import 'utils/device_identity.dart';

export 'media/media_backend.dart' show MediaBackend;
export 'media/media_browser_dialect.dart' show MediaBrowserDialect;
export 'models/plex/plex_home_user.dart' show PlexHomeUser;
export 'services/jellyfin_lan_discovery_service.dart' show DiscoveredJellyfinServer;


sealed class ServerAccount {
  String get id;
  MediaBackend get backend;
  DateTime get createdAt;

  String get who;

  String? get avatar;

  Map<String, Object?> toJson();

  static ServerAccount? fromJson(Map<String, Object?> j) {
    final id = j['id'] as String?;
    final backend = MediaBackend.values.where((b) => b.name == j['backend']).firstOrNull;
    final config = j['config'];
    if (id == null || backend == null || config is! Map) return null;
    final created = DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now();
    final json = config.cast<String, Object?>();
    if (backend == MediaBackend.plex) {
      return PlexAccount(
        PlexAccountConnection.fromConfigJson(id: id, json: json, createdAt: created),
        profileToken: j['profileToken'] as String?,
        avatar: j['avatar'] as String?,
        userId: j['userId'] as String?,
      );
    }
    return JellyfinAccount(
      JellyfinConnection.fromConfigJson(
        id: id,
        json: json,
        createdAt: created,
        dialect: backend == MediaBackend.emby ? MediaBrowserDialect.emby : MediaBrowserDialect.jellyfin,
      ),
    );
  }
}

class PlexAccount extends ServerAccount {
  PlexAccount(this.conn, {this.profileToken, this.avatar, this.userId});
  final PlexAccountConnection conn;

  String? userId;

  static String? userIdIn(Map<String, dynamic> info) => switch (info['uuid'] ?? info['id']) {
    final String v when v.trim().isNotEmpty => v.trim(),
    final num v => '$v',
    _ => null,
  };

  final String? profileToken;

  @override
  final String? avatar;

  @override
  String get id => conn.id;
  @override
  MediaBackend get backend => MediaBackend.plex;
  @override
  DateTime get createdAt => conn.createdAt;
  @override
  String get who => conn.activeProfile?.displayName ?? conn.accountLabel;

  String get token => profileToken ?? conn.accountToken;

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'backend': backend.name,
    'createdAt': createdAt.toIso8601String(),
    'config': conn.toConfigJson(),
    'profileToken': ?profileToken,
    'avatar': ?avatar,
    'userId': ?userId,
  };
}

class JellyfinAccount extends ServerAccount {
  JellyfinAccount(this.conn);
  final JellyfinConnection conn;

  @override
  String get id => conn.id;
  @override
  MediaBackend get backend => conn.kind;
  @override
  DateTime get createdAt => conn.createdAt;
  @override
  String get who => conn.userName;
  @override
  String? get avatar {
    final tag = conn.primaryImageTag;
    if (tag == null) return null;
    final prefix = conn.dialect == MediaBrowserDialect.emby ? '/emby' : '';
    return '${conn.baseUrl}$prefix/Users/${conn.userId}/Images/Primary?tag=$tag&quality=90&maxWidth=200';
  }

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'backend': backend.name,
    'createdAt': createdAt.toIso8601String(),
    'config': conn.toConfigJson(),
  };
}

class MediaServer {
  MediaServer._(this.account, this.serverId, this.name, {this.plex});
  final ServerAccount account;
  final ServerId serverId;
  final String name;

  final PlexServer? plex;

  MediaBackend get backend => account.backend;

  String get key => '${account.id}/$serverId';

  String get product => switch (backend) {
    MediaBackend.plex => 'Plex',
    MediaBackend.emby => 'Emby',
    _ => 'Jellyfin',
  };

  bool get shared => plex != null && !plex!.owned;
}


class MediaServers extends ChangeNotifier {
  MediaServers._();
  static final instance = MediaServers._();

  static const _storage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _key = 'vyse.mediaServers.v1';

  final List<ServerAccount> _accounts = [];
  List<ServerAccount> get accounts => List.unmodifiable(_accounts);

  List<MediaServer> get servers => [
    for (final a in _accounts)
      ...switch (a) {
        PlexAccount() => [
          for (final s in a.conn.servers) MediaServer._(a, ServerId(s.clientIdentifier), s.name, plex: s),
        ],
        JellyfinAccount() => [
          MediaServer._(a, ServerId(a.conn.serverMachineId.isEmpty ? a.conn.id : a.conn.serverMachineId), a.conn.serverName),
        ],
      },
  ];

  String? _selectedKey;

  MediaServer? get selected {
    final all = servers;
    return all.where((s) => s.key == _selectedKey).firstOrNull ?? all.firstOrNull;
  }

  void select(MediaServer s) {
    if (s.key == _selectedKey) return;
    _selectedKey = s.key;
    notifyListeners();
    unawaited(_save());
  }

  bool _loaded = false;
  bool get loaded => _loaded;
  Future<void>? _loading;

  Future<void> load() => _loading ??= () async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        for (final a in (j['accounts'] as List? ?? const [])) {
          if (a is! Map) continue;
          final acc = ServerAccount.fromJson(a.cast<String, Object?>());
          if (acc != null) _accounts.add(acc);
        }
        _selectedKey = j['selected'] as String?;
        _deviceId = j['deviceId'] as String?;
      }
    } catch (e) {
      debugPrint('MediaServers: could not read saved servers: $e');
    }
    _loaded = true;
    notifyListeners();
  }();

  Future<void> _save() async {
    try {
      await _storage.write(
        key: _key,
        value: jsonEncode({'accounts': [for (final a in _accounts) a.toJson()], 'selected': _selectedKey, 'deviceId': ?_deviceId}),
      );
    } catch (e) {
      debugPrint('MediaServers: could not save servers: $e');
    }
  }

  String? _deviceId;

  Future<String> deviceId() async {
    await load();
    final existing = _deviceId;
    if (existing != null) return existing;
    final id = _deviceId = const Uuid().v4();
    await _save();
    return id;
  }

  Future<void> add(ServerAccount account) async {
    final i = _accounts.indexWhere((a) => a.id == account.id || _sameLogin(a, account));
    if (i >= 0) {
      _forget(_accounts[i]);
      _accounts[i] = account;
    } else {
      _accounts.add(account);
    }
    final first = servers.where((s) => s.account.id == account.id).firstOrNull;
    if (first != null) _selectedKey = first.key;
    notifyListeners();
    await _save();
  }

  bool _sameLogin(ServerAccount a, ServerAccount b) => switch ((a, b)) {
    (PlexAccount a, PlexAccount b) => a.conn.accountToken == b.conn.accountToken || (a.userId != null && a.userId == b.userId),
    (JellyfinAccount a, JellyfinAccount b) => a.conn.serverMachineId == b.conn.serverMachineId && a.conn.userId == b.conn.userId,
    _ => false,
  };

  Future<void> remove(ServerAccount account) async {
    final clients = [
      for (final e in _clients.entries)
        if (e.key.startsWith('${account.id}/')) e.value,
    ];
    _forget(account);
    _accounts.removeWhere((a) => a.id == account.id);
    notifyListeners();
    await _save();
    for (final f in clients) {
      unawaited(f.then<void>((c) async {
        if (c case final GracefullyCloseable g) {
          await g.closeGracefully();
        } else {
          c.close();
        }
      }).catchError((Object _) {}));
    }
  }

  Future<void> _identifyPlex(PlexAuthService auth, PlexAccount fresh) async {
    if (fresh.userId == null) return;
    for (final a in _accounts.whereType<PlexAccount>().where((a) => a.userId == null).toList()) {
      try {
        a.userId = PlexAccount.userIdIn(await auth.getUserInfo(a.conn.accountToken));
      } catch (_) {
        if (a.conn.accountLabel == fresh.conn.accountLabel && a.conn.accountLabel != PlexSignIn.noName) a.userId = fresh.userId;
      }
    }
  }


  final Map<String, Future<MediaServerClient>> _clients = {};

  Future<MediaServerClient> client(MediaServer s) {
    final f = _clients[s.key] ??= _connect(s);
    f.catchError((Object _) {
      if (identical(_clients[s.key], f)) _clients.remove(s.key);
      return f;
    }).ignore();
    return f;
  }

  void reconnect(MediaServer s) => _clients.remove(s.key);

  void _forget(ServerAccount a) => _clients.removeWhere((k, _) => k.startsWith('${a.id}/'));

  Future<MediaServerClient> _connect(MediaServer s) async {
    final a = s.account;
    switch (a) {
      case JellyfinAccount():
        return JellyfinClient.create(a.conn);
      case PlexAccount():
        final server = s.plex!;
        final clientId = a.conn.clientIdentifier;
        final PlexConnection best;
        try {
          best = await server.findBestWorkingConnection(clientIdentifier: clientId).first.timeout(const Duration(seconds: 30));
        } on StateError {
          throw const MediaServerUrlException("Couldn't reach this server. Is it on?");
        } on TimeoutException {
          throw const MediaServerUrlException("Couldn't reach this server. Is it on?");
        }
        final config = await PlexConfig.create(
          baseUrl: best.uri,
          token: server.accessToken,
          clientIdentifier: clientId,
          languageCode: 'en',
        );
        final client = await PlexClient.create(
          config,
          serverId: s.serverId,
          profileScopeId: buildPlexProfileScopeId(serverId: s.serverId, profileId: a.conn.activeProfile?.uuid ?? 'main'),
          serverName: server.name,
          prioritizedEndpoints: server.prioritizedEndpointUrls(preferredFirst: best.uri),
        );
        client
          ..plexAccountId = a.id
          ..plexAccountToken = a.token;
        return client;
    }
  }


  Future<List<PlexHomeUser>> plexProfiles(PlexAccount a) async {
    final auth = await PlexAuthService.create(clientIdentifier: a.conn.clientIdentifier);
    try {
      return (await auth.getHomeUsers(a.conn.accountToken)).users;
    } on MediaServerException {
      return const [];
    }
  }

  Future<void> switchPlexProfile(PlexAccount a, PlexHomeUser user, {String? pin}) async {
    final auth = await PlexAuthService.create(clientIdentifier: a.conn.clientIdentifier);
    final token = await auth.switchToUser(user.uuid, a.conn.accountToken, pin: pin);
    final servers = await auth.fetchServers(token);
    await add(
      PlexAccount(
        a.conn.copyWith(activeProfile: user, servers: servers, lastAuthenticatedAt: DateTime.now()),
        profileToken: token,
        avatar: user.thumb.isEmpty ? a.avatar : user.thumb,
        userId: a.userId,
      ),
    );
  }

  Future<void> refreshPlex(PlexAccount a) async {
    final auth = await PlexAuthService.create(clientIdentifier: a.conn.clientIdentifier);
    final servers = await auth.fetchServers(a.token);
    await add(PlexAccount(a.conn.copyWith(servers: servers), profileToken: a.profileToken, avatar: a.avatar, userId: a.userId));
  }
}

String serverError(Object e) {
  if (e is MediaServerException) return e.display ?? e.message;
  if (e is TimeoutException) return 'The server took too long to answer';
  if (e is StateError) return e.message;
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Connection refused') || s.contains('host lookup')) {
    return "Couldn't reach the server";
  }
  return s.replaceFirst(RegExp(r'^[A-Za-z]*(Exception|Error): ?'), '');
}


class PlexSignIn {
  PlexSignIn._(this._auth, this._pinId, this.url);
  final PlexAuthService _auth;
  final int _pinId;

  final String url;

  static const noName = 'Plex';

  static Future<PlexSignIn> start() async {
    final auth = await PlexAuthService.create(clientIdentifier: await MediaServers.instance.deviceId());
    final pin = await auth.createPin();
    return PlexSignIn._(auth, (pin['id'] as num).toInt(), auth.getAuthUrl(pin['code'] as String));
  }

  Future<PlexAccount?> wait({bool Function()? cancelled}) async {
    final token = await _auth.pollPinUntilClaimed(_pinId, timeout: const Duration(minutes: 10), shouldCancel: cancelled);
    if (token == null || (cancelled?.call() ?? false)) return null;
    final results = await Future.wait([
      _auth.fetchServers(token),
      _auth.getUserInfo(token).catchError((Object _) => <String, dynamic>{}),
    ]);
    final servers = results[0] as List<PlexServer>;
    final info = results[1] as Map<String, dynamic>;
    String? pick(String k) => switch (info[k]) {
      final String v when v.trim().isNotEmpty => v.trim(),
      _ => null,
    };
    final account = PlexAccount(
      PlexAccountConnection(
        id: const Uuid().v4(),
        accountToken: token,
        clientIdentifier: _auth.clientIdentifier,
        accountLabel: pick('friendlyName') ?? pick('title') ?? pick('username') ?? noName,
        servers: servers,
        createdAt: DateTime.now(),
        lastAuthenticatedAt: DateTime.now(),
      ),
      avatar: pick('thumb'),
      userId: PlexAccount.userIdIn(info),
    );
    await MediaServers.instance._identifyPlex(_auth, account);
    await MediaServers.instance.add(account);
    return account;
  }
}

class JellyfinSignIn {
  JellyfinSignIn(this.dialect);

  MediaBrowserDialect dialect;

  JellyfinEndpointRaceResult? _endpoint;
  JellyfinServerInfo? get server => _endpoint?.serverInfo;
  bool quickConnect = false;

  Future<JellyfinConnectionAuthService> _auth() async {
    final identity = await DeviceIdentityService.resolve();
    final version = await PackageInfo.fromPlatform().then((p) => p.version, onError: (Object _) => '1.0.0');
    return JellyfinConnectionAuthService(
      clientName: jellyfinClientName(identity),
      clientVersion: version,
      deviceName: jellyfinDeviceName(identity),
      dialect: dialect,
    );
  }

  Future<String> _deviceId() => MediaServers.instance.deviceId();

  Future<JellyfinServerInfo> find(String address) async {
    final input = JellyfinEndpointDiscovery.buildUserInputCandidates([address.trim()], dialect: dialect);
    if (input.probeBaseUrls.isEmpty) throw const MediaServerUrlException("That doesn't look like a server address");
    final auth = await _auth();
    final endpoint = await auth.raceEndpoints(
      input.probeBaseUrls,
      baseUrlsToPersist: input.explicitBaseUrls,
      baseUrlValidationGroups: input.validationBaseUrlGroups,
    );
    _endpoint = endpoint;
    dialect = endpoint.serverInfo.dialect ?? dialect;
    quickConnect = dialect.supportsQuickConnect && await (await _auth()).isQuickConnectEnabled(endpoint.activeBaseUrl);
    return endpoint.serverInfo;
  }

  Future<JellyfinAccount> login(String username, String password) async {
    final endpoint = _endpoint!;
    final conn = await (await _auth()).authenticateByName(
      baseUrl: endpoint.activeBaseUrl,
      baseUrls: endpoint.baseUrls,
      username: username.trim(),
      password: password,
      deviceId: await _deviceId(),
      serverInfo: endpoint.serverInfo,
    );
    final account = JellyfinAccount(conn);
    await MediaServers.instance.add(account);
    return account;
  }

  Future<({String code, String secret})> startQuickConnect() async {
    final i = await (await _auth()).initiateQuickConnect(baseUrl: _endpoint!.activeBaseUrl, deviceId: await _deviceId());
    return (code: i.code, secret: i.secret);
  }

  Future<JellyfinAccount?> waitQuickConnect(String secret, {bool Function()? cancelled}) async {
    final endpoint = _endpoint!;
    final conn = await (await _auth()).authenticateByQuickConnect(
      baseUrl: endpoint.activeBaseUrl,
      baseUrls: endpoint.baseUrls,
      secret: secret,
      deviceId: await _deviceId(),
      serverInfo: endpoint.serverInfo,
      shouldCancel: cancelled,
    );
    if (conn == null) return null;
    final account = JellyfinAccount(conn);
    await MediaServers.instance.add(account);
    return account;
  }

  static Future<List<DiscoveredJellyfinServer>> discover() async {
    final service = JellyfinLanDiscoveryService();
    final found = await Future.wait([
      for (final d in MediaBrowserDialect.values)
        service.discover(dialect: d, responseWindow: const Duration(milliseconds: 1500)).catchError((Object _) => <DiscoveredJellyfinServer>[]),
    ]);
    final seen = <String>{};
    return [for (final list in found) ...list.where((s) => seen.add(s.id))];
  }
}
