
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class StartLog {
  static File? _file;
  static bool _opened = false;

  static String get path => '${Directory.systemTemp.path}${Platform.pathSeparator}vyse_start.log';

  static bool get _kept => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static void note(String what) {
    debugPrint('Vesper Movies start: $what');
    if (!_kept) return;
    try {
      final file = _file ??= File(path);
      if (!_opened) {
        _opened = true;
        _trim(file);
      }
      file.writeAsStringSync('${DateTime.now().toIso8601String().substring(0, 19)}  $what\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static void failed(String step, Object error, StackTrace stack) => note('$step failed: ${describe(error)}${_where(stack)}');

  static String describe(Object error) {
    if (error is FormatException) return 'FormatException${error.offset == null ? '' : ' at ${error.offset}'}';
    if (error is FileSystemException) return 'FileSystemException (${error.osError?.errorCode ?? 'no code'})';
    final text = '$error'.replaceAll(RegExp(r'\s+'), ' ');
    return '${error.runtimeType}: ${text.length > 160 ? '${text.substring(0, 160)}...' : text}';
  }

  static String _where(StackTrace stack) {
    final frames = '$stack'.split('\n').where((l) => l.trim().isNotEmpty).take(4).map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim());
    return frames.isEmpty ? '' : '  [${frames.join(' | ')}]';
  }

  static Future<void> step(String name, FutureOr<void> Function() step) async {
    final slow = Timer(const Duration(seconds: 10), () => note('still waiting for $name after 10 s'));
    try {
      await step();
    } catch (e, s) {
      failed(name, e, s);
    } finally {
      slow.cancel();
    }
  }

  static void _trim(File file) {
    try {
      if (!file.existsSync()) return;
      final lines = file.readAsLinesSync();
      if (lines.length > 200) file.writeAsStringSync('${lines.sublist(lines.length - 150).join('\n')}\n', flush: true);
    } catch (_) {}
  }
}
