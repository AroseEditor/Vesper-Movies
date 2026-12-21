import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../app_settings.dart';

abstract final class PlayerEngine {
  static const media3 = 'media3';
  static const mpv = 'mpv';

  static bool get offered => debugOffered ?? (!kIsWeb && Platform.isAndroid && PlatformDetector.isTV());

  @visibleForTesting
  static bool? debugOffered;

  static String get current {
    if (!offered) return mpv;
    return AppSettings.playerEngine.value == mpv ? mpv : media3;
  }

  static bool get isMedia3 => current == media3;

  static void choose(String engine) => AppSettings.playerEngine.set(engine == mpv ? mpv : media3);

  static bool get handOver => AppSettings.mpvHandOver.value;

  static void chooseHandOver(bool on) => AppSettings.mpvHandOver.set(on);

  static const decodeAuto = 'auto';
  static const decodeHardware = 'hardware';
  static const decodeSoftware = 'software';
  static const decodings = [decodeAuto, decodeHardware, decodeSoftware];

  static String get videoDecoding {
    final v = AppSettings.videoDecoding.value;
    return decodings.contains(v) ? v : decodeAuto;
  }

  static void chooseVideoDecoding(String mode) => AppSettings.videoDecoding.set(decodings.contains(mode) ? mode : decodeAuto);

  static String decodingLabel(String mode) => switch (mode) {
    decodeHardware => 'Hardware',
    decodeSoftware => 'Software',
    _ => 'Automatic',
  };

  static String decodingNote(String mode) => switch (mode) {
    decodeHardware => "The TV's own decoders only. A video they can't play goes to mpv",
    decodeSoftware => "Every video decoded in the app (FFmpeg). For a TV whose decoders show a black or broken picture. Slow at 4K",
    _ => "The TV's own decoders, and FFmpeg in the app for a video they can't play, up to 1080p",
  };

  static Listenable get changes => AppSettings.playerEngine;

  static bool get forFullScreen => isMedia3;

  static String handOverNote(({String kind, String reason})? why) {
    final codecs = _codecs(why?.reason ?? '');
    final named = codecs.isEmpty ? '' : ' (${codecs.join(', ')})';
    return switch (why?.kind) {
      'audio' => "Media3 can't play this sound$named · using mpv",
      'video' => "Media3 can't play this picture$named · using mpv",
      'video-too-big' => "This TV's decoder refused a picture this big$named · trying mpv",
      'stream' => 'The stream stalled on Media3 · trying mpv',
      'format' => "Media3 can't read this file · using mpv",
      'stuck' => 'Media3 got stuck · using mpv',
      _ => "Media3 can't play this one · using mpv",
    };
  }

  static const _codecNames = {
    'audio/true-hd': 'TrueHD',
    'audio/vnd.dts': 'DTS',
    'audio/vnd.dts.hd': 'DTS-HD',
    'audio/vnd.dts.hd;profile=lbr': 'DTS Express',
    'audio/vnd.dts.uhd;profile=p2': 'DTS:X',
    'audio/ac3': 'Dolby Digital',
    'audio/eac3': 'Dolby Digital Plus',
    'audio/eac3-joc': 'Dolby Atmos',
    'audio/ac4': 'AC-4',
    'audio/mp4a-latm': 'AAC',
    'audio/mpeg': 'MP3',
    'audio/mpeg-l2': 'MP2',
    'audio/flac': 'FLAC',
    'audio/opus': 'Opus',
    'audio/vorbis': 'Vorbis',
    'audio/alac': 'ALAC',
    'audio/raw': 'PCM',
    'video/hevc': 'HEVC',
    'video/avc': 'H.264',
    'video/dolby-vision': 'Dolby Vision',
    'video/av01': 'AV1',
    'video/x-vnd.on2.vp9': 'VP9',
    'video/x-vnd.on2.vp8': 'VP8',
    'video/mpeg2': 'MPEG-2',
    'video/mp4v-es': 'MPEG-4',
    'video/wvc1': 'VC-1',
  };

  static List<String> codecsIn(String reason) => _codecs(reason);

  static List<String> _codecs(String reason) {
    final out = <String>[];
    for (final m in RegExp(r'(?:audio|video)/[A-Za-z0-9.+\-]+(?:;profile=[a-z0-9]+)?').allMatches(reason)) {
      final name = _codecNames[m[0]!.toLowerCase()];
      if (name != null && !out.contains(name)) out.add(name);
    }
    return out.take(2).toList();
  }
}
