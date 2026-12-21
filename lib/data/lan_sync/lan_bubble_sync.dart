import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logs/app_logger.dart';
import '../../media_servers/utils/udp_broadcast_sockets.dart';
import '../sync/sync_source.dart' show SyncSource;
import '../profiles/profiles.dart' show Profiles;
import 'lan_sync_models.dart';

typedef LanRouteHandler = Future<void> Function(
  HttpRequest request,
  List<int> bodyBytes,
  String senderDeviceId,
);

class LanVerifiedRequest {
  const LanVerifiedRequest({
    required this.deviceId,
    required this.tsMs,
    required this.nonce,
  });

  final String deviceId;
  final int tsMs;
  final String nonce;
}

class _LedgerEntry {
  const _LedgerEntry({
    required this.hash,
    required this.updatedMs,
    required this.lamport,
    required this.deviceId,
    required this.deleted,
  });

  final int hash;
  final int updatedMs;
  final int lamport;
  final String deviceId;
  final bool deleted;

  Map<String, Object?> toJson() => {
    'h': hash,
    'u': updatedMs,
    'l': lamport,
    'dev': deviceId,
    if (deleted) 'del': true,
  };

  static _LedgerEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return _LedgerEntry(
      hash: (raw['h'] as num?)?.toInt() ?? 0,
      updatedMs: (raw['u'] as num?)?.toInt() ?? 0,
      lamport: (raw['l'] as num?)?.toInt() ?? 0,
      deviceId: '${raw['dev'] ?? ''}',
      deleted: raw['del'] == true,
    );
  }
}

class LanBubbleNode {
  LanBubbleNode({
    SharedPreferences? prefs,
    bool enableUdp = true,
    InternetAddress? bindAddress,
    int? discoveryPort,
    String Function()? activeProfileProvider,
    LanDeviceIdentity? initialIdentity,
  }) : _prefsOverride = prefs,
       _enableUdp = enableUdp,
       _bindAddress = bindAddress ?? InternetAddress.anyIPv4,
       _discoveryPort = discoveryPort ?? defaultDiscoveryPort,
       _activeProfileProvider = activeProfileProvider ?? _defaultProfileId,
       _initialIdentity = initialIdentity;

  static const int defaultDiscoveryPort = 47831;
  static const int defaultHttpPort = 47832;
  static const Duration _tombstoneTtl = Duration(days: 30);

  static String _defaultProfileId() => Profiles.active.value ?? 'default';

  final SharedPreferences? _prefsOverride;
  final bool _enableUdp;
  final InternetAddress _bindAddress;
  final int _discoveryPort;
  final String Function() _activeProfileProvider;
  final LanDeviceIdentity? _initialIdentity;

  SharedPreferences? _prefs;
  final _sources = <String, SyncSource>{};
  final _sourceListeners = <String, VoidCallback>{};
  final _customRoutes = <String, LanRouteHandler>{};
  final _seenNonces = <String, int>{};

  final _ledger = <String, Map<String, Map<String, _LedgerEntry>>>{};

  final _deviceCursors = <String, Map<String, Map<String, Map<String, Object?>>>>{};

  final _peerWatermarks = <String, int>{};
  final _gossipProbing = <String>{};

  HttpServer? _server;
  UdpBroadcastSocketSet? _udp;
  Timer? _beaconTimer;
  Timer? _pollTimer;
  Timer? _saveTimer;
  final _debounceTimers = <String, Timer>{};
  final _syncInFlight = <String, Future<void>>{};

  bool _initialized = false;
  bool _paused = false;
  bool _applyingRemote = false;
  int _lamport = 0;
  Map<String, dynamic>? _localStatus;

  final identity = ValueNotifier<LanDeviceIdentity>(
    const LanDeviceIdentity(deviceId: '', deviceName: 'Vesper Movies Device', platform: 'unknown'),
  );
  final config = ValueNotifier<LanBubbleConfig>(const LanBubbleConfig());
  final peers = ValueNotifier<List<LanPeerInfo>>(const []);
  final nearbyBubbles = ValueNotifier<List<NearbyBubbleBeacon>>(const []);
  final nearbyUnpairedDevices = ValueNotifier<List<UnpairedLanDevice>>(const []);
  final activePairPin = ValueNotifier<LanPairPinSession?>(null);
  final pendingPairOffer = ValueNotifier<PendingBubbleOffer?>(null);
  final activeWebPair = ValueNotifier<WebPairSession?>(null);
  final status = ValueNotifier<String>('Disabled');
  final lastSyncMs = ValueNotifier<int>(0);
  final cursorsRevision = ValueNotifier<int>(0);

  int get httpPort => _server?.port ?? 0;
  int get lamport => _lamport;
  bool get isListening => _server != null && config.value.enabled;
  bool get isRunning => _server != null && config.value.enabled && config.value.paired;
  String get currentProfileId => _activeProfileProvider();
  List<SyncSource> get attachedSources => _sources.values.toList(growable: false);

  Map<String, Map<String, Object?>> deviceCursorsFor(String mediaKey, {String? profileId}) {
    final pid = profileId ?? currentProfileId;
    final m = _deviceCursors[pid]?[mediaKey];
    if (m == null) return const {};
    return {for (final e in m.entries) e.key: Map<String, Object?>.from(e.value)};
  }

  Future<void> initialize(List<SyncSource> sources, {int? overridePort}) async {
    _prefs = _prefsOverride ?? await SharedPreferences.getInstance();
    _loadPersisted(overridePort: overridePort);
    attachSources(sources);
    _initialized = true;
    await _syncLifecycle();
  }

  void attachSources(List<SyncSource> sources) {
    for (final s in sources) {
      _sources[s.kind] = s;
      if (!_sourceListeners.containsKey(s.kind)) {
        void cb() => _onLocalSourceChanged(s.kind);
        _sourceListeners[s.kind] = cb;
        s.changes.addListener(cb);
      }
    }
  }

  void registerRoute(String path, LanRouteHandler handler) {
    _customRoutes[path] = handler;
  }

  void unregisterRoute(String path) => _customRoutes.remove(path);

  void _loadPersisted({int? overridePort}) {
    final p = _prefs!;
    final savedIdentity = _initialIdentity ?? _readIdentity(p);
    identity.value = savedIdentity;
    if (_initialIdentity == null) {
      p.setString('device.lan.identity', json.encode(savedIdentity.toJson()));
    }

    var cfg = const LanBubbleConfig();
    try {
      final raw = p.getString('device.lan.bubble');
      if (raw != null && raw.isNotEmpty) {
        cfg = LanBubbleConfig.fromJson(json.decode(raw));
      }
    } catch (_) {}
    if (overridePort != null) cfg = cfg.copyWith(preferredPort: overridePort);
    config.value = cfg;

    _lamport = p.getInt('device.lan.lamport') ?? 0;
    _loadLedger(p);
    _loadCursors(p);
  }

  LanDeviceIdentity _readIdentity(SharedPreferences p) {
    try {
      final raw = p.getString('device.lan.identity');
      if (raw != null && raw.isNotEmpty) {
        final parsed = LanDeviceIdentity.fromJson(json.decode(raw));
        if (parsed != null) return parsed;
      }
    } catch (_) {}
    final platform = kIsWeb ? 'web' : Platform.operatingSystem;
    final host = kIsWeb ? 'Vesper Movies' : (Platform.localHostname.trim().isNotEmpty ? Platform.localHostname.trim() : 'Vesper Movies $platform');
    return LanDeviceIdentity(
      deviceId: LanSyncCrypto.generateDeviceId(),
      deviceName: host,
      platform: platform,
    );
  }

  void _loadLedger(SharedPreferences p) {
    _ledger.clear();
    try {
      final raw = p.getString('device.lan.ledger');
      if (raw == null || raw.isEmpty) return;
      final decoded = json.decode(raw) as Map<String, dynamic>;
      final cutoff = DateTime.now().millisecondsSinceEpoch - _tombstoneTtl.inMilliseconds;
      for (final prof in decoded.entries) {
        final byKind = <String, Map<String, _LedgerEntry>>{};
        if (prof.value is Map) {
          for (final kind in (prof.value as Map).entries) {
            final byKey = <String, _LedgerEntry>{};
            if (kind.value is Map) {
              for (final item in (kind.value as Map).entries) {
                final entry = _LedgerEntry.fromJson(item.value);
                if (entry == null) continue;
                if (entry.deleted && entry.updatedMs > 0 && entry.updatedMs < cutoff) continue;
                byKey['${item.key}'] = entry;
              }
            }
            if (byKey.isNotEmpty) byKind['${kind.key}'] = byKey;
          }
        }
        if (byKind.isNotEmpty) _ledger[prof.key] = byKind;
      }
    } catch (_) {}
  }

  void _loadCursors(SharedPreferences p) {
    _deviceCursors.clear();
    try {
      final raw = p.getString('device.lan.cursors');
      if (raw == null || raw.isEmpty) return;
      final decoded = json.decode(raw) as Map<String, dynamic>;
      for (final prof in decoded.entries) {
        final byMedia = <String, Map<String, Map<String, Object?>>>{};
        if (prof.value is Map) {
          for (final media in (prof.value as Map).entries) {
            final byDev = <String, Map<String, Object?>>{};
            if (media.value is Map) {
              for (final dev in (media.value as Map).entries) {
                if (dev.value is Map) {
                  byDev['${dev.key}'] = Map<String, Object?>.from(dev.value as Map);
                }
              }
            }
            if (byDev.isNotEmpty) byMedia['${media.key}'] = byDev;
          }
        }
        if (byMedia.isNotEmpty) _deviceCursors[prof.key] = byMedia;
      }
    } catch (_) {}
  }

  void _scheduleSaveState() {
    final p = _prefs;
    if (p == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () => _saveStateNow());
  }

