import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

import '../logs/start_log.dart';
import 'tizen_tv.dart' show LinuxTv;

enum PrefsRepairKind {
  salvaged,

  fromCopy,

  startedNew,
}

class PrefsRepair {
  const PrefsRepair(this.kind, this.kept);
  final PrefsRepairKind kind;

  final int kept;
}

class ComputerPrefs extends SharedPreferencesStorePlatform {
  ComputerPrefs({Future<Directory> Function()? folder}) : _folder = folder ?? getApplicationSupportDirectory;

  static void install() {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux) || LinuxTv.isTv) return;
    if (SharedPreferencesStorePlatform.instance is ComputerPrefs) return;
    final store = ComputerPrefs();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = ComputerPrefsAsync(store);
  }

  static const fileName = 'shared_preferences.json';

  static PrefsRepair? repair;

  final Future<Directory> Function() _folder;
  final _data = <String, Object>{};
  Future<void>? _loaded;
  File? _file;

  var _leaveFileAlone = false;
  var _unsaved = false;
  Completer<bool>? _writing;

  @visibleForTesting
  Future<void> copyMade = Future<void>.value();

  @visibleForTesting
  int writes = 0;


  Future<void> _ready() => _loaded ??= _load();

  Future<void> _load() async {
    try {
      final dir = await _folder();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = _file = File('${dir.path}${Platform.pathSeparator}$fileName');
      _sweep(dir);
      if (!file.existsSync()) return;
      List<int>? bytes;
      for (var attempt = 0; bytes == null && attempt < 6; attempt++) {
        try {
          bytes = file.readAsBytesSync();
        } on FileSystemException catch (e) {
          if (attempt == 5) {
            _leaveFileAlone = true;
            StartLog.note('the settings file could not be opened (${StartLog.describe(e)}): started without it, and left it as it is');
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      _take(file, bytes!);
    } catch (e, s) {
      _file = null;
      StartLog.failed('the settings folder', e, s);
    }
  }

  void _take(File file, List<int> bytes) {
    final whole = bytes.isEmpty ? null : readWhole(bytes);
    if (whole != null) {
      _data.addAll(whole);
      copyMade = _keepCopy(file, bytes);
      return;
    }
    Map<String, Object>? copy;
    try {
      final bak = File('${file.path}.bak');
      if (bak.existsSync()) copy = readWhole(bak.readAsBytesSync());
    } catch (_) {}
    if (bytes.isEmpty && copy == null) return;
    final salvaged = bytes.isEmpty ? const <String, Object>{} : salvage(bytes);
    if (copy != null) _data.addAll(copy);
    _data.addAll(salvaged);
    final kind = salvaged.isNotEmpty ? PrefsRepairKind.salvaged : (copy != null ? PrefsRepairKind.fromCopy : PrefsRepairKind.startedNew);
    repair = PrefsRepair(kind, _data.length);
    StartLog.note(
      'the settings file did not read (${_shape(bytes)}): ${salvaged.length} values read from it, '
      '${copy == null ? 'no copy' : 'a copy with ${copy.length}'}; started with ${_data.length}',
    );
    if (bytes.isNotEmpty) {
      try {
        file.copySync('${file.path}.damaged');
      } catch (_) {}
    }
    _write();
  }

  static String _shape(List<int> bytes) {
    if (bytes.isEmpty) return 'empty';
    final zeros = bytes.every((b) => b == 0);
    var text = true;
    try {
      utf8.decode(bytes);
    } on FormatException {
      text = false;
    }
    return '${bytes.length} bytes${zeros ? ', every one zero' : (text ? '' : ', not text')}';
  }

  @visibleForTesting
  static Map<String, Object>? readWhole(List<int> bytes) {
    try {
      final j = const Utf8Decoder().fuse(const JsonDecoder()).convert(bytes);
      return j is Map ? _plainAll(j) : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, Object> _plainAll(Map<dynamic, dynamic> j) {
    final out = <String, Object>{};
    for (final e in j.entries) {
      final v = _plain(e.value);
      if (e.key is String && v != null) out[e.key as String] = v;
    }
    return out;
  }

  static Object? _plain(Object? v) => switch (v) {
    bool() || int() || String() => v,
    double d => d.isFinite ? d : null,
    List<dynamic> l => <String>[for (final x in l) x is String ? x : '$x'],
    _ => null,
  };

  static bool _same(Object? a, Object? b) => a is List && b is List ? listEquals(a, b) : a == b;

  @visibleForTesting
  static Map<String, Object> salvage(List<int> bytes) {
    final out = <String, Object>{};
    final s = utf8.decode(bytes, allowMalformed: true);
    var i = _skipSpace(s, 0);
    if (i >= s.length || s.codeUnitAt(i) != 0x7B ) return out;
    i++;
    while (true) {
      final keyStart = _skipSpace(s, i);
      if (keyStart >= s.length || s.codeUnitAt(keyStart) != 0x22 ) break;
      final keyEnd = _stringEnd(s, keyStart);
      if (keyEnd < 0) break;
      final colon = _skipSpace(s, keyEnd);
      if (colon >= s.length || s.codeUnitAt(colon) != 0x3A ) break;
      final from = _skipSpace(s, colon + 1);
      final to = _valueEnd(s, from);
      if (to < 0) break;
      final next = _skipSpace(s, to);
      if (next >= s.length) break;
      final after = s.codeUnitAt(next);
      if (after != 0x2C  && after != 0x7D ) break;
      try {
        final key = json.decode(s.substring(keyStart, keyEnd));
        final value = _plain(json.decode(s.substring(from, to)));
        if (key is String && value != null) out[key] = value;
      } catch (_) {
        break;
      }
      if (after == 0x7D) break;
      i = next + 1;
    }
    return out;
  }

  static int _skipSpace(String s, int i) {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09) break;
      i++;
    }
    return i;
  }

  static int _stringEnd(String s, int i) {
    for (var j = i + 1; j < s.length; j++) {
      final c = s.codeUnitAt(j);
      if (c == 0x5C ) {
        j++;
      } else if (c == 0x22) {
        return j + 1;
      }
    }
    return -1;
  }

  static int _valueEnd(String s, int i) {
    if (i >= s.length) return -1;
    final c = s.codeUnitAt(i);
    if (c == 0x22) return _stringEnd(s, i);
    if (c == 0x5B  || c == 0x7B) {
      var depth = 0;
      var j = i;
      while (j < s.length) {
        final d = s.codeUnitAt(j);
        if (d == 0x22) {
          j = _stringEnd(s, j);
          if (j < 0) return -1;
          continue;
        }
        if (d == 0x5B || d == 0x7B) depth++;
        if (d == 0x5D  || d == 0x7D) {
          depth--;
          if (depth == 0) return j + 1;
        }
        j++;
      }
      return -1;
    }
    var j = i;
    while (j < s.length) {
      final d = s.codeUnitAt(j);
      if (d == 0x2C || d == 0x7D || d == 0x5D || d <= 0x20) break;
      j++;
    }
    return j > i ? j : -1;
  }


  Future<void> _keepCopy(File file, List<int> bytes) async {
    try {
      final tmp = File('${file.path}.bak.$pid.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename('${file.path}.bak');
    } catch (_) {}
  }

  void _sweep(Directory dir) {
    try {
      final old = DateTime.now().subtract(const Duration(minutes: 2));
      for (final e in dir.listSync(followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1);
        if (!name.startsWith('$fileName.') || !name.endsWith('.tmp')) continue;
        try {
          if (e.statSync().modified.isBefore(old)) e.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<bool> _changed() {
    final waiting = _writing;
    if (waiting != null) return waiting.future;
    final done = _writing = Completer<bool>();
    scheduleMicrotask(() {
      _writing = null;
      done.complete(_write());
    });
    return done.future;
  }

  bool _write() {
    final file = _file;
    if (file == null || _leaveFileAlone) return false;
    try {
      final bytes = JsonUtf8Encoder().convert(_data);
      final tmp = File('${file.path}.$pid.tmp');
      tmp.writeAsBytesSync(bytes);
      var moved = false;
      for (var attempt = 0; !moved && attempt < 5; attempt++) {
        try {
          tmp.renameSync(file.path);
          moved = true;
        } on FileSystemException {
          if (attempt < 4) sleep(const Duration(milliseconds: 3));
        }
      }
      if (!moved) {
        file.writeAsBytesSync(bytes);
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
      writes++;
      _unsaved = false;
      return true;
    } catch (e) {
      _unsaved = true;
      debugPrint('Settings: the file could not be written: ${StartLog.describe(e)}');
      return false;
    }
  }


  Future<Object?> _read(String key) async {
    await _ready();
    final v = _data[key];
    return v is List<String> ? List<String>.of(v) : v;
  }

  Future<Map<String, Object>> _where(bool Function(String key) wanted) async {
    await _ready();
    return {
      for (final e in _data.entries)
        if (wanted(e.key)) e.key: e.value is List<String> ? List<String>.of(e.value as List<String>) : e.value,
    };
  }

  Future<bool> _set(String key, Object value) async {
    await _ready();
    final v = _plain(value);
    if (v == null) return false;
    if (!_unsaved && _data.containsKey(key) && _same(_data[key], v)) return true;
    _data[key] = v is List<String> ? List<String>.of(v) : v;
    return _changed();
  }

  Future<bool> _forget(Iterable<String> keys) async {
    await _ready();
    var gone = false;
    for (final k in keys.toList()) {
      if (_data.remove(k) != null) gone = true;
    }
    if (!gone && !_unsaved) return true;
    return _changed();
  }


  @override
  Future<bool> setValue(String valueType, String key, Object value) => _set(key, value);

  @override
  Future<bool> remove(String key) => _forget([key]);

  @override
  Future<bool> clear() => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: prefix)));

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    await _ready();
    final f = parameters.filter;
    return _forget([for (final k in _data.keys) if (k.startsWith(f.prefix) && (f.allowList == null || f.allowList!.contains(k))) k]);
  }

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<Map<String, Object>> getAllWithPrefix(String prefix) => getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: prefix)));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) {
    final f = parameters.filter;
    return _where((k) => k.startsWith(f.prefix) && (f.allowList == null || f.allowList!.contains(k)));
  }
}

