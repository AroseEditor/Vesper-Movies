import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../../core/logs/app_logger.dart';

class ConnectivityProbe {
  ConnectivityProbe._();

  static const List<ConnectivityResult> _unknown = [ConnectivityResult.other];

  static bool _warned = false;
  static StreamController<List<ConnectivityResult>>? _changes;
  static StreamSubscription<List<ConnectivityResult>>? _pluginSubscription;

  static Future<List<ConnectivityResult>> check({Duration timeout = const Duration(seconds: 3)}) {
    final completer = Completer<List<ConnectivityResult>>();
    void settle(List<ConnectivityResult> results) {
      if (!completer.isCompleted) completer.complete(results);
    }

    runZonedGuarded(
      () async {
        try {
          settle(await Connectivity().checkConnectivity().timeout(timeout, onTimeout: () => _unknown));
        } catch (e, st) {
          _warnOnce(e, st);
          settle(_unknown);
        }
      },
      (e, st) {
        _warnOnce(e, st);
        settle(_unknown);
      },
    );
    return completer.future;
  }

  static Stream<List<ConnectivityResult>> get changes => (_changes ??= _createChanges()).stream;

  static StreamController<List<ConnectivityResult>> _createChanges() {
    late final StreamController<List<ConnectivityResult>> controller;
    controller = StreamController<List<ConnectivityResult>>.broadcast(
      onListen: () => runZonedGuarded(() {
        _pluginSubscription = Connectivity().onConnectivityChanged.listen(controller.add, onError: _warnOnce);
      }, _warnOnce),
      onCancel: () => runZonedGuarded(() {
        final subscription = _pluginSubscription;
        _pluginSubscription = null;
        unawaited(subscription?.cancel());
      }, _warnOnce),
    );
    return controller;
  }

  static void _warnOnce(Object error, StackTrace stackTrace) {
    if (_warned) {
      appLogger.d('Connectivity probe unavailable; assuming online', error: error, stackTrace: stackTrace);
      return;
    }
    _warned = true;
    appLogger.w('Connectivity probe unavailable; assuming online', error: error, stackTrace: stackTrace);
  }

  @visibleForTesting
  static void resetForTesting() {
    _warned = false;
    unawaited(_pluginSubscription?.cancel());
    _pluginSubscription = null;
    unawaited(_changes?.close());
    _changes = null;
  }
}
