import 'package:flutter/services.dart';

import 'webos.dart';

abstract final class WebosWindow {
  static const _channel = MethodChannel('vyse/webos_window');

  static const backKeyPolicy = '_WEBOS_ACCESS_POLICY_KEYS_BACK';

  static Future<void> keepBackKey() => setProperty(backKeyPolicy, 'true');

  static Future<void> setProperty(String name, String value) async {
    if (!WebOS.isTv) return;
    try {
      await _channel.invokeMethod<void>('setProperty', {'name': name, 'value': value});
    } catch (_) {
    }
  }
}
