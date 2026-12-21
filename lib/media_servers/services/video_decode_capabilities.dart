import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/async_singleton.dart';
import '../../core/platform/device_channel.dart';
import 'settings_service.dart';

enum RankedVideoCodec {
  av1('av1'),
  hevc('hevc'),
  h264('h264');

  const RankedVideoCodec(this.id);

  final String id;

  bool get isRefusable => this != h264;

  static RankedVideoCodec? fromServerCodec(String? codec) => switch (codec?.toLowerCase()) {
    'av1' => av1,
    'hevc' || 'h265' || 'hev1' => hevc,
    'h264' || 'avc' || 'avc1' => h264,
    _ => null,
  };
}

class VideoDecodeCapabilities {
  VideoDecodeCapabilities._();

  static final AsyncSingleton<VideoDecodeCapabilities> _singleton = AsyncSingleton();

  bool? _hardwareHevc;
  bool? _hardwareAv1;

  static Future<VideoDecodeCapabilities> getInstance() =>
      _singleton.getInstance(VideoDecodeCapabilities._, (instance) => instance._detect());

  Future<void> _detect() async {
    try {
      final result = await deviceChannel.invokeMapMethod<String, dynamic>('getVideoDecodeCapabilities');
      if (result == null) return;
      _hardwareHevc = result['hevc'] == true;
      _hardwareAv1 = result['av1'] == true;
    } on MissingPluginException {
    } on PlatformException {
    }
  }

  static bool accepts(RankedVideoCodec codec) {
    if (isRefusedByUser(codec)) return false;
    final instance = _singleton.instance;
    return switch (codec) {
      RankedVideoCodec.av1 => instance?._hardwareAv1 ?? true,
      RankedVideoCodec.hevc => instance?._hardwareHevc ?? true,
      RankedVideoCodec.h264 => true,
    };
  }

  static List<RankedVideoCodec> get transcodeVideoCodecs => [
    for (final codec in RankedVideoCodec.values)
      if (accepts(codec)) codec,
  ];

  static bool isRefusedByUser(RankedVideoCodec codec) {
    if (!codec.isRefusable) return false;
    final settings = SettingsService.instanceOrNull;
    return settings != null && settings.read(SettingsService.refusedVideoCodecs).contains(codec.id);
  }

  static String describeSync() {
    final instance = _singleton.instance;
    if (instance == null) return 'unknown';
    final hevc = instance._hardwareHevc;
    final av1 = instance._hardwareAv1;
    final probe = hevc == null || av1 == null ? 'unprobed' : 'hevc=${hevc ? 'hw' : 'none'} av1=${av1 ? 'hw' : 'none'}';
    final refused = [
      for (final codec in RankedVideoCodec.values)
        if (isRefusedByUser(codec)) codec.id,
    ];
    return refused.isEmpty ? probe : '$probe refused=${refused.join(',')}';
  }

  @visibleForTesting
  static void debugReset({bool? hardwareHevc, bool? hardwareAv1}) {
    if (hardwareHevc == null && hardwareAv1 == null) {
      _singleton.debugReset();
      return;
    }
    final instance = _singleton.instance ?? VideoDecodeCapabilities._();
    _singleton.debugReset(instance: instance);
    instance._hardwareHevc = hardwareHevc;
    instance._hardwareAv1 = hardwareAv1;
  }
}
