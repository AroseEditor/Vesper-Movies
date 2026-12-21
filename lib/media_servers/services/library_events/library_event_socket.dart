import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../media/ids.dart';
import '../../media/library_change_event.dart';
import '../../../core/logs/app_logger.dart';
import '../../utils/web_socket_connect.dart';

typedef LibraryEventConnection = ({Future<WebSocketChannel> channel, void Function() cancel});

typedef LibraryEventChannelFactory = LibraryEventConnection Function(Uri uri);

LibraryEventChannelFactory libraryEventChannelFactory({
  Duration connectTimeout = const Duration(seconds: 10),
  Map<String, String>? headers,
}) => (uri) {
  final attempt = WebSocketConnectAttempt(uri, connectTimeout: connectTimeout, headers: headers);
  return (
    channel: attempt.socket.then((webSocket) {
      webSocket.pingInterval = const Duration(seconds: 30);
      return IOWebSocketChannel(webSocket);
    }),
    cancel: attempt.cancel,
  );
};

abstract class LibraryEventSocket implements LibraryEventChannel {
  LibraryEventSocket({
    required this.serverId,
    required this.debounce,
    LibraryEventChannelFactory? channelFactory,
    this.retryBaseDelay = const Duration(seconds: 5),
    this.maxConnectAttempts = 5,
  }) : _channelFactory = channelFactory ?? libraryEventChannelFactory();

  final ServerId serverId;
  final LibraryEventChannelFactory _channelFactory;

  final Duration debounce;
  final Duration retryBaseDelay;
  final int maxConnectAttempts;

  final _events = StreamController<LibraryChangeEvent>.broadcast();

  WebSocketChannel? _channel;

  LibraryEventConnection? _pendingConnect;
  StreamSubscription<dynamic>? _frames;

  int _generation = 0;

  int _attempts = 0;
  bool _running = false;
  bool _disposed = false;
  Timer? _retryTimer;
  Timer? _debounceTimer;

  bool _pendingAdded = false;
  bool _pendingRemoved = false;
  bool _pendingUpdated = false;
  bool _pendingWholeServer = false;
  final Set<String> _pendingLibraryIds = {};
  final Set<String> _pendingRemovedItemIds = {};

  DateTime? _lastEmitAt;

  @override
  Stream<LibraryChangeEvent> get events => _events.stream;

  bool get isRunning => _running;

  @override
  void start() {
    if (_disposed || _running) return;
    _running = true;
    _attempts = 0;
    unawaited(_connect());
  }

  @override
  void stop() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _clearPending();
    if (!_running && _channel == null) return;
    _running = false;
    ++_generation;
    _teardownChannel();
    onDisconnected();
  }

  @override
  void dispose() {
    if (_disposed) return;
    stop();
    _disposed = true;
    _events.close();
  }

  Uri buildUri();

  Future<void> prepareConnection() async {}

  void onFrame(dynamic frame);

  void onConnected() {}

  void onDisconnected() {}

  void sendFrame(String text) {
    _channel?.sink.add(text);
  }

  void scheduleLibraryChange({
    Iterable<String> libraryIds = const [],
    Iterable<String> removedItemIds = const [],
    bool added = false,
    bool removed = false,
    bool updated = false,
  }) {
    if (_disposed || !(added || removed || updated)) return;
    _pendingAdded |= added;
    _pendingRemoved |= removed;
    _pendingUpdated |= updated;
    if (!_pendingWholeServer) {
      if (libraryIds.isEmpty) {
        _pendingWholeServer = true;
        _pendingLibraryIds.clear();
      } else {
        _pendingLibraryIds.addAll(libraryIds);
      }
    }
    _pendingRemovedItemIds.addAll(removedItemIds);
    final now = DateTime.now();
    final lastEmitAt = _lastEmitAt;
    if (lastEmitAt == null || now.difference(lastEmitAt) >= debounce) {
      _flushPending();
      return;
    }
    if (_debounceTimer?.isActive ?? false) return;
    _debounceTimer = Timer(debounce - now.difference(lastEmitAt), _flushPending);
  }

  void _flushPending() {
    if (_disposed) return;
    final event = LibraryChangeEvent(
      serverId: serverId,
      libraryIds: _pendingWholeServer ? const {} : Set.unmodifiable(_pendingLibraryIds),
      removedItemIds: Set.unmodifiable(_pendingRemovedItemIds),
      itemsAdded: _pendingAdded,
      itemsRemoved: _pendingRemoved,
      itemsUpdated: _pendingUpdated,
    );
    _clearPending();
    if (!event.hasChanges) return;
    _lastEmitAt = DateTime.now();
    appLogger.d('LibraryEventSocket[$serverId]: $event');
    _events.add(event);
  }

  void _clearPending() {
    _pendingAdded = false;
    _pendingRemoved = false;
    _pendingUpdated = false;
    _pendingWholeServer = false;
    _pendingLibraryIds.clear();
    _pendingRemovedItemIds.clear();
  }

  Future<void> _connect() async {
    if (!_running || _disposed) return;
    final generation = ++_generation;
    try {
      await prepareConnection();
      if (generation != _generation) return;
      final connection = _channelFactory(buildUri());
      _pendingConnect = connection;
      final channel = await connection.channel.whenComplete(() {
        if (identical(_pendingConnect, connection)) _pendingConnect = null;
      });
      if (generation != _generation) {
        unawaited(channel.sink.close());
        return;
      }
      _channel = channel;
      _attempts = 0;
      appLogger.d('LibraryEventSocket[$serverId]: connected');
      onConnected();
      _frames = channel.stream.listen(
        (frame) {
          if (generation != _generation) return;
          try {
            onFrame(frame);
          } catch (e) {
            appLogger.d('LibraryEventSocket[$serverId]: dropped malformed frame', error: e);
          }
        },
        onError: (Object e) => _handleConnectionLost(generation, e),
        onDone: () => _handleConnectionLost(generation, null),
        cancelOnError: true,
      );
    } catch (e) {
      if (generation != _generation) return;
      _teardownChannel();
      _scheduleRetry(e);
    }
  }

  void _handleConnectionLost(int generation, Object? error) {
    if (generation != _generation || !_running || _disposed) return;
    _teardownChannel();
    onDisconnected();
    _scheduleRetry(error);
  }

  void _scheduleRetry(Object? error) {
    if (!_running || _disposed) return;
    ++_attempts;
    if (_attempts > maxConnectAttempts) {
      appLogger.d('LibraryEventSocket[$serverId]: giving up after $maxConnectAttempts attempts', error: error);
      _running = false;
      return;
    }
    final delay = retryBaseDelay * (1 << (_attempts - 1));
    final capped = delay > const Duration(minutes: 2) ? const Duration(minutes: 2) : delay;
    appLogger.d('LibraryEventSocket[$serverId]: reconnecting in $capped (attempt $_attempts)', error: error);
    _retryTimer?.cancel();
    _retryTimer = Timer(capped, () => unawaited(_connect()));
  }

  void _teardownChannel() {
    _pendingConnect?.cancel();
    _pendingConnect = null;
    final channel = _channel;
    _channel = null;
    unawaited(_frames?.cancel());
    _frames = null;
    if (channel != null) unawaited(channel.sink.close());
  }
}

Uri webSocketBase(String baseUrl) {
  final base = Uri.parse(baseUrl);
  return base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws');
}

Map<String, dynamic>? tryDecodeJsonFrame(dynamic frame) {
  if (frame is! String) return null;
  try {
    final decoded = jsonDecode(frame);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}
