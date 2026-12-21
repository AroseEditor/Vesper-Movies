import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'support/app_logger.dart';

class SubtitleFont {
  const SubtitleFont({required this.asset, required this.fileName, required this.length});

  final String asset;
  final String fileName;
  final int length;
}

class SubtitleFontLoader {
  static const String _fontName = 'Go Noto Current-Regular';

  static const List<SubtitleFont> fonts = [
    SubtitleFont(
      asset: 'assets/go-noto-current-regular.ttf',
      fileName: 'go-noto-current-regular.ttf',
      length: 14700060,
    ),
    SubtitleFont(asset: 'assets/go-noto-kurrent-hangul.ttf', fileName: 'go-noto-kurrent-hangul.ttf', length: 1976696),
  ];

  static const String _partialSuffix = '.partial';

  static Future<String?>? _cachedFontDir;

  static Future<String?> loadSubtitleFont() {
    return _cachedFontDir ??= _loadSubtitleFontOnce();
  }

  @visibleForTesting
  static void resetForTesting() {
    _cachedFontDir = null;
  }

  static Future<String?> _loadSubtitleFontOnce() async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final fontDir = Directory(path.join(cacheDir.path, 'subtitle_fonts'));
      await fontDir.create(recursive: true);

      final expected = {for (final font in fonts) font.fileName: font.length};
      final current = <String>{};
      await for (final entry in fontDir.list(followLinks: false)) {
        final name = path.basename(entry.path);
        if (entry is File && expected[name] == await entry.length()) {
          current.add(name);
        } else {
          await entry.delete(recursive: true);
        }
      }

      for (final font in fonts) {
        if (current.contains(font.fileName)) continue;
        final data = await rootBundle.load(font.asset);
        final partial = File(path.join(fontDir.path, font.fileName + _partialSuffix));
        await partial.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
        await partial.rename(path.join(fontDir.path, font.fileName));
      }

      return fontDir.path;
    } catch (e, st) {
      appLogger.w('Failed to load subtitle font', error: e, stackTrace: st);
      return null;
    }
  }

  static String get fontName => _fontName;
}
