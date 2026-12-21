import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

class TvSecrets extends FlutterSecureStoragePlatform {
  TvSecrets(this._tv, {Future<Directory> Function()? folder, this.wait = const Duration(seconds: 6)})
    : _folder = folder ?? getApplicationSupportDirectory;

  static void install() {
    final current = FlutterSecureStoragePlatform.instance;
    if (current is TvSecrets) return;
    FlutterSecureStoragePlatform.instance = TvSecrets(current);
  }

  static const fileName = 'keychain.json';

  static const _probe = 'vyse.keychain.probe';
  static const _none = <String, String>{};

  final FlutterSecureStoragePlatform _tv;
  final Future<Directory> Function() _folder;

  final Duration wait;

  Future<bool>? _decided;
  bool _useTv = false;
  Map<String, String>? _kept;
  Future<void> _turn = Future<void>.value();

  Future<bool> get sealedByTheTv async {
    await _ready();
    return _useTv;
  }

  Future<void> _ready() => _decided ??= _decide();

  Future<bool> _decide() async {
    var hasFile = false;
    try {
      hasFile = await _exists(await _file());
    } catch (_) {
    }
    if (hasFile) {
      await _read();
      unawaited(_tryTheTvAgain());
      return _useTv = false;
    }
    if (await _tvKeeps() || await _tvHolds()) return _useTv = true;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (await _tvKeeps()) return _useTv = true;
    _kept = <String, String>{};
    await _oneAtATime(_save);
    return _useTv = false;
  }

  Future<void> _tryTheTvAgain() async {
    if (!await _tvKeeps()) return;
    await _oneAtATime(_moveIntoTheTv);
  }

  Future<bool> _tvKeeps() async {
    try {
      final value = 'kept-${DateTime.now().microsecondsSinceEpoch}';
      await _tv.write(key: _probe, value: value, options: _none).timeout(wait);
      final back = await _tv.read(key: _probe, options: _none).timeout(wait);
      if (back != value) return false;
      await _tv.delete(key: _probe, options: _none).timeout(wait);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tvHolds() async {
    try {
      final all = await _tv.readAll(options: _none).timeout(wait);
      return all.keys.any((k) => k != _probe);
    } catch (_) {
      return false;
    }
  }

  Future<void> _moveIntoTheTv() async {
    final all = await _read();
    try {
      for (final entry in all.entries) {
        if (entry.value.isEmpty) continue;
        await _tv.write(key: entry.key, value: entry.value, options: _none).timeout(wait);
        if (await _tv.read(key: entry.key, options: _none).timeout(wait) != entry.value) return;
      }
      final file = await _file();
      if (await _exists(file)) await file.delete();
    } catch (_) {
      return;
    }
    _useTv = true;
  }


  Future<File> _file() async => File('${(await _folder()).path}${Platform.pathSeparator}$fileName');

  static Future<bool> _exists(File file) async {
    try {
      return await file.exists();
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, String>> _read() async {
    final had = _kept;
    if (had != null) return had;
    final out = <String, String>{};
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (key is String && value is String) out[key] = value;
          });
        }
      }
    } catch (_) {
    }
    return _kept = out;
  }

  Future<void> _save() async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final next = File('${file.path}.new');
      await next.writeAsString(jsonEncode(_kept ?? _none), flush: true);
      await next.rename(file.path);
    } catch (e) {
      stderr.writeln('[vyse] sign-ins and keys could not be saved: $e');
    }
  }

  Future<T> _oneAtATime<T>(Future<T> Function() work) {
    final done = _turn.then((_) => work());
    _turn = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _change(void Function(Map<String, String> all) how) => _oneAtATime(() async {
    how(await _read());
    await _save();
  });


  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.write(key: key, value: value, options: options);
    await _change((all) => all[key] = value);
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.read(key: key, options: options);
    return (await _read())[key];
  }

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.containsKey(key: key, options: options);
    return (await _read()).containsKey(key);
  }

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.delete(key: key, options: options);
    await _change((all) => all.remove(key));
  }

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.readAll(options: options);
    return Map<String, String>.of(await _read());
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    await _ready();
    if (_useTv) return _tv.deleteAll(options: options);
    await _change((all) => all.clear());
  }
}