final class ComputerPrefsAsync extends SharedPreferencesAsyncPlatform {
  ComputerPrefsAsync(this._store);
  final ComputerPrefs _store;

  @override
  Future<void> setString(String key, String value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setBool(String key, bool value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setDouble(String key, double value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setInt(String key, int value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<void> setStringList(String key, List<String> value, SharedPreferencesOptions options) => _store._set(key, value);

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) async => await _store._read(key) as String?;

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async => await _store._read(key) as bool?;

  @override
  Future<double?> getDouble(String key, SharedPreferencesOptions options) async => await _store._read(key) as double?;

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) async => await _store._read(key) as int?;

  @override
  Future<List<String>?> getStringList(String key, SharedPreferencesOptions options) async => await _store._read(key) as List<String>?;

  @override
  Future<void> clear(ClearPreferencesParameters parameters, SharedPreferencesOptions options) async {
    final allow = parameters.filter.allowList;
    await _store._ready();
    await _store._forget([for (final k in _store._data.keys) if (allow == null || allow.contains(k)) k]);
  }

  @override
  Future<Map<String, Object>> getPreferences(GetPreferencesParameters parameters, SharedPreferencesOptions options) {
    final allow = parameters.filter.allowList;
    return _store._where((k) => allow == null || allow.contains(k));
  }

  @override
  Future<Set<String>> getKeys(GetPreferencesParameters parameters, SharedPreferencesOptions options) async =>
      (await getPreferences(parameters, options)).keys.toSet();
}
