import 'package:flutter/foundation.dart';

abstract final class WebOS {
  static const _build = bool.fromEnvironment('VYSE_WEBOS');

  @visibleForTesting
  static bool? debugIs;

  static bool get isTv => debugIs ?? _build;
}
