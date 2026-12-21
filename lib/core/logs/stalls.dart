
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class StallLog {
  static const _tick = Duration(milliseconds: 250);
  static Stopwatch? _clock;
  static int _last = 0;
  static File? _file;

  static String get path => '${Directory.systemTemp.path}${Platform.pathSeparator}vyse_stalls.log';

  static void start() {
    if (kIsWeb || _clock != null || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    _file = File(path);
    _trim();
    _note('Vesper Movies started');
    final clock = _clock = Stopwatch()..start();
    Timer.periodic(_tick, (_) {
      final now = clock.elapsedMilliseconds;
      final late = now - _last - _tick.inMilliseconds;
      _last = now;
      if (late >= 1000) _note('held up for ${(late / 1000).toStringAsFixed(1)} s${late > 60000 ? ' (or the computer slept)' : ''}');
    });
  }

  static void _note(String what) {
    try {
      _file?.writeAsStringSync('${DateTime.now().toIso8601String().substring(0, 19)}  $what\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static void _trim() {
    try {
      final f = _file!;
      if (!f.existsSync() || f.lengthSync() < 48 * 1024) return;
      final lines = f.readAsLinesSync();
      f.writeAsStringSync('${lines.skip(lines.length - 300).join('\n')}\n');
    } catch (_) {}
  }
}