  Future<void> _saveStateNow() async {
    final p = _prefs;
    if (p == null) return;
    await p.setInt('device.lan.lamport', _lamport);
    await p.setString(
      'device.lan.ledger',
      json.encode({
        for (final prof in _ledger.entries)
          prof.key: {
            for (final kind in prof.value.entries)
              kind.key: {for (final e in kind.value.entries) e.key: e.value.toJson()},
          },
      }),
    );
    await p.setString('device.lan.cursors', json.encode(_deviceCursors));
  }

  void _saveConfig(LanBubbleConfig next) {
    config.value = next;
    _prefs?.setString('device.lan.bubble', json.encode(next.toJson()));
  }

  Future<void> setDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final next = identity.value.copyWith(deviceName: trimmed);
    identity.value = next;
    await _prefs?.setString('device.lan.identity', json.encode(next.toJson()));
    _broadcastBeacon();
  }

  Future<LanPairingToken> createBubble({bool enable = true, int? preferredPort}) async {
    final secret = LanSyncCrypto.generateSecretHex();
    final bubbleId = LanSyncCrypto.deriveBubbleId(secret);
    final next = config.value.copyWith(
      enabled: enable,
      bubbleId: bubbleId,
      secretHex: secret,
      pairedAtMs: DateTime.now().millisecondsSinceEpoch,
      preferredPort: preferredPort,
    );
    _peerWatermarks.clear();
    _saveConfig(next);
    await _syncLifecycle();
    await _captureLocalDiffs(currentProfileId);
    final host = _bindAddress.isLoopback ? _bindAddress.address : await firstLocalIPv4();
    return LanPairingToken(
      bubbleId: bubbleId,
      secretHex: secret,
      host: host,
      port: httpPort > 0 ? httpPort : next.preferredPort,
      deviceName: identity.value.deviceName,
    );
  }

  Future<void> joinBubble(LanPairingToken token, {bool enable = true}) async {
    final manual = [...config.value.manualPeers];
    if (token.host != null && token.host!.isNotEmpty) {
      final ep = '${token.host}:${token.port ?? defaultHttpPort}';
      if (!manual.contains(ep)) manual.add(ep);
    }
    pendingPairOffer.value = null;
    activeWebPair.value = null;
    nearbyBubbles.value = const [];
    _peerWatermarks.clear();
    _saveConfig(
      config.value.copyWith(
        enabled: enable,
        bubbleId: token.bubbleId,
        secretHex: token.secretHex,
        pairedAtMs: DateTime.now().millisecondsSinceEpoch,
        manualPeers: manual,
      ),
    );
    await _syncLifecycle();
    await _captureLocalDiffs(currentProfileId);
    if (isRunning) {
      unawaited(syncAllPeers());
    }
  }

  Future<String?> handleDeepLinkUri(String raw) async {
    final token = LanPairingToken.parse(raw);
    if (token == null) return null;
    await joinBubble(token);
    return token.bubbleId;
  }

  Future<String> pairFromScannedQr(String raw) async {
    final clean = raw.trim();
    if (clean.isEmpty) throw const FormatException('Scanned QR code is empty');
    final direct = LanPairingToken.parse(clean);
    if (direct != null) {
      await joinBubble(direct);
      return 'Joined Bubble ${direct.bubbleId}';
    }
    final uri = Uri.tryParse(clean);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty) {
      final port = uri.hasPort ? uri.port : defaultHttpPort;
      final code = (uri.queryParameters['c'] ?? uri.queryParameters['code'] ?? '').replaceAll(RegExp(r'\s+'), '');
      if (uri.path == '/join' && RegExp(r'^\d{6}$').hasMatch(code)) {
        await joinWithPin(host: uri.host, port: port, pin: code);
        return 'Joined Bubble ${config.value.bubbleId}';
      }
      if (uri.path == '/pair' && RegExp(r'^\d{6}$').hasMatch(code)) {
        if (!config.value.paired) {
          throw StateError('Create or join a bubble on this device first before pairing a TV.');
        }
        final token = await buildInviteToken();
        if (token == null) throw StateError('Invite token unavailable');
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
        try {
          final req = await client
              .postUrl(Uri.parse('${uri.scheme}://${uri.host}:$port/pair'))
              .timeout(const Duration(seconds: 6));
          req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
          req.write(Uri(queryParameters: {'c': code, 'token': token.encode()}).query);
          final res = await req.close().timeout(const Duration(seconds: 8));
          await res.drain<void>();
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw HttpException('Pairing rejected (${res.statusCode})');
          }
          return 'Connected ${uri.host} to Bubble ${token.bubbleId}';
        } finally {
          client.close(force: true);
        }
      }
    }
    throw const FormatException('Unrecognized Vesper Movies QR code');
  }

  Future<LanPairPinSession> openPairPinWindow({Duration ttl = const Duration(minutes: 3)}) async {
    if (!config.value.paired) {
      throw StateError('Create or join a household bubble first');
    }
    if (!config.value.enabled) {
      await setEnabled(true);
    }
    final token = await buildInviteToken();
    if (token == null) throw StateError('Invite token unavailable');
    final session = LanPairPinSession(
      pin: LanSyncCrypto.generateDigits(6),
      token: token,
      expiresAtMs: DateTime.now().add(ttl).millisecondsSinceEpoch,
    );
    activePairPin.value = session;
    _broadcastBeacon();
    return session;
  }

  void closePairPinWindow() {
    if (activePairPin.value == null) return;
    activePairPin.value = null;
    _broadcastBeacon();
  }

  Future<void> joinWithPin({required String host, required int port, required String pin}) async {
    final cleanHost = host.trim();
    final cleanPin = pin.replaceAll(RegExp(r'\s+'), '');
    if (cleanHost.isEmpty) throw const FormatException('Peer host is empty');
    if (!RegExp(r'^\d{6}$').hasMatch(cleanPin)) {
      throw const FormatException('Enter the 6-digit numeric pairing code');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .postUrl(Uri.parse('http://$cleanHost:$port/v1/pair/claim'))
          .timeout(const Duration(seconds: 6));
      req.headers.contentType = ContentType.json;
      final id = identity.value;
      req.write(
        json.encode({
          'pin': cleanPin,
          'deviceId': id.deviceId,
          'deviceName': id.deviceName,
          'platform': id.platform,
          if (httpPort > 0) 'httpPort': httpPort,
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await utf8.decoder.bind(res).join();
      final decoded = json.decode(body);
      if (res.statusCode != 200) {
        final msg = decoded is Map ? '${decoded['error'] ?? 'Pairing rejected (${res.statusCode})'}' : 'Pairing failed';
        throw HttpException(msg);
      }
      if (decoded is! Map || decoded['token'] is! String) {
        throw const FormatException('Malformed pairing response');
      }
      var parsed = LanPairingToken.parse(decoded['token'] as String);
      if (parsed == null) throw const FormatException('Invalid invite returned by peer');
      if (parsed.host == null || parsed.host!.isEmpty) {
        parsed = LanPairingToken(
          bubbleId: parsed.bubbleId,
          secretHex: parsed.secretHex,
          host: cleanHost,
          port: port,
          deviceName: parsed.deviceName,
        );
      }
      await joinBubble(parsed);
      _ingestGossipPeers(decoded['peers']);
    } finally {
      client.close(force: true);
    }
  }

  Future<String> sendPairOfferToDevice(UnpairedLanDevice target) async {
    if (!config.value.paired) throw StateError('Create or join a bubble first');
    final token = await buildInviteToken();
    if (token == null) throw StateError('Invite token unavailable');
    final confirmCode = LanSyncCrypto.generateDigits(4);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client
          .postUrl(Uri.parse('http://${target.host}:${target.port}/v1/pair/offer'))
          .timeout(const Duration(seconds: 5));
      req.headers.contentType = ContentType.json;
      final id = identity.value;
      req.write(
        json.encode({
          'senderDeviceId': id.deviceId,
          'senderDeviceName': id.deviceName,
          'senderPlatform': id.platform,
          'confirmCode': confirmCode,
          'token': token.encode(),
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode != 200) {
        final decoded = json.decode(body);
        final msg = decoded is Map ? '${decoded['error'] ?? 'Invite rejected'}' : 'Invite failed (${res.statusCode})';
        throw HttpException(msg);
      }
      return confirmCode;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> acceptPendingPairOffer() async {
    final offer = pendingPairOffer.value;
    if (offer == null) return false;
    pendingPairOffer.value = null;
    if (offer.isExpired(DateTime.now().millisecondsSinceEpoch)) return false;
    await joinBubble(offer.token);
    return true;
  }

  void declinePendingPairOffer() {
    pendingPairOffer.value = null;
  }

  Future<WebPairSession> openWebPairSession({Duration ttl = const Duration(minutes: 5)}) async {
    if (!config.value.enabled) {
      await setEnabled(true);
    } else if (_server == null) {
      await _syncLifecycle();
    }
    if (_server == null) throw StateError('Local pairing listener is unavailable');
    final host = _bindAddress.isLoopback ? _bindAddress.address : (await firstLocalIPv4() ?? '127.0.0.1');
    final code = LanSyncCrypto.generateDigits(6);
    final url = 'http://$host:${_server!.port}/pair?c=$code';
    final session = WebPairSession(
      code: code,
      url: url,
      expiresAtMs: DateTime.now().add(ttl).millisecondsSinceEpoch,
    );
    activeWebPair.value = session;
    return session;
  }

  void closeWebPairSession() {
    activeWebPair.value = null;
  }

  Future<LanPairingToken?> buildInviteToken() async {
    final cfg = config.value;
    if (!cfg.paired) return null;
    final host = _bindAddress.isLoopback ? _bindAddress.address : await firstLocalIPv4();
    return LanPairingToken(
      bubbleId: cfg.bubbleId,
      secretHex: cfg.secretHex,
      host: host,
      port: httpPort > 0 ? httpPort : cfg.preferredPort,
      deviceName: identity.value.deviceName,
    );
  }

  Future<void> setEnabled(bool enabled) async {
    if (_initialized && config.value.enabled == enabled && isListening == enabled) {
      if (isRunning) unawaited(syncAllPeers());
      return;
    }
    _saveConfig(config.value.copyWith(enabled: enabled));
    await _syncLifecycle();
    if (isRunning) unawaited(syncAllPeers());
  }

  Future<void> setAutoDiscovery(bool autoDiscovery) async {
    _saveConfig(config.value.copyWith(autoDiscovery: autoDiscovery));
    await _syncLifecycle();
  }

  bool isKindEnabled(String kind) => LanSyncCategories.isKindEnabled(kind, config.value.disabledCategories);

  Future<void> setCategoryEnabled(String categoryId, bool enabled) async {
    final disabled = {...config.value.disabledCategories};
    final changed = enabled ? disabled.remove(categoryId) : disabled.add(categoryId);
    if (!changed) return;
    _saveConfig(config.value.copyWith(disabledCategories: disabled));
    if (enabled && isRunning) {
      _peerWatermarks.clear();
      await _captureLocalDiffs(currentProfileId);
      unawaited(syncAllPeers());
    }
  }

  Future<void> applyBackupPreferences({
    Set<String>? disabledCategories,
    List<String>? manualPeers,
    bool? autoDiscovery,
    int? preferredPort,
  }) async {
    final cleanPeers = manualPeers == null
        ? null
        : [
            for (final raw in manualPeers)
              if (normalizeHostPort(raw) != null) normalizeHostPort(raw)!,
          ];
    _saveConfig(
      config.value.copyWith(
        disabledCategories: disabledCategories,
        manualPeers: cleanPeers,
        autoDiscovery: autoDiscovery,
        preferredPort: preferredPort != null && preferredPort > 0 && preferredPort <= 65535 ? preferredPort : null,
      ),
    );
    await _syncLifecycle();
    if (isRunning) unawaited(syncAllPeers());
  }

  Future<void> addManualPeer(String hostPort) async {
    final clean = normalizeHostPort(hostPort);
    if (clean == null) throw const FormatException('Enter host:port (for example 192.168.1.40:47832)');
    final manual = [...config.value.manualPeers];
    if (!manual.contains(clean)) {
      manual.add(clean);
      _saveConfig(config.value.copyWith(manualPeers: manual));
    }
    if (isRunning) {
      await _probeManualEndpoint(clean);
    }
  }

  Future<void> removeManualPeer(String hostPort) async {
    final manual = [...config.value.manualPeers]..remove(hostPort);
    _saveConfig(config.value.copyWith(manualPeers: manual));
    peers.value = peers.value.where((p) => !p.manual || p.endpoint != hostPort).toList();
  }

  Future<void> leaveBubble() async {
    _peerWatermarks.clear();
    peers.value = const [];
    _saveConfig(
      LanBubbleConfig(
        enabled: config.value.enabled,
        preferredPort: config.value.preferredPort,
      ),
    );
    await _syncLifecycle();
  }

  void pause() {
    _paused = true;
    for (final t in _debounceTimers.values) {
      t.cancel();
    }
    _debounceTimers.clear();
  }

  Future<void> resume() async {
    _paused = false;
    if (!_initialized) return;
    await _applyStagedProfileIfAny(currentProfileId);
    await _captureLocalDiffs(currentProfileId);
    if (isRunning) unawaited(syncAllPeers());
  }

  void updateLocalStatus(Map<String, dynamic>? nextStatus) {
    _localStatus = nextStatus == null ? null : Map<String, dynamic>.from(nextStatus);
    _broadcastBeacon();
  }

  Future<void> _syncLifecycle() async {
    await _stopNetwork();
    final cfg = config.value;
    if (!cfg.enabled) {
      status.value = 'Disabled';
      return;
    }
    try {
      try {
        _server = await HttpServer.bind(_bindAddress, cfg.preferredPort, shared: true);
      } catch (_) {
        _server = await HttpServer.bind(_bindAddress, 0, shared: true);
      }
      _server!.listen(_handleHttpRequest, onError: (Object e, StackTrace st) {
        appLogger.w('LanBubble HTTP server error', error: e, stackTrace: st);
      });
    } catch (e, st) {
      appLogger.w('LanBubble HTTP bind failed', error: e, stackTrace: st);
      status.value = 'LAN listener unavailable on this device';
      return;
    }

    if (_enableUdp && cfg.autoDiscovery) {
      await _startUdpDiscovery();
    }
    if (cfg.paired) {
      _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        if (isRunning) unawaited(_pollManualPeers());
      });
      if (cfg.manualPeers.isNotEmpty) {
        unawaited(_pollManualPeers());
      }
      status.value = 'Ready on port ${_server!.port}';
    } else {
      status.value = 'Ready to pair on port ${_server!.port}';
    }
  }

  Future<void> _stopNetwork() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    activePairPin.value = null;
    pendingPairOffer.value = null;
    activeWebPair.value = null;
    nearbyBubbles.value = const [];
    nearbyUnpairedDevices.value = const [];
    try {
      await _udp?.close();
    } catch (_) {}
    _udp = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
  }

  Future<void> _startUdpDiscovery() async {
    try {
      var sockets = await UdpBroadcastSockets.bind(port: _discoveryPort, includeAnyIpv4: true);
      if (sockets.isEmpty) {
        sockets = await UdpBroadcastSockets.bind(port: 0, includeAnyIpv4: true);
      }
      if (sockets.isEmpty) return;
      _udp = sockets;
      sockets.listen(_onDatagram, debugLabel: 'Vesper Movies LAN Bubble');
      _broadcastBeacon();
      _beaconTimer = Timer.periodic(const Duration(seconds: 5), (_) => _broadcastBeacon());
    } catch (e, st) {
      appLogger.w('LanBubble UDP discovery unavailable, falling back to manual peers', error: e, stackTrace: st);
    }
  }

  void _broadcastBeacon() {
    final udp = _udp;
    final srv = _server;
    final cfg = config.value;
    if (udp == null || srv == null || !cfg.enabled) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = identity.value;
    final Map<String, Object?> payload;
    if (cfg.paired) {
      final pin = activePairPin.value;
      final inviteOpen = pin != null && !pin.isExpired(now);
      payload = {
        'v': 1,
        'b': cfg.bubbleId,
        'd': id.deviceId,
        'n': id.deviceName,
        'p': id.platform,
        'hp': srv.port,
        'clk': _lamport,
        'ts': now,
        if (inviteOpen) 'inv': 1,
        if (_localStatus != null) 'st': _localStatus,
      };
    } else {
      payload = {
        'v': 1,
        'm': 'pair',
        'd': id.deviceId,
        'n': id.deviceName,
        'p': id.platform,
        'hp': srv.port,
        'ts': now,
      };
    }
    final msg = utf8.encode(json.encode(payload));
    udp.broadcastAll(msg, _discoveryPort);
  }

  void _onDatagram(Datagram d) {
    try {
      final raw = json.decode(utf8.decode(d.data));
      if (raw is! Map || raw['v'] != 1) return;
      final cfg = config.value;
      if (!cfg.enabled) return;
      final peerId = '${raw['d'] ?? ''}'.trim();
      if (peerId.isEmpty || peerId == identity.value.deviceId) return;
      final port = (raw['hp'] as num?)?.toInt() ?? 0;
      if (port <= 0 || port > 65535) return;
      final host = d.address.address;
      final now = DateTime.now().millisecondsSinceEpoch;
      final peerName = '${raw['n'] ?? 'Vesper Movies Device'}'.trim();
      final peerPlatform = '${raw['p'] ?? 'unknown'}'.trim();

      if (raw['m'] == 'pair') {
        _upsertUnpairedDevice(
          UnpairedLanDevice(
            deviceId: peerId,
            deviceName: peerName.isEmpty ? 'Vesper Movies Device' : peerName,
            platform: peerPlatform,
            host: host,
            port: port,
            lastSeenMs: now,
          ),
          now,
        );
        return;
      }

      final bubbleId = '${raw['b'] ?? ''}'.trim();
      if (bubbleId.isEmpty) return;

      if (!cfg.paired || bubbleId != cfg.bubbleId) {
        _upsertNearbyBubble(
          NearbyBubbleBeacon(
            bubbleId: bubbleId,
            deviceId: peerId,
            deviceName: peerName.isEmpty ? 'Vesper Movies Peer' : peerName,
            platform: peerPlatform,
            host: host,
            port: port,
            inviteOpen: raw['inv'] == 1,
            lastSeenMs: now,
          ),
          now,
        );
        return;
      }

      _removePairingCandidate(peerId);
      final peerTs = (raw['ts'] as num?)?.toInt() ?? now;
      final peerLamport = (raw['clk'] as num?)?.toInt() ?? 0;
      final statusMap = raw['st'] is Map ? Map<String, dynamic>.from(raw['st'] as Map) : null;
      final info = LanPeerInfo(
        deviceId: peerId,
        deviceName: peerName.isEmpty ? 'Vesper Movies Peer' : peerName,
        platform: peerPlatform,
        host: host,
        port: port,
        bubbleId: cfg.bubbleId,
        lamport: peerLamport,
        lastSeenMs: now,
        clockOffsetMs: peerTs - now,
        status: statusMap,
      );
      final shouldSync = _upsertPeer(info);
      if (shouldSync) {
        unawaited(syncWithPeer(info));
      }
    } catch (_) {}
  }

  void _upsertUnpairedDevice(UnpairedLanDevice dev, int now) {
    final list = nearbyUnpairedDevices.value.where((e) => e.deviceId != dev.deviceId && e.isOnline(now)).toList();
    list.add(dev);
    nearbyUnpairedDevices.value = list;
  }

  void _upsertNearbyBubble(NearbyBubbleBeacon beacon, int now) {
    final list = nearbyBubbles.value
        .where((e) => !(e.bubbleId == beacon.bubbleId && e.deviceId == beacon.deviceId) && e.isOnline(now))
        .toList();
    list.add(beacon);
    nearbyBubbles.value = list;
  }

  void _removePairingCandidate(String deviceId) {
    if (nearbyUnpairedDevices.value.any((e) => e.deviceId == deviceId)) {
      nearbyUnpairedDevices.value = nearbyUnpairedDevices.value.where((e) => e.deviceId != deviceId).toList();
    }
    if (nearbyBubbles.value.any((e) => e.deviceId == deviceId)) {
      nearbyBubbles.value = nearbyBubbles.value.where((e) => e.deviceId != deviceId).toList();
    }
  }

  bool _upsertPeer(LanPeerInfo info) {
    final list = [...peers.value];
    final idx = list.indexWhere((p) => p.deviceId == info.deviceId || (p.host == info.host && p.port == info.port));
    var triggerSync = false;
    if (idx < 0) {
      list.add(info);
      triggerSync = true;
    } else {
      final old = list[idx];
      if (old.endpoint != info.endpoint) {
        final cfg = config.value;
        if (cfg.manualPeers.contains(old.endpoint)) {
          final updated = [...cfg.manualPeers]..remove(old.endpoint);
          if (!updated.contains(info.endpoint)) updated.add(info.endpoint);
          _saveConfig(cfg.copyWith(manualPeers: updated));
        }
      }
      if (info.lamport > old.lamport || old.lastSyncedMs == 0) {
        triggerSync = true;
      }
      list[idx] = info.copyWith(
        lastSyncedMs: old.lastSyncedMs,
        manual: old.manual || info.manual,
      );
    }
    peers.value = list;
    return triggerSync;
  }

  Future<void> _pollManualPeers() async {
    for (final ep in config.value.manualPeers) {
      await _probeManualEndpoint(ep);
    }
  }

  Future<LanPeerInfo?> _probeManualEndpoint(String endpoint) async {
    final parts = splitHostPort(endpoint);
    if (parts == null) return null;
    final (host, port) = parts;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse('http://$host:$port/v1/ping')).timeout(const Duration(seconds: 4));
      final res = await req.close().timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final text = await utf8.decoder.bind(res).join();
      final body = json.decode(text);
      if (body is! Map) return null;
      final cfg = config.value;
      if (!cfg.paired || body['bubbleId'] != cfg.bubbleId) return null;
      final devId = '${body['deviceId'] ?? ''}'.trim();
      if (devId.isEmpty || devId == identity.value.deviceId) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final peerTs = (body['ts'] as num?)?.toInt() ?? now;
      final info = LanPeerInfo(
        deviceId: devId,
        deviceName: '${body['deviceName'] ?? host}',
        platform: '${body['platform'] ?? 'unknown'}',
        host: host,
        port: port,
        bubbleId: cfg.bubbleId,
        lamport: (body['lamport'] as num?)?.toInt() ?? 0,
        lastSeenMs: now,
        clockOffsetMs: peerTs - now,
        manual: true,
        status: body['status'] is Map ? Map<String, dynamic>.from(body['status'] as Map) : null,
      );
      _upsertPeer(info);
      await syncWithPeer(info);
      return info;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/v1/ping') {
        final id = identity.value;
        final now = DateTime.now().millisecondsSinceEpoch;
        final pin = activePairPin.value;
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'paired': config.value.paired,
          'bubbleId': config.value.bubbleId,
          'deviceId': id.deviceId,
          'deviceName': id.deviceName,
          'platform': id.platform,
          'lamport': _lamport,
          'ts': now,
          if (pin != null && !pin.isExpired(now)) 'inviteOpen': true,
          if (_localStatus != null) 'status': _localStatus,
        });
        return;
      }

      if (path == '/pair') {
        await _handleWebPair(req);
        return;
      }

      if (req.method == 'GET' && path == '/join') {
        await _handleWebJoin(req);
        return;
      }

      final bodyBytes = await _readBodyBytes(req);
      if (req.method == 'POST' && path == '/v1/pair/claim') {
        await _handlePairClaim(req, bodyBytes);
        return;
      }
      if (req.method == 'POST' && path == '/v1/pair/offer') {
        await _handlePairOffer(req, bodyBytes);
        return;
      }

      final senderId = _verifyIncomingAuth(req, path, bodyBytes);
      if (senderId == null) {
        await _sendJson(req.response, HttpStatus.unauthorized, {'error': 'Invalid LAN bubble authentication'});
        return;
      }

      if (req.method == 'POST' && path == '/v1/sync/exchange') {
        await _handleExchange(req, bodyBytes, senderId);
        return;
      }

      for (final entry in _customRoutes.entries) {
        if (path == entry.key || (entry.key.endsWith('/') && path.startsWith(entry.key))) {
          await entry.value(req, bodyBytes, senderId);
          return;
        }
      }

      await _sendJson(req.response, HttpStatus.notFound, {'error': 'Not found'});
    } catch (e, st) {
      appLogger.w('LanBubble request handling error', error: e, stackTrace: st);
      try {
        await _sendJson(req.response, HttpStatus.internalServerError, {'error': 'Internal error'});
      } catch (_) {}
    }
  }

  Future<List<int>> _readBodyBytes(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
      if (builder.length > 8 * 1024 * 1024) throw const FormatException('Payload too large');
    }
    return builder.takeBytes();
  }

  Future<void> _handlePairClaim(HttpRequest req, List<int> bodyBytes) async {
    final cfg = config.value;
    if (!cfg.enabled || !cfg.paired) {
      await _sendJson(req.response, HttpStatus.conflict, {'error': 'This device is not in a household bubble'});
      return;
    }
    final session = activePairPin.value;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (session == null || session.isExpired(now)) {
      activePairPin.value = null;
      await _sendJson(req.response, HttpStatus.forbidden, {
        'error': 'No active 6-digit pairing code on this device. Open "Show 6-Digit TV Code" first.',
      });
      return;
    }
    Object? raw;
    try {
      raw = json.decode(utf8.decode(bodyBytes));
    } catch (_) {}
    if (raw is! Map) {
      await _sendJson(req.response, HttpStatus.badRequest, {'error': 'Invalid pairing payload'});
      return;
    }
    final pin = '${raw['pin'] ?? ''}'.replaceAll(RegExp(r'\s+'), '');
    if (!LanSyncCrypto.constantTimeEquals(pin, session.pin)) {
      final remaining = session.remainingAttempts - 1;
      if (remaining <= 0) {
        activePairPin.value = null;
        _broadcastBeacon();
        await _sendJson(req.response, HttpStatus.tooManyRequests, {
          'error': 'Too many wrong attempts. Generate a new 6-digit code.',
        });
      } else {
        activePairPin.value = session.copyWith(remainingAttempts: remaining);
        await _sendJson(req.response, HttpStatus.forbidden, {
          'error': 'Wrong 6-digit code ($remaining attempts remaining)',
        });
      }
      return;
    }

    await _sendJson(req.response, HttpStatus.ok, {
      'ok': true,
      'bubbleId': cfg.bubbleId,
      'deviceName': identity.value.deviceName,
      'token': session.token.encode(),
      'peers': _gossipPeersPayload(),
    });
    final claimHost = req.connectionInfo?.remoteAddress.address ?? '';
    final claimPort = (raw['httpPort'] as num?)?.toInt() ?? 0;
    if (claimHost.isNotEmpty && claimPort > 0 && claimPort <= 65535) {
      final ep = '$claimHost:$claimPort';
      _rememberManualEndpoint(ep);
      unawaited(Future<void>.delayed(const Duration(milliseconds: 500), () => _probeManualEndpoint(ep)));
    }
  }

  Future<void> _handlePairOffer(HttpRequest req, List<int> bodyBytes) async {
    final cfg = config.value;
    if (!cfg.enabled) {
      await _sendJson(req.response, HttpStatus.serviceUnavailable, {'error': 'LAN Bubble Sync is disabled'});
      return;
    }
    if (cfg.paired) {
      await _sendJson(req.response, HttpStatus.conflict, {'error': 'This device already belongs to a bubble'});
      return;
    }
    Object? raw;
    try {
      raw = json.decode(utf8.decode(bodyBytes));
    } catch (_) {}
    if (raw is! Map) {
      await _sendJson(req.response, HttpStatus.badRequest, {'error': 'Invalid offer payload'});
      return;
    }
    final senderId = '${raw['senderDeviceId'] ?? ''}'.trim();
    final senderName = '${raw['senderDeviceName'] ?? 'Vesper Movies Device'}'.trim();
    final senderPlatform = '${raw['senderPlatform'] ?? 'unknown'}'.trim();
    final confirmCode = '${raw['confirmCode'] ?? ''}'.trim();
    final token = LanPairingToken.parse('${raw['token'] ?? ''}');
    if (senderId.isEmpty || confirmCode.isEmpty || token == null) {
      await _sendJson(req.response, HttpStatus.badRequest, {'error': 'Invalid bubble invite parameters'});
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final current = pendingPairOffer.value;
    if (current != null && !current.isExpired(now) && current.senderDeviceId != senderId) {
      await _sendJson(req.response, HttpStatus.conflict, {'error': 'Another pairing prompt is already open on TV'});
      return;
    }
    final senderHost = req.connectionInfo?.remoteAddress.address ?? '';
    pendingPairOffer.value = PendingBubbleOffer(
      senderDeviceId: senderId,
      senderDeviceName: senderName.isEmpty ? 'Vesper Movies Device' : senderName,
      senderPlatform: senderPlatform,
      senderHost: senderHost,
      confirmCode: confirmCode,
      token: token,
      expiresAtMs: now + const Duration(minutes: 3).inMilliseconds,
    );
    await _sendJson(req.response, HttpStatus.ok, {'ok': true, 'confirmCode': confirmCode});
  }

  Future<void> _handleWebPair(HttpRequest req) async {
    final cfg = config.value;
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = activeWebPair.value;
    if (!cfg.enabled || session == null || session.isExpired(now)) {
      if (session != null && session.isExpired(now)) activeWebPair.value = null;
      await _sendHtml(
        req.response,
        HttpStatus.notFound,
        _pairPageHtml(
          deviceName: identity.value.deviceName,
          code: '',
          error: 'No active QR pairing session on this TV. Re-open "Pair via Phone Camera (QR)" on the TV.',
        ),
      );
      return;
    }
    if (req.method == 'GET') {
      final qCode = (req.uri.queryParameters['c'] ?? '').trim();
      await _sendHtml(
        req.response,
        HttpStatus.ok,
        _pairPageHtml(deviceName: identity.value.deviceName, code: qCode),
      );
      return;
    }
    if (req.method == 'POST') {
      final bytes = await _readBodyBytes(req);
      final rawText = utf8.decode(bytes);
      String code = '';
      String tokenText = '';
      final ct = req.headers.contentType?.mimeType ?? '';
      if (ct == 'application/json') {
        try {
          final j = json.decode(rawText);
          if (j is Map) {
            code = '${j['code'] ?? j['c'] ?? ''}'.trim();
            tokenText = '${j['token'] ?? ''}'.trim();
          }
        } catch (_) {}
      } else {
        final form = Uri.splitQueryString(rawText);
        code = (form['c'] ?? form['code'] ?? '').trim();
        tokenText = (form['token'] ?? '').trim();
      }
      final cleanCode = code.replaceAll(RegExp(r'\s+'), '');
      if (!LanSyncCrypto.constantTimeEquals(cleanCode, session.code)) {
        final remaining = session.remainingAttempts - 1;
        activeWebPair.value = remaining <= 0 ? null : session.copyWith(remainingAttempts: remaining);
        await _sendHtml(
          req.response,
          HttpStatus.forbidden,
          _pairPageHtml(
            deviceName: identity.value.deviceName,
            code: '',
            error: remaining <= 0
                ? 'Too many incorrect codes. Re-open QR pairing on the TV.'
                : 'Wrong 6-digit TV code ($remaining tries left).',
          ),
        );
        return;
      }
      final parsed = LanPairingToken.parse(tokenText);
      if (parsed == null) {
        await _sendHtml(
          req.response,
          HttpStatus.badRequest,
          _pairPageHtml(
            deviceName: identity.value.deviceName,
            code: cleanCode,
            error: 'Paste the full vysetv://bubble?... invite link copied from Vesper Movies.',
          ),
        );
        return;
      }
      activeWebPair.value = null;
      await _sendHtml(
        req.response,
        HttpStatus.ok,
        _pairPageHtml(deviceName: identity.value.deviceName, code: '', success: true),
      );
      unawaited(joinBubble(parsed));
      return;
    }
    await _sendJson(req.response, HttpStatus.methodNotAllowed, {'error': 'Method not allowed'});
  }

  Future<void> _handleWebJoin(HttpRequest req) async {
    final cfg = config.value;
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = activePairPin.value;
    if (!cfg.enabled || !cfg.paired || session == null || session.isExpired(now)) {
      if (session != null && session.isExpired(now)) activePairPin.value = null;
      await _sendHtml(
        req.response,
        HttpStatus.notFound,
        _joinPageHtml(
          deviceName: identity.value.deviceName,
          bubbleId: cfg.bubbleId,
          pin: '',
          inviteUri: '',
          error: 'No active QR invite is open on ${identity.value.deviceName}. Re-open "Code & QR" in Vesper Movies.',
        ),
      );
      return;
    }
    final qCode = (req.uri.queryParameters['c'] ?? '').replaceAll(RegExp(r'\s+'), '');
    if (!LanSyncCrypto.constantTimeEquals(qCode, session.pin)) {
      await _sendHtml(
        req.response,
        HttpStatus.forbidden,
        _joinPageHtml(
          deviceName: identity.value.deviceName,
          bubbleId: cfg.bubbleId,
          pin: '',
          inviteUri: '',
          error: 'Invalid or expired invite code. Scan the QR code shown inside Vesper Movies again.',
        ),
      );
      return;
    }
    await _sendHtml(
      req.response,
      HttpStatus.ok,
      _joinPageHtml(
        deviceName: identity.value.deviceName,
        bubbleId: cfg.bubbleId,
        pin: session.formattedPin,
        inviteUri: session.token.encode(),
        endpoint: '${session.token.host ?? ''}:${session.token.port ?? defaultHttpPort}',
      ),
    );
  }

  static String _joinPageHtml({
    required String deviceName,
    required String bubbleId,
    required String pin,
    required String inviteUri,
    String endpoint = '',
    String? error,
  }) {
    const esc = HtmlEscape(HtmlEscapeMode.attribute);
    final safeName = esc.convert(deviceName);
    final safeBubble = esc.convert(bubbleId);
    final safePin = esc.convert(pin);
    final safeUri = esc.convert(inviteUri);
    final safeEp = esc.convert(endpoint);
    if (error != null) {
      return '<!doctype html><html><head><meta charset="utf-8">'
          '<meta name="viewport" content="width=device-width,initial-scale=1">'
          '<title>Join $safeName · Vesper Movies</title></head>'
          '<body style="margin:0;background:#0b0b0e;color:#f4f4f6;font-family:system-ui,-apple-system,sans-serif;padding:24px">'
          '<div style="max-width:440px;margin:24px auto;background:#15161c;border:1px solid #262833;border-radius:16px;padding:22px">'
          '<h1 style="margin:0 0 10px;font-size:20px">Vesper Movies Bubble Invite</h1>'
          '<p style="color:#ff6b6b;font-weight:600;margin:0">${esc.convert(error)}</p>'
          '</div></body></html>';
    }
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>Join $safeName · Vesper Movies</title></head>'
        '<body style="margin:0;background:#0b0b0e;color:#f4f4f6;font-family:system-ui,-apple-system,sans-serif;padding:24px">'
        '<div style="max-width:440px;margin:24px auto;background:#15161c;border:1px solid #262833;border-radius:16px;padding:22px">'
        '<h1 style="margin:0 0 8px;font-size:20px">Join $safeName\'s Bubble</h1>'
        '<p style="margin:0 0 16px;color:#9ea3b0;font-size:14px">Tap below to open Vesper Movies on this phone and join Household Bubble <b>$safeBubble</b> automatically.</p>'
        '<a href="$safeUri" style="display:block;text-align:center;text-decoration:none;width:100%;box-sizing:border-box;padding:14px 16px;border-radius:999px;background:#e50914;color:#fff;font-size:16px;font-weight:700;margin-bottom:12px">Open in Vesper Movies &amp; Join</a>'
        '<button type="button" onclick="copyInvite()" style="width:100%;padding:12px 16px;border-radius:999px;border:1px solid #333746;background:#1e2029;color:#f4f4f6;font-size:14px;font-weight:600;cursor:pointer">Copy Invite Link</button>'
        '<p id="copied" style="display:none;color:#4ade80;font-size:13px;margin:8px 0 0">Copied! Open Vesper Movies → Profile → LAN Bubble → Paste Link if needed.</p>'
        '<div style="margin-top:16px;padding-top:14px;border-top:1px solid #262833;font-size:12.5px;color:#9ea3b0">'
        '<div>6-Digit Code: <b style="color:#fff;letter-spacing:2px">$safePin</b></div>'
        '<div style="margin-top:4px">Host: <code style="color:#d4d7e0">$safeEp</code></div>'
        '</div>'
        '<textarea id="tok" readonly rows="2" style="width:100%;box-sizing:border-box;margin-top:10px;padding:8px;border-radius:8px;border:1px solid #262833;background:#0e0f14;color:#9ea3b0;font-size:11px">$safeUri</textarea>'
        '</div>'
        '<script>function copyInvite(){var t=document.getElementById("tok");t.select();if(navigator.clipboard){navigator.clipboard.writeText(t.value).catch(function(){});}document.execCommand("copy");document.getElementById("copied").style.display="block";}</script>'
        '</body></html>';
  }

  static Future<void> _sendHtml(HttpResponse res, int status, String html) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.html;
    res.write(html);
    await res.close();
  }

  static String _pairPageHtml({
    required String deviceName,
    required String code,
    String? error,
    bool success = false,
  }) {
    const esc = HtmlEscape();
    final safeName = esc.convert(deviceName);
    final safeCode = esc.convert(code);
    final safeErr = error == null ? '' : '<p style="color:#ff6b6b;font-weight:600">${esc.convert(error)}</p>';
    final body = success
        ? '<h2 style="color:#4ade80">TV Connected!</h2><p>Your TV has joined the household LAN bubble. You can close this tab.</p>'
        : '<form method="POST" action="/pair">'
            '<label style="display:block;font-size:13px;color:#aaa;margin-bottom:6px">TV 6-digit code</label>'
            '<input name="c" value="$safeCode" inputmode="numeric" required '
            'style="width:100%;box-sizing:border-box;padding:12px;border-radius:10px;border:1px solid #333;background:#111;color:#fff;font-size:18px;letter-spacing:3px;margin-bottom:14px" />'
            '<label style="display:block;font-size:13px;color:#aaa;margin-bottom:6px">Paste Vesper Movies invite link (copied on this phone)</label>'
            '<textarea name="token" rows="3" placeholder="vysetv://bubble?id=..." required '
            'style="width:100%;box-sizing:border-box;padding:12px;border-radius:10px;border:1px solid #333;background:#111;color:#fff;font-size:14px;margin-bottom:16px"></textarea>'
            '<button type="submit" '
            'style="width:100%;padding:14px;border:none;border-radius:999px;background:#e50914;color:#fff;font-size:16px;font-weight:700">Pair $safeName</button>'
            '</form>';
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>Pair $safeName · Vesper Movies</title></head>'
        '<body style="margin:0;background:#0b0b0e;color:#f4f4f6;font-family:system-ui,-apple-system,sans-serif;padding:24px">'
        '<div style="max-width:440px;margin:24px auto;background:#15161c;border:1px solid #262833;border-radius:16px;padding:22px">'
        '<h1 style="margin:0 0 8px;font-size:20px">Add $safeName to Bubble</h1>'
        '<p style="margin:0 0 18px;color:#9ea3b0;font-size:14px">Copy your bubble invite inside Vesper Movies on this phone, paste it below, and tap Pair — no typing on your TV remote.</p>'
        '$safeErr$body</div></body></html>';
  }

  String? _verifyIncomingAuth(HttpRequest req, String path, List<int> bodyBytes) {
    final cfg = config.value;
    if (!cfg.paired || !cfg.enabled) return null;
    final bubbleHdr = req.headers.value('x-vyse-bubble') ?? '';
    final devHdr = (req.headers.value('x-vyse-dev') ?? '').trim();
    final tsStr = req.headers.value('x-vyse-ts') ?? '';
    final nonce = req.headers.value('x-vyse-nonce') ?? '';
    final sig = req.headers.value('x-vyse-sig') ?? '';
    final tsMs = int.tryParse(tsStr);
    if (bubbleHdr != cfg.bubbleId || devHdr.isEmpty || tsMs == null) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final peerOffset = peers.value.where((p) => p.deviceId == devHdr).firstOrNull?.clockOffsetMs ?? 0;
    final normalizedTs = tsMs - peerOffset;
    if (!LanSyncCrypto.verifyRequest(
      secretHex: cfg.secretHex,
      method: req.method,
      path: path,
      tsMs: normalizedTs,
      nonce: nonce,
      bodyBytes: bodyBytes,
      signatureHex: sig,
      nowMs: now,
    )) {
      if (!LanSyncCrypto.verifyRequest(
        secretHex: cfg.secretHex,
        method: req.method,
        path: path,
        tsMs: tsMs,
        nonce: nonce,
        bodyBytes: bodyBytes,
        signatureHex: sig,
        nowMs: now,
      )) {
        return null;
      }
    }

    if (_seenNonces.containsKey('$devHdr:$nonce')) return null;
    if (_seenNonces.length > 512) {
      _seenNonces.remove(_seenNonces.keys.first);
    }
    _seenNonces['$devHdr:$nonce'] = now;
    return devHdr;
  }

  static bool _isLoopbackHost(String host) {
    final h = host.trim().toLowerCase();
    return h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '0.0.0.0';
  }

  void _rememberManualEndpoint(String endpoint) {
    final clean = endpoint.trim();
    if (clean.isEmpty) return;
    final parts = splitHostPort(clean);
    if (parts == null) return;
    if (_isLoopbackHost(parts.$1) && !_bindAddress.isLoopback) return;
    final cfg = config.value;
    if (cfg.manualPeers.contains(clean)) return;
    _saveConfig(cfg.copyWith(manualPeers: [...cfg.manualPeers, clean]));
  }

  List<Map<String, Object?>> _gossipPeersPayload({String? excludeDeviceId}) {
    final cfg = config.value;
    if (!cfg.paired) return const [];
    final selfId = identity.value.deviceId;
    final seen = <String>{};
    final out = <Map<String, Object?>>[];
    for (final p in peers.value) {
      if (p.bubbleId != cfg.bubbleId || p.deviceId == selfId || p.deviceId == excludeDeviceId) continue;
      if (p.host.isEmpty || p.port <= 0) continue;
      if (_isLoopbackHost(p.host) && !_bindAddress.isLoopback) continue;
      final ep = p.endpoint;
      if (!seen.add(ep)) continue;
      out.add({
        'deviceId': p.deviceId,
        'deviceName': p.deviceName,
        'platform': p.platform,
        'host': p.host,
        'port': p.port,
      });
      if (out.length >= 16) break;
    }
    return out;
  }

  void _ingestGossipPeers(Object? rawPeers) {
    if (!isRunning || !config.value.paired || rawPeers is! List) return;
    final selfId = identity.value.deviceId;
    for (final item in rawPeers) {
      if (item is! Map) continue;
      final devId = '${item['deviceId'] ?? ''}'.trim();
      if (devId.isNotEmpty && devId == selfId) continue;
      final host = '${item['host'] ?? ''}'.trim();
      final port = (item['port'] as num?)?.toInt() ?? 0;
      if (host.isEmpty || port <= 0 || port > 65535) continue;
      if (_isLoopbackHost(host) && !_bindAddress.isLoopback) continue;
      final ep = '$host:$port';
      if (port == httpPort && _isLoopbackHost(host)) continue;
      final alreadyLive = peers.value.any((p) => (devId.isNotEmpty && p.deviceId == devId) || p.endpoint == ep);
      if (alreadyLive) continue;
      _rememberManualEndpoint(ep);
      if (_gossipProbing.add(ep)) {
        unawaited(
          _probeManualEndpoint(ep).whenComplete(() {
            _gossipProbing.remove(ep);
          }),
        );
      }
    }
  }

  Future<void> _handleExchange(HttpRequest req, List<int> bodyBytes, String senderId) async {
    final payload = json.decode(utf8.decode(bodyBytes)) as Map<String, dynamic>;
    final now = DateTime.now().millisecondsSinceEpoch;
    final peerClockMs = (payload['clockMs'] as num?)?.toInt() ?? now;
    final clockOffsetMs = peerClockMs - now;
    final sinceLamport = (payload['sinceLamport'] as num?)?.toInt() ?? 0;
    final fromPort = (payload['httpPort'] as num?)?.toInt() ?? 0;
    final remoteHost = req.connectionInfo?.remoteAddress.address ?? '';
    if (remoteHost.isNotEmpty && fromPort > 0) {
      _rememberManualEndpoint('$remoteHost:$fromPort');
      _upsertPeer(
        LanPeerInfo(
          deviceId: senderId,
          deviceName: '${payload['deviceName'] ?? 'Vesper Movies Peer'}',
          platform: '${payload['platform'] ?? 'unknown'}',
          host: remoteHost,
          port: fromPort,
          bubbleId: config.value.bubbleId,
          lamport: (payload['lamport'] as num?)?.toInt() ?? 0,
          lastSeenMs: now,
          clockOffsetMs: clockOffsetMs,
          status: payload['status'] is Map ? Map<String, dynamic>.from(payload['status'] as Map) : null,
        ),
      );
    }
    _ingestGossipPeers(payload['peers']);

    final incomingRaw = payload['items'] is List ? payload['items'] as List : const [];
    final incoming = [for (final r in incomingRaw) ?LanSyncRecord.fromJson(r)];

    await _captureLocalDiffs(currentProfileId);
    final counterDiffs = await _applyIncomingRecords(incoming, clockOffsetMs: clockOffsetMs);
    final localUpdates = await _collectDeltaRecords(sinceLamport: sinceLamport);

    final mergedMap = <String, LanSyncRecord>{
      for (final r in localUpdates) r.compositeKey: r,
      for (final r in counterDiffs) r.compositeKey: r,
    };

    final id = identity.value;
    await _sendJson(req.response, HttpStatus.ok, {
      'deviceId': id.deviceId,
      'deviceName': id.deviceName,
      'platform': id.platform,
      'lamport': _lamport,
      'clockMs': DateTime.now().millisecondsSinceEpoch,
      if (_localStatus != null) 'status': _localStatus,
      'peers': _gossipPeersPayload(excludeDeviceId: senderId),
      'items': [for (final r in mergedMap.values) r.toJson()],
    });
  }

  Future<int> syncAllPeers() async {
    if (!isRunning) return 0;
    await _captureLocalDiffs(currentProfileId);
    for (final ep in config.value.manualPeers) {
      if (!peers.value.any((p) => p.endpoint == ep)) {
        await _probeManualEndpoint(ep);
      }
    }
    var ok = 0;
    for (final p in [...peers.value]) {
      if (await syncWithPeer(p)) ok++;
    }
    if (ok == 0 && config.value.paired) {
      status.value = 'Small bubble (offline) · waiting for peers';
    }
    return ok;
  }

  Future<bool> syncWithPeer(LanPeerInfo peer) {
    final prev = _syncInFlight[peer.deviceId] ?? Future<void>.value();
    var success = false;
    final run = prev.then((_) async {
      success = await _syncWithPeerNow(peer);
    }).catchError((Object _) {});
    _syncInFlight[peer.deviceId] = run;
    return run.then((_) => success);
  }

  Future<bool> _syncWithPeerNow(LanPeerInfo peer) async {
    if (!isRunning) return false;
    status.value = 'Syncing with ${peer.deviceName}…';
    try {
      await _captureLocalDiffs(currentProfileId);
      final since = _peerWatermarks[peer.deviceId] ?? 0;
      final outItems = await _collectDeltaRecords(sinceLamport: since);
      final id = identity.value;
      final reply = await signedPost(peer, '/v1/sync/exchange', {
        'deviceId': id.deviceId,
        'deviceName': id.deviceName,
        'platform': id.platform,
        'httpPort': httpPort,
        'lamport': _lamport,
        'sinceLamport': since,
        'clockMs': DateTime.now().millisecondsSinceEpoch,
        if (_localStatus != null) 'status': _localStatus,
        'peers': _gossipPeersPayload(excludeDeviceId: peer.deviceId),
        'items': [for (final r in outItems) r.toJson()],
      });
      _ingestGossipPeers(reply['peers']);
      final now = DateTime.now().millisecondsSinceEpoch;
      final peerClockMs = (reply['clockMs'] as num?)?.toInt() ?? now;
      final clockOffsetMs = peerClockMs - now;
      final peerLamport = (reply['lamport'] as num?)?.toInt() ?? peer.lamport;
      final incomingRaw = reply['items'] is List ? reply['items'] as List : const [];
      final incoming = [for (final r in incomingRaw) ?LanSyncRecord.fromJson(r)];

      final counterDiffs = await _applyIncomingRecords(incoming, clockOffsetMs: clockOffsetMs);
      if (counterDiffs.isNotEmpty) {
        await signedPost(peer, '/v1/sync/exchange', {
          'deviceId': id.deviceId,
          'deviceName': id.deviceName,
          'platform': id.platform,
          'httpPort': httpPort,
          'lamport': _lamport,
          'sinceLamport': _lamport,
          'clockMs': DateTime.now().millisecondsSinceEpoch,
          'items': [for (final r in counterDiffs) r.toJson()],
        });
      }

      _peerWatermarks[peer.deviceId] = _lamport;
      final updatedList = [...peers.value];
      final idx = updatedList.indexWhere((p) => p.deviceId == peer.deviceId);
      if (idx >= 0) {
        updatedList[idx] = updatedList[idx].copyWith(
          lamport: peerLamport,
          lastSeenMs: now,
          lastSyncedMs: now,
          clockOffsetMs: clockOffsetMs,
          status: reply['status'] is Map ? Map<String, dynamic>.from(reply['status'] as Map) : null,
        );
        peers.value = updatedList;
      }
      lastSyncMs.value = now;
      status.value = 'Synced with ${peer.deviceName}';
      return true;
    } catch (e, st) {
      appLogger.w('LanBubble sync with ${peer.endpoint} failed', error: e, stackTrace: st);
      status.value = 'Small bubble · ${peer.deviceName} unreachable';
      return false;
    }
  }

  Future<Map<String, dynamic>> signedPost(
    LanPeerInfo peer,
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final cfg = config.value;
    if (!cfg.paired) throw StateError('Not paired with a LAN bubble');
    final bytes = utf8.encode(json.encode(body));
    final ts = DateTime.now().millisecondsSinceEpoch;
    final nonce = LanSyncCrypto.randomHex(12);
    final sig = LanSyncCrypto.signRequest(
      secretHex: cfg.secretHex,
      method: 'POST',
      path: path,
      tsMs: ts,
      nonce: nonce,
      bodyBytes: bytes,
    );
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(Uri.parse('http://${peer.host}:${peer.port}$path')).timeout(timeout);
      req.headers.contentType = ContentType.json;
      req.headers.set('x-vyse-bubble', cfg.bubbleId);
      req.headers.set('x-vyse-dev', identity.value.deviceId);
      req.headers.set('x-vyse-ts', '$ts');
      req.headers.set('x-vyse-nonce', nonce);
      req.headers.set('x-vyse-sig', sig);
      req.add(bytes);
      final res = await req.close().timeout(timeout);
      final text = await utf8.decoder.bind(res).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}: $text');
      }
      final parsed = json.decode(text);
      return parsed is Map ? Map<String, dynamic>.from(parsed) : <String, dynamic>{};
    } finally {
      client.close(force: true);
    }
  }

  Map<String, String> buildSignedHeaders(String method, String path, {List<int> bodyBytes = const []}) {
    final cfg = config.value;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final nonce = LanSyncCrypto.randomHex(12);
    final sig = LanSyncCrypto.signRequest(
      secretHex: cfg.secretHex,
      method: method,
      path: path,
      tsMs: ts,
      nonce: nonce,
      bodyBytes: bodyBytes,
    );
    return {
      'x-vyse-bubble': cfg.bubbleId,
      'x-vyse-dev': identity.value.deviceId,
      'x-vyse-ts': '$ts',
      'x-vyse-nonce': nonce,
      'x-vyse-sig': sig,
    };
  }

  void _onLocalSourceChanged(String kind) {
    if (_paused || _applyingRemote || !config.value.enabled || !config.value.paired) return;
    if (!isKindEnabled(kind)) return;
    _debounceTimers[kind]?.cancel();
    _debounceTimers[kind] = Timer(const Duration(milliseconds: 350), () {
      unawaited(_captureAndPushKind(kind));
    });
  }

  Future<void> _captureAndPushKind(String kind) async {
    if (!isKindEnabled(kind)) return;
    final changed = await _captureLocalDiffs(currentProfileId, onlyKind: kind);
    if (changed > 0 && isRunning) {
      await syncAllPeers();
    }
  }

  Future<int> _captureLocalDiffs(String profileId, {String? onlyKind}) async {
    final byKind = _ledger[profileId] ??= {};
    final now = DateTime.now().millisecondsSinceEpoch;
    final myDev = identity.value.deviceId;
    var changes = 0;

    for (final src in _sources.values) {
      if (onlyKind != null && src.kind != onlyKind) continue;
      if (!isKindEnabled(src.kind)) continue;
      final local = await src.snapshot();
      final known = byKind[src.kind] ??= {};
      for (final e in local.entries) {
        final h = LanSyncCrypto.canonicalHash(e.value);
        final prev = known[e.key];
        if (prev == null || prev.deleted || prev.hash != h) {
          final ts = src.timeOf?.call(e.value) ?? now;
          known[e.key] = _LedgerEntry(
            hash: h,
            updatedMs: ts,
            lamport: ++_lamport,
            deviceId: myDev,
            deleted: false,
          );
          changes++;
        }
      }
      for (final key in [...known.keys]) {
        final prev = known[key]!;
        if (!prev.deleted && !local.containsKey(key)) {
          known[key] = _LedgerEntry(
            hash: 0,
            updatedMs: now,
            lamport: ++_lamport,
            deviceId: myDev,
            deleted: true,
          );
          changes++;
        }
      }
    }
    if (changes > 0) _scheduleSaveState();
    return changes;
  }

  Future<List<LanSyncRecord>> _collectDeltaRecords({required int sinceLamport}) async {
    final activeProf = currentProfileId;
    final out = <LanSyncRecord>[];
    for (final prof in _ledger.entries) {
      final pid = prof.key;
      final snapByKind = <String, Map<String, Map<String, dynamic>>>{};
      if (pid == activeProf) {
        for (final src in _sources.values) {
          if (!isKindEnabled(src.kind)) continue;
          snapByKind[src.kind] = await src.snapshot();
        }
      } else {
        snapByKind.addAll(_readStagedProfile(pid));
      }
      for (final kindEntry in prof.value.entries) {
        final kind = kindEntry.key;
        if (!isKindEnabled(kind)) continue;
        final snap = snapByKind[kind] ?? const {};
        for (final itemEntry in kindEntry.value.entries) {
          final meta = itemEntry.value;
          if (sinceLamport > 0 && meta.lamport <= sinceLamport) continue;
          if (meta.deleted) {
            out.add(
              LanSyncRecord(
                profileId: pid,
                kind: kind,
                key: itemEntry.key,
                data: const {},
                updatedMs: meta.updatedMs,
                lamport: meta.lamport,
                deviceId: meta.deviceId,
                deleted: true,
                hash: 0,
              ),
            );
          } else {
            final data = snap[itemEntry.key];
            if (data == null) continue;
            out.add(
              LanSyncRecord(
                profileId: pid,
                kind: kind,
                key: itemEntry.key,
                data: data,
                updatedMs: meta.updatedMs,
                lamport: meta.lamport,
                deviceId: meta.deviceId,
                deleted: false,
                hash: meta.hash,
              ),
            );
          }
        }
      }
    }
    return out;
  }

  Future<List<LanSyncRecord>> _applyIncomingRecords(
    List<LanSyncRecord> incoming, {
    required int clockOffsetMs,
  }) async {
    if (incoming.isEmpty) return const [];
    final counterDiffs = <LanSyncRecord>[];
    final activeProf = currentProfileId;
    var activeChanged = false;
    var ledgerDirty = false;
    var cursorsDirty = false;
    final maxRemoteLamport = incoming.fold<int>(_lamport, (m, r) => math.max(m, r.lamport));
    _lamport = math.max(_lamport, maxRemoteLamport);

    final activeSnapshots = <String, Map<String, Map<String, dynamic>>>{};
    for (final src in _sources.values) {
      if (!isKindEnabled(src.kind)) continue;
      activeSnapshots[src.kind] = await src.snapshot();
    }

    for (final r in incoming) {
      if (!isKindEnabled(r.kind)) continue;
      final pid = r.profileId;
      final normalizedRemoteMs = r.updatedMs - clockOffsetMs;

      if (r.kind == 'progress' && !r.deleted && r.deviceId.isNotEmpty) {
        final devMap = (_deviceCursors[pid] ??= {})[r.key] ??= {};
        devMap[r.deviceId] = {
          'deviceId': r.deviceId,
          's': r.data['s'],
          'e': r.data['e'],
          'p': r.data['p'],
          'u': normalizedRemoteMs,
        };
        cursorsDirty = true;
      }

      final byKind = _ledger[pid] ??= {};
      final known = byKind[r.kind] ??= {};
      final localMeta = known[r.key];

      if (pid != activeProf) {
        final staged = _readStagedProfile(pid);
        final kindMap = staged[r.kind] ??= {};
        final localData = kindMap[r.key];
        final won = _mergeIntoMap(
          r: r,
          normalizedRemoteMs: normalizedRemoteMs,
          localMeta: localMeta,
          localData: localData,
          mergeFn: _sources[r.kind]?.merge,
          onApply: (nextData, nextMeta) {
            known[r.key] = nextMeta;
            ledgerDirty = true;
            if (nextData == null) {
              kindMap.remove(r.key);
            } else {
              kindMap[r.key] = nextData;
            }
          },
          onCounterDiff: counterDiffs.add,
        );
        if (won) _writeStagedProfile(pid, staged);
        continue;
      }

      final src = _sources[r.kind];
      if (src == null) continue;
      final snap = activeSnapshots[r.kind] ?? const {};
      final localData = snap[r.key];
      Map<String, dynamic>? toApply;
      var shouldApply = false;
      _mergeIntoMap(
        r: r,
        normalizedRemoteMs: normalizedRemoteMs,
        localMeta: localMeta,
        localData: localData,
        mergeFn: src.merge,
        onApply: (nextData, nextMeta) {
          known[r.key] = nextMeta;
          ledgerDirty = true;
          toApply = nextData;
          shouldApply = true;
        },
        onCounterDiff: counterDiffs.add,
      );
      if (shouldApply) {
        _applyingRemote = true;
        try {
          await src.apply(r.key, toApply);
          activeChanged = true;
        } catch (_) {} finally {
          _applyingRemote = false;
        }
      }
    }

    if (cursorsDirty) {
      cursorsRevision.value++;
    }
    if (ledgerDirty || cursorsDirty || activeChanged) {
      _scheduleSaveState();
    }
    return counterDiffs;
  }

  bool _mergeIntoMap({
    required LanSyncRecord r,
    required int normalizedRemoteMs,
    required _LedgerEntry? localMeta,
    required Map<String, dynamic>? localData,
    required Map<String, dynamic> Function(Map<String, dynamic> mine, Map<String, dynamic> theirs)? mergeFn,
    required void Function(Map<String, dynamic>? nextData, _LedgerEntry nextMeta) onApply,
    required void Function(LanSyncRecord counter) onCounterDiff,
  }) {
    if (r.deleted) {
      if (localData == null && localMeta?.deleted == true) {
        return false;
      }
      if (localMeta == null || _remoteWinsCausal(r, normalizedRemoteMs, localMeta)) {
        onApply(
          null,
          _LedgerEntry(
            hash: 0,
            updatedMs: normalizedRemoteMs,
            lamport: math.max(r.lamport, (localMeta?.lamport ?? 0) + 1),
            deviceId: r.deviceId,
            deleted: true,
          ),
        );
        return true;
      }
      if (localData != null) {
        onCounterDiff(
          LanSyncRecord(
            profileId: r.profileId,
            kind: r.kind,
            key: r.key,
            data: localData,
            updatedMs: localMeta.updatedMs,
            lamport: localMeta.lamport,
            deviceId: localMeta.deviceId,
            deleted: false,
            hash: localMeta.hash,
          ),
        );
      }
      return false;
    }

    if (localData == null) {
      if (localMeta != null && localMeta.deleted && !_remoteWinsCausal(r, normalizedRemoteMs, localMeta)) {
        onCounterDiff(
          LanSyncRecord(
            profileId: r.profileId,
            kind: r.kind,
            key: r.key,
            data: const {},
            updatedMs: localMeta.updatedMs,
            lamport: localMeta.lamport,
            deviceId: localMeta.deviceId,
            deleted: true,
            hash: 0,
          ),
        );
        return false;
      }
      onApply(
        r.data,
        _LedgerEntry(
          hash: LanSyncCrypto.canonicalHash(r.data),
          updatedMs: normalizedRemoteMs,
          lamport: r.lamport,
          deviceId: r.deviceId,
          deleted: false,
        ),
      );
      return true;
    }

    final localHash = LanSyncCrypto.canonicalHash(localData);
    if (localHash == r.hash) return false;

    if (mergeFn != null) {
      final merged = mergeFn(localData, r.data);
      final mergedHash = LanSyncCrypto.canonicalHash(merged);
      final mergedLamport = math.max(localMeta?.lamport ?? 0, r.lamport) + (mergedHash != r.hash ? 1 : 0);
      final mergedMs = math.max(localMeta?.updatedMs ?? 0, normalizedRemoteMs);
      if (mergedHash != localHash) {
        onApply(
          merged,
          _LedgerEntry(
            hash: mergedHash,
            updatedMs: mergedMs,
            lamport: mergedLamport,
            deviceId: identity.value.deviceId,
            deleted: false,
          ),
        );
      }
      if (mergedHash != r.hash) {
        onCounterDiff(
          LanSyncRecord(
            profileId: r.profileId,
            kind: r.kind,
            key: r.key,
            data: merged,
            updatedMs: mergedMs,
            lamport: mergedLamport,
            deviceId: identity.value.deviceId,
            deleted: false,
            hash: mergedHash,
          ),
        );
      }
      return mergedHash != localHash;
    }

    if (localMeta == null || _remoteWinsCausal(r, normalizedRemoteMs, localMeta)) {
      onApply(
        r.data,
        _LedgerEntry(
          hash: LanSyncCrypto.canonicalHash(r.data),
          updatedMs: normalizedRemoteMs,
          lamport: r.lamport,
          deviceId: r.deviceId,
          deleted: false,
        ),
      );
      return true;
    }

    onCounterDiff(
      LanSyncRecord(
        profileId: r.profileId,
        kind: r.kind,
        key: r.key,
        data: localData,
        updatedMs: localMeta.updatedMs,
        lamport: localMeta.lamport,
        deviceId: localMeta.deviceId,
        deleted: false,
        hash: localHash,
      ),
    );
    return false;
  }

  static bool _remoteWinsCausal(LanSyncRecord r, int normalizedRemoteMs, _LedgerEntry local) {
    if (r.lamport != local.lamport) return r.lamport > local.lamport;
    if (normalizedRemoteMs != local.updatedMs) return normalizedRemoteMs > local.updatedMs;
    return r.deviceId.compareTo(local.deviceId) > 0;
  }

  Map<String, Map<String, Map<String, dynamic>>> _readStagedProfile(String profileId) {
    final p = _prefs;
    if (p == null) return {};
    try {
      final raw = p.getString('device.lan.profile.$profileId');
      if (raw == null || raw.isEmpty) return {};
      final m = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final k in m.entries)
          k.key: {
            if (k.value is Map)
              for (final e in (k.value as Map).entries)
                if (e.value is Map) '${e.key}': Map<String, dynamic>.from(e.value as Map),
          },
      };
    } catch (_) {
      return {};
    }
  }

  void _writeStagedProfile(String profileId, Map<String, Map<String, Map<String, dynamic>>> data) {
    _prefs?.setString('device.lan.profile.$profileId', json.encode(data));
  }

  Future<void> _applyStagedProfileIfAny(String profileId) async {
    final staged = _readStagedProfile(profileId);
    final ledgerByKind = _ledger[profileId];
    if (staged.isEmpty && (ledgerByKind == null || ledgerByKind.isEmpty)) return;
    _applyingRemote = true;
    try {
      for (final src in _sources.values) {
        final kindMap = staged[src.kind];
        if (kindMap != null) {
          for (final e in kindMap.entries) {
            await src.apply(e.key, e.value);
          }
        }
        final tombstones = ledgerByKind?[src.kind];
        if (tombstones != null) {
          for (final e in tombstones.entries) {
            if (e.value.deleted) await src.apply(e.key, null);
          }
        }
      }
    } finally {
      _applyingRemote = false;
    }
    _prefs?.remove('device.lan.profile.$profileId');
  }

  Future<void> dispose() async {
    for (final e in _sourceListeners.entries) {
      _sources[e.key]?.changes.removeListener(e.value);
    }
    _sourceListeners.clear();
    for (final t in _debounceTimers.values) {
      t.cancel();
    }
    _debounceTimers.clear();
    _saveTimer?.cancel();
    await _saveStateNow();
    await _stopNetwork();
  }

  static Future<void> _sendJson(HttpResponse res, int status, Map<String, Object?> data) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(json.encode(data));
    await res.close();
  }

  static String? normalizeHostPort(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final parts = splitHostPort(clean);
    if (parts == null) return null;
    return '${parts.$1}:${parts.$2}';
  }

  static (String, int)? splitHostPort(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return null;
    final idx = clean.lastIndexOf(':');
    if (idx < 0) return (clean, defaultHttpPort);
    final host = clean.substring(0, idx).trim();
    final port = int.tryParse(clean.substring(idx + 1).trim());
    if (host.isEmpty || port == null || port <= 0 || port > 65535) return null;
    return (host, port);
  }

  static String? pickBestLanIPv4(Iterable<({String name, String address})> candidates) {
    String? bestAddr;
    var bestScore = -9999;
    for (final c in candidates) {
      final addr = c.address.trim();
      final parts = addr.split('.');
      if (parts.length != 4) continue;
      final a = int.tryParse(parts[0]);
      final b = int.tryParse(parts[1]);
      if (a == null || b == null || a == 127 || a == 0 || (a == 169 && b == 254)) continue;

      final iface = c.name.toLowerCase();
      var score = 0;

      if (RegExp(
        r'virtualbox|vbox|vmware|vmnet|hyper-v|vethernet|wsl|docker|veth|br-|virbr|tailscale|zerotier|wireguard|nordlynx|proton|tun\d*|tap\d*|utun|teredo|isatap|npcap|bluetooth|loopback',
      ).hasMatch(iface)) {
        score -= 100;
      }
      if (a == 192 && b == 168 && (parts[2] == '56' || parts[2] == '137')) {
        score -= 80;
      } else if (a == 172 && b >= 17 && b <= 31) {
        score -= 60;
      } else if (a == 100 && b >= 64 && b <= 127) {
        score -= 60;
      }

      if (a == 192 && b == 168) {
        score += 40;
      } else if (a == 10) {
        score += 30;
      } else if (a == 172 && b == 16) {
        score += 20;
      }

      if (RegExp(r'\b(wi-?fi|wlan|wireless)\b|^en0$|^wlan\d+$').hasMatch(iface)) {
        score += 35;
      } else if (RegExp(r'\b(eth|ethernet)\b|^en\d+$').hasMatch(iface)) {
        score += 20;
      }

      if (score > bestScore) {
        bestScore = score;
        bestAddr = addr;
      }
    }
    return bestAddr;
  }

  static Future<String?> firstLocalIPv4() async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      final candidates = <({String name, String address})>[
        for (final iface in ifaces)
          for (final addr in iface.addresses) (name: iface.name, address: addr.address),
      ];
      return pickBestLanIPv4(candidates);
    } catch (_) {}
    return null;
  }
}

abstract final class LanBubbleSync {
  static final LanBubbleNode instance = LanBubbleNode();

  static Future<void> initialize(List<SyncSource> sources) => instance.initialize(sources);
  static void pause() => instance.pause();
  static Future<void> resume() => instance.resume();
}
