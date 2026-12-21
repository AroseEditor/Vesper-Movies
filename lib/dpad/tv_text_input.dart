import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/platform/platform_detector.dart';

abstract final class TvTextInput {
  static const _channel = MethodChannel('vyse/text_input');
  static bool _sent = false;

  static bool get applies => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && PlatformDetector.isTV();

  static void focused(bool typing) {
    if (typing == _sent || !applies) return;
    _sent = typing;
    unawaited(_tell(typing));
  }

  static Future<void> _tell(bool typing) async {
    try {
      await _channel.invokeMethod<void>('setNativeTextInputFocused', typing);
    } on MissingPluginException {
    } on PlatformException {
    }
  }
}
