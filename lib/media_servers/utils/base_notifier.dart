import 'dart:async';

abstract class BaseNotifier<T> {
  StreamController<T>? _controller;
  bool _disposed = false;

  StreamController<T> get _ensureController {
    if (_disposed) {
      throw StateError('BaseNotifier<$T> used after dispose()');
    }
    return _controller ??= StreamController<T>.broadcast();
  }

  Stream<T> get stream => _ensureController.stream;

  void notify(T event) => _ensureController.add(event);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _controller?.close();
    _controller = null;
  }
}
