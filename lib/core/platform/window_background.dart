import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class WindowBackground {
  static const _channel = MethodChannel('vyse/window');
  static int? _sent;

  static void follow(Color color) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    final argb = color.toARGB32();
    if (argb == _sent) return;
    _sent = argb;
    _channel.invokeMethod<void>('background', argb).catchError((Object _) {});
  }
}
