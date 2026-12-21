
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;

import '../data/subtitles/whisper_sync.dart' show WhisperRuntime;

abstract final class SelfTest {
  static String? get asked {
    try {
      final what = Platform.environment['VYSE_SELFTEST'];
      return what == null || what.trim().isEmpty ? null : what;
    } catch (_) {
      return null;
    }
  }

  static Future<Never> run(String what) async {
    var ok = true;
    for (final check in what.split(',').map((c) => c.trim()).where((c) => c.isNotEmpty)) {
      switch (check) {
        case 'whisper':
          ok = _whisper() && ok;
        case 'nowplaying':
          ok = await _nowPlaying() && ok;
        default:
          _say('unknown check "$check"');
          ok = false;
      }
    }
    _say(ok ? 'passed' : 'failed');
    await stdout.flush();
    exit(ok ? 0 : 1);
  }

  static void _say(String line) => stdout.writeln('VYSE_SELFTEST $line');

  static Future<bool> _nowPlaying() async {
    if (!Platform.isWindows) {
      _say('nowplaying: only checked on Windows');
      return false;
    }
    WidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('vyse/now_playing');
    final hold = int.tryParse(Platform.environment['VYSE_SELFTEST_HOLD'] ?? '') ?? 8;
    final heard = <String>[];
    channel.setMethodCallHandler((call) async {
      heard.add(call.arguments == null ? call.method : '${call.method} ${call.arguments}');
      return null;
    });
    void report(String state) {
      final out = Platform.environment['VYSE_SELFTEST_OUT'];
      if (out == null || out.isEmpty) return;
      try {
        File(out).writeAsStringSync('$state\n${heard.join('\n')}\n');
      } catch (_) {}
    }

    try {
      await channel.invokeMethod<void>('update', {
        'kind': 'music',
        'items': [
          {'id': 'selftest', 'title': 'Vesper Movies self-test song', 'artist': 'Vesper Movies self-test artist', 'album': 'Vesper Movies self-test album', 'art': '', 'durationMs': 200000},
        ],
        'index': 0,
        'playing': true,
        'buffering': false,
        'positionMs': 5000,
        'durationMs': 200000,
        'speed': 1.0,
        'canNext': true,
        'canPrevious': true,
      });
      _say('nowplaying: shown for $hold s');
      report('shown');
      await Future<void>.delayed(Duration(seconds: hold));
      await channel.invokeMethod<void>('clear');
      _say('nowplaying: taken away; heard: ${heard.isEmpty ? 'nothing' : heard.join(', ')}');
      report('taken away');
      return true;
    } catch (e) {
      _say('nowplaying: $e');
      return false;
    }
  }

  static const _bridge = [
    'vysetv_whisper_open',
    'vysetv_whisper_close',
    'vysetv_whisper_abort',
    'vysetv_whisper_transcribe',
    'vysetv_whisper_free',
    'vysetv_vad_probs',
  ];

  static bool _whisper() {
    final DynamicLibrary lib;
    try {
      lib = WhisperRuntime.open();
    } catch (e) {
      _say('whisper: no library ($e)');
      return false;
    }
    final missing = [for (final name in _bridge) if (!lib.providesSymbol(name)) name];
    if (missing.isNotEmpty) {
      _say('whisper: not found: ${missing.join(', ')}');
      return false;
    }
    _say('whisper: all ${_bridge.length} functions found; WhisperRuntime.available: ${WhisperRuntime.available}');
    if (!WhisperRuntime.available) return false;
    final model = Platform.environment['VYSE_SELFTEST_MODEL'];
    if (model == null || model.isEmpty) return true;
    return _listen(lib, model);
  }

  static bool _listen(DynamicLibrary lib, String model) {
    final open = lib.lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>(
        'vysetv_whisper_open');
    final close = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('vysetv_whisper_close');
    final run = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Int32),
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, int)>('vysetv_whisper_transcribe');
    final free = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('vysetv_whisper_free');

    final watch = Stopwatch()..start();
    final path = model.toNativeUtf8();
    final handle = open(path, 0);
    calloc.free(path);
    if (handle == nullptr) {
      _say('whisper: could not load $model');
      return false;
    }
    _say('whisper: model loaded in ${watch.elapsedMilliseconds} ms');
    const samples = 16000 * 2;
    final pcm = calloc<Float>(samples);
    final lang = 'en'.toNativeUtf8();
    watch.reset();
    final answer = run(handle, pcm, samples, lang, 0);
    calloc.free(pcm);
    calloc.free(lang);
    var ok = false;
    if (answer == nullptr) {
      _say('whisper: listening gave no answer');
    } else {
      final bytes = answer.cast<Uint8>();
      var n = 0;
      while (bytes[n] != 0) {
        n++;
      }
      final text = utf8.decode(bytes.asTypedList(n), allowMalformed: true);
      free(answer);
      try {
        final heard = jsonDecode(text);
        ok = heard is Map && heard['words'] is List;
        _say('whisper: listened in ${watch.elapsedMilliseconds} ms: '
            '${(heard is Map && heard['words'] is List) ? '${(heard['words'] as List).length} words' : 'an answer without words'}');
      } catch (e) {
        _say('whisper: the answer is not JSON ($e): ${text.length > 300 ? text.substring(0, 300) : text}');
      }
    }
    close(handle);
    return ok;
  }
}
