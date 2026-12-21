import 'dart:io' show Platform;

import '../../core/platform/device_channel.dart';
import '../app_settings.dart';
import 'stream_proxy.dart';

abstract final class DecodeCheck {
  static bool? _hardwareAv1;
  static Future<bool?>? _hardwareAv1Flight;
  static bool? debugHardwareAv1;

  static bool? get cachedHardwareAv1 => debugHardwareAv1 ?? _hardwareAv1;

  static Future<bool?> hardwareAv1() async {
    if (debugHardwareAv1 != null) return debugHardwareAv1;
    if (_hardwareAv1 != null) return _hardwareAv1;
    if (!Platform.isAndroid) return null;
    return _hardwareAv1Flight ??= () async {
      try {
        final v = await deviceChannel.invokeMethod<bool>('hasHardwareDecoder', {'mime': 'video/av01'});
        _hardwareAv1 = v;
        return v;
      } catch (_) {
        return null;
      }
    }();
  }

  static bool _isAv1(StreamVariant v) => (v.codecs ?? '').toLowerCase().contains('av01');

  static Future<List<StreamVariant>> playable(List<StreamVariant> all) async {
    if (!Platform.isAndroid && debugAnswers == null) return all;
    final hwAv1 = await hardwareAv1();
    final filterSoftAv1 = AppSettings.avoidSoftwareAv1.value && hwAv1 == false;
    var list = all;
    if (filterSoftAv1) {
      final nonSoftAv1 = [
        for (final v in all)
          if (!(_isAv1(v) && (v.width >= 1920 || v.height >= 1080 || v.frameRate > 30))) v,
      ];
      if (nonSoftAv1.isNotEmpty) list = nonSoftAv1;
    }
    final asked = [for (final v in list) if (_worthAsking(v)) v];
    if (asked.isEmpty) return list;
    List<String> answers;
    try {
      answers = debugAnswers != null
          ? debugAnswers!(asked)
          : [
              for (final a in await deviceChannel.invokeListMethod<Object?>('videoDecodable', {
                    'variants': [
                      for (final v in asked) {'codecs': v.codecs, 'width': v.width, 'height': v.height, 'frameRate': v.frameRate},
                    ],
                  }) ??
                  const <Object?>[])
                '$a',
            ];
    } catch (_) {
      return list;
    }
    if (answers.length != asked.length) return list;
    final verdict = {for (var i = 0; i < asked.length; i++) asked[i].url: answers[i]};
    final kept = [
      for (final v in list)
        if (verdict[v.url] != 'no') verdict[v.url] == 'level' ? v.doubted() : v,
    ];
    return kept.isEmpty ? list : kept;
  }

  static List<String> Function(List<StreamVariant> asked)? debugAnswers;

  static bool _worthAsking(StreamVariant v) =>
      (v.codecs ?? '').trim().isNotEmpty && v.width > 0 && v.height > 0 && (v.width > 2048 || v.height > 1088);
}
