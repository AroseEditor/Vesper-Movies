import 'library_event_socket.dart';

class PlexLibraryEventSocket extends LibraryEventSocket {
  PlexLibraryEventSocket({
    required super.serverId,
    required this.baseUrl,
    required this.token,
    super.channelFactory,
    super.debounce = const Duration(seconds: 10),
    super.retryBaseDelay,
    super.maxConnectAttempts,
  });

  final String Function() baseUrl;
  final String? Function() token;

  static const _libraryIdentifier = 'com.plexapp.plugins.library';

  static const _stateSettled = 5;

  static const _typeDeleted = -1;

  @override
  Uri buildUri() {
    final base = webSocketBase(baseUrl());
    return base.replace(path: '${base.path}/:/websockets/notifications', queryParameters: {'X-Plex-Token': ?token()});
  }

  @override
  void onFrame(dynamic frame) {
    final decoded = tryDecodeJsonFrame(frame);
    final container = decoded?['NotificationContainer'];
    if (container is! Map) return;
    if (container['type'] != 'timeline') return;
    final entries = container['TimelineEntry'];
    if (entries is! List) return;
    for (final entry in entries) {
      if (entry is! Map) continue;
      if (entry['identifier'] != _libraryIdentifier) continue;
      if (entry['state'] != _stateSettled) continue;
      final sectionId = entry['sectionID']?.toString();
      final itemId = entry['itemID']?.toString();
      final removed = entry['type'] == _typeDeleted;
      scheduleLibraryChange(
        libraryIds: [if (sectionId != null && sectionId.isNotEmpty) sectionId],
        removedItemIds: [if (removed && itemId != null && itemId.isNotEmpty) itemId],
        added: !removed,
        updated: !removed,
        removed: removed,
      );
    }
  }
}
