import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'happy_eyeballs.dart';

class WebSocketConnectAttempt {
  WebSocketConnectAttempt(Uri uri, {required Duration connectTimeout, Map<String, String>? headers})
    : this._(uri, connectTimeout: connectTimeout, headers: headers, connectionFactory: happyEyeballsConnectionFactory);

  @visibleForTesting
  WebSocketConnectAttempt.withConnectionFactory(
    Uri uri, {
    required Duration connectTimeout,
    required Future<ConnectionTask<Socket>> Function(Uri, String?, int?) connectionFactory,
  }) : this._(uri, connectTimeout: connectTimeout, connectionFactory: connectionFactory);

  WebSocketConnectAttempt._(
    this.uri, {
    required Duration connectTimeout,
    required Future<ConnectionTask<Socket>> Function(Uri, String?, int?) connectionFactory,
    this.headers,
  }) : _client = HttpClient() {
    _client.connectionFactory = (url, proxyHost, proxyPort) async {
      if (_released) throw _cancelledError();
      final task = await connectionFactory(url, proxyHost, proxyPort);
      if (_released) {
        _discard(task);
        throw _cancelledError();
      }
      _tasks.add(task);
      return task;
    };
    _deadline = Timer(connectTimeout, () => _fail(TimeoutException('websocket connect timed out', connectTimeout)));
    unawaited(_run());
  }

  final Uri uri;
  final Map<String, String>? headers;
  final HttpClient _client;
  final _result = Completer<WebSocket>();
  final _tasks = <ConnectionTask<Socket>>[];
  late final Timer _deadline;
  bool _released = false;

  Future<WebSocket> get socket => _result.future;

  void cancel() => _fail(_cancelledError());

  SocketException _cancelledError() => SocketException('WebSocket connect cancelled, host: ${uri.host}');

  void _fail(Object error, [StackTrace? stackTrace]) {
    if (_released) return;
    _release(force: true);
    if (!_result.isCompleted) _result.completeError(error, stackTrace);
  }

  void _release({required bool force}) {
    if (_released) return;
    _released = true;
    _deadline.cancel();
    if (force) {
      for (final task in _tasks) {
        _discard(task);
      }
    }
    _tasks.clear();
    _client.close(force: force);
  }

  void _discard(ConnectionTask<Socket> task) {
    unawaited(task.socket.then<void>((socket) => socket.destroy(), onError: (Object _, StackTrace _) {}));
    task.cancel();
  }

  Future<void> _run() async {
    final WebSocket webSocket;
    try {
      webSocket = await WebSocket.connect(uri.toString(), headers: headers, customClient: _client);
    } catch (error, stackTrace) {
      _fail(error, stackTrace);
      return;
    }
    if (_released) {
      unawaited(webSocket.close().catchError((_) {}));
      return;
    }
    _release(force: false);
    _result.complete(webSocket);
  }
}
