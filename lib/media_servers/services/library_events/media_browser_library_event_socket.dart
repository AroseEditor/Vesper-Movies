import 'dart:async';
import 'dart:convert';

import '../../media/media_browser_dialect.dart';
import 'library_event_socket.dart';

class MediaBrowserLibraryEventSocket extends LibraryEventSocket {
  MediaBrowserLibraryEventSocket({
    required super.serverId,
    required this.dialect,
    required this.baseUrl,
    required this.accessToken,
    required this.deviceId,
    this.registerCapabilities,
    super.channelFactory,
    super.debounce = const Duration(seconds: 2),
    super.retryBaseDelay,
    super.maxConnectAttempts,
  });

  final MediaBrowserDialect dialect;

  final String Function() baseUrl;
  final String accessToken;
  final String deviceId;

  final Future<void> Function()? registerCapabilities;

  Timer? _keepAliveTimer;

  @override
  Uri buildUri() {
    final base = webSocketBase(baseUrl());
    return base.replace(
      path: '${base.path}${dialect.webSocketPath}',
      queryParameters: {dialect.tokenQueryParam: accessToken, 'deviceId': deviceId},
    );
  }

  @override
  Future<void> prepareConnection() async {
    if (!dialect.requiresSessionCapabilitiesForLibraryEvents) return;
    await registerCapabilities?.call();
  }

  @override
  void onFrame(dynamic frame) {
    final message = tryDecodeJsonFrame(frame);
    if (message == null) return;
    switch (message['MessageType']) {
      case 'ForceKeepAlive':
        _startKeepAlive(message['Data']);
      case 'LibraryChanged':
        _handleLibraryChanged(message['Data']);
      default:
        break;
    }
  }

  void _handleLibraryChanged(dynamic data) {
    if (data is! Map) return;
    bool nonEmpty(dynamic value) => value is List && value.isNotEmpty;
    final collectionFolders = data['CollectionFolders'];
    final itemsRemoved = data['ItemsRemoved'];
    scheduleLibraryChange(
      libraryIds: [
        if (collectionFolders is List)
          for (final id in collectionFolders)
            if (id != null) id.toString(),
      ],
      removedItemIds: [
        if (itemsRemoved is List)
          for (final id in itemsRemoved)
            if (id != null) id.toString(),
      ],
      added: nonEmpty(data['ItemsAdded']) || nonEmpty(data['FoldersAddedTo']),
      removed: nonEmpty(itemsRemoved) || nonEmpty(data['FoldersRemovedFrom']),
      updated: nonEmpty(data['ItemsUpdated']),
    );
  }

  void _startKeepAlive(dynamic timeoutSeconds) {
    final seconds = timeoutSeconds is num ? timeoutSeconds.toInt() : 60;
    final interval = Duration(seconds: (seconds ~/ 2).clamp(10, 300));
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(interval, (_) => _sendKeepAlive());
    _sendKeepAlive();
  }

  void _sendKeepAlive() => sendFrame(jsonEncode(const {'MessageType': 'KeepAlive'}));

  @override
  void onDisconnected() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }
}
