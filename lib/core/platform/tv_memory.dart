
import 'package:flutter/widgets.dart';

abstract final class TvMemory {
  static int _films = 0;
  static int? _keptBytes;
  static int? _keptCount;

  static const filmBytes = 24 << 20;

  static void filmOpened() {
    if (_films++ > 0) return;
    try {
      final cache = PaintingBinding.instance.imageCache;
      _keptBytes = cache.maximumSizeBytes;
      _keptCount = cache.maximumSize;
      cache.clear();
      cache.maximumSizeBytes = filmBytes;
      cache.maximumSize = 120;
    } catch (_) {
    }
  }

  static void filmClosed() {
    if (_films == 0) return;
    if (--_films > 0) return;
    try {
      final cache = PaintingBinding.instance.imageCache;
      if (_keptBytes != null) cache.maximumSizeBytes = _keptBytes!;
      if (_keptCount != null) cache.maximumSize = _keptCount!;
    } catch (_) {}
    _keptBytes = null;
    _keptCount = null;
  }

  @visibleForTesting
  static int get debugFilms => _films;
}
