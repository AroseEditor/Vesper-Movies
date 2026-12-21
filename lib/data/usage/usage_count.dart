import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/platform/webos.dart';
import '../server_config.dart' show accountServer;
import '../app_settings.dart';
import '../net.dart';

abstract final class UsageCount {
  static const _idKey = 'device.usage.id';

  static const every = Duration(minutes: 15);

  @visibleForTesting
  static String? debugServer;
  @visibleForTesting
  static http.Client? debugClient;
  @visibleForTesting
  static String? debugVersion;

  static String get _server => debugServer ?? accountServer;

  static bool get available => _server.isNotEmpty;

  static Timer? _timer;
  static AppLifecycleListener? _life;
  static DateTime? _told;
  static bool _busy = false;

  static void start() {
    if (_timer != null || _server.isEmpty) return;
    _timer = Timer.periodic(every, (_) => unawaited(tell()));
    _life = AppLifecycleListener(onResume: () => unawaited(tell()));
    AppSettings.usageCount.addListener(_switched);
    unawaited(tell());
  }

  static void _switched() {
    if (AppSettings.usageCount.value) unawaited(tell());
  }

  @visibleForTesting
  static void debugReset() {
    _timer?.cancel();
    _timer = null;
    _life?.dispose();
    _life = null;
    AppSettings.usageCount.removeListener(_switched);
    _told = null;
    _busy = false;
  }

  static String get platform {
    if (WebOS.isTv) return 'lg';
    if (TizenTv.isTv) return 'samsung';
    if (PlatformDetector.isAppleTV()) return 'apple-tv';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => PlatformDetector.isTVDevice() ? 'android-tv' : 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'other',
    };
  }

  static Future<String> _id() async {
    final prefs = await SharedPreferences.getInstance();
    final have = prefs.getString(_idKey);
    if (have != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(have)) return have;
    final random = Random.secure();
    final made = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    await prefs.setString(_idKey, made);
    return made;
  }

  static Future<String> _version() async {
    if (debugVersion != null) return debugVersion!;
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return '';
    }
  }

  static Future<void> tell() async {
    if (_server.isEmpty || !AppSettings.usageCount.value || _busy) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) return;
    final now = DateTime.now();
    final told = _told;
    if (told != null && now.difference(told) < every - const Duration(minutes: 1)) return;
    _busy = true;
    try {
      final r = await (debugClient ?? netClient)
          .post(
            Uri.parse('$_server/api/vyse/hello'),
            headers: const {'Content-Type': 'application/json'},
            body: json.encode({'id': await _id(), 'platform': platform, 'version': await _version()}),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) _told = now;
    } catch (_) {
    } finally {
      _busy = false;
    }
  }
}
