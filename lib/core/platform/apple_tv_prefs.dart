import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

class AppleTvPrefs extends SharedPreferencesStorePlatform {
  AppleTvPrefs(SharedPreferencesStorePlatform defaults, {Future<Directory> Function()? folder, this.flushDelay = const Duration(seconds: 1)})
    : _defaults = defaults,
      _folder = folder ?? getApplicationSupportDirectory;

  static void install() {
    final current = SharedPreferencesStorePlatform.instance;
    if (current is AppleTvPrefs) return;
    final store = AppleTvPrefs(current);
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = AppleTvPrefsAsync(store);
    void now() => unawaited(store.flush());
    AppLifecycleListener(onInactive: now, onHide: now, onPause: now, onDetach: now);
  }

  static const fileName = 'preferences.json';

  static const budget = 256 * 1024;

  static const largest = 16 * 1024;

  static const fileOnly = ['sync.known.'];

  final SharedPreferencesStorePlatform _defaults;
  final Future<Directory> Function() _folder;

  final Duration flushDelay;

  final _data = <String, Object>{};
  final _kept = <String, int>{};
  var _keptCost = 0;
  Future<void>? _loaded;
  File? _file;
  var _dirty = false;
  Timer? _flushTimer;
  Future<void> _defaultsTurn = Future<void>.value();
  Future<void> _fileTurn = Future<void>.value();

  @visibleForTesting
  Map<String, int> get keptInDefaults => Map.unmodifiable(_kept);

  int get defaultsCost => _keptCost;

  static int costOf(String key, Object value) =>
      32 +
      _text(key) +
      switch (value) {
        String s => _text(s),
        List<String> l => l.fold<int>(16, (n, s) => n + 16 + _text(s)),
        _ => 16,
      };

  static int _text(String s) {
    for (final c in s.codeUnits) {
      if (c > 0x7f) return 2 * s.length;
    }
    return s.length;
  }

  static String _bare(String key) => key.startsWith('flutter.') ? key.substring(8) : key;

  static bool _mayKeep(String key, int cost) => cost <= largest && !fileOnly.any(_bare(key).startsWith);

  static Object? _plain(Object? v) => switch (v) {
    bool() || int() || double() || String() => v,
    List l => [for (final x in l) '$x'],
    _ => null,
  };

  static String _typeOf(Object v) => switch (v) {
    bool() => 'Bool',
    int() => 'Int',
    double() => 'Double',
    String() => 'String',
    _ => 'StringList',
  };

  static bool _same(Object? a, Object? b) => a is List && b is List ? listEquals(a, b) : a == b;


  Future<void> _ready() => _loaded ??= _load();

  Future<void> _load() async {
    var defaults = const <String, Object>{};
    try {
      defaults = await _defaults.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: '')));
    } catch (e) {
      debugPrint('Apple TV preferences: UserDefaults could not be read: $e');
    }
    Map<String, Object>? saved;
    try {
      final dir = await _folder();
      final file = _file = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (await file.exists()) saved = _decode(await file.readAsString());
    } catch (e) {
      debugPrint('Apple TV preferences: the file could not be read: $e');
    }
    if (saved != null) _data.addAll(saved);
    for (final e in defaults.entries) {
      final v = _plain(e.value);
      if (v == null) continue;
      _data[e.key] = v;
      final cost = costOf(e.key, v);
      _kept[e.key] = cost;
      _keptCost += cost;
    }
    if (saved == null ? defaults.isNotEmpty : defaults.entries.any((e) => !_same(saved![e.key], _plain(e.value)))) {
      _dirty = true;
      await flush();
    }
    await _trim();
  }

  Future<void> _trim() async {
    final biggestFirst = _kept.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final e in biggestFirst) {
      if (_mayKeep(e.key, e.value) && _keptCost <= budget) continue;
      await _letGo(e.key);
    }
  }

  Future<void> _letGo(String key) async {
    final had = _kept.remove(key);
    if (had == null) return;
    _keptCost -= had;
    try {
      await _defaults.remove(key);
    } catch (_) {}
  }


  static Object _encodable(Object v) => v is double && !v.isFinite ? {'double': '$v'} : v;

  String _encode() => json.encode({
    'v': 1,
    'prefs': {for (final e in _data.entries) e.key: _encodable(e.value)},
  });

  static Map<String, Object>? _decode(String raw) {
    final j = json.decode(raw);
    if (j is! Map || j['prefs'] is! Map) return null;
    final out = <String, Object>{};
    for (final e in (j['prefs'] as Map).entries) {
      Object? v = e.value;
      if (v is Map && v['double'] is String) v = double.tryParse(v['double'] as String);
      final p = _plain(v);
      if (p != null) out['${e.key}'] = p;
    }
    return out;
  }

  void _changed({bool now = false}) {
    _dirty = true;
    if (now) {
      unawaited(flush());
    } else {
      _flushTimer ??= Timer(flushDelay, () => unawaited(flush()));
    }
  }

  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_dirty) {
      _dirty = false;
      _fileTurn = _fileTurn.then((_) => _write());
    }
    return _fileTurn;
  }

  Future<void> _write() async {
    final file = _file;
    if (file == null) return;
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(_encode(), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      _dirty = true;
      debugPrint('Apple TV preferences: the file could not be written: $e');
    }
  }


  Future<void> _inTurn(Future<void> Function() step) {
    final done = _defaultsTurn.then((_) => step());
    _defaultsTurn = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _keep(String key, Object value) => _inTurn(() async {
    final cost = costOf(key, value);
    final had = _kept.remove(key);
    if (had != null) _keptCost -= had;
    if (_mayKeep(key, cost)) {
      if (_keptCost + cost > budget) {
        final bigger = [for (final e in _kept.entries) if (e.value > cost) e]..sort((a, b) => b.value.compareTo(a.value));
        if (bigger.isNotEmpty) await flush();
        for (final e in bigger) {
          if (_keptCost + cost <= budget) break;
          await _letGo(e.key);
        }
      }
      if (_keptCost + cost <= budget) {
        try {
          await _defaults.setValue(_typeOf(value), key, value);
          _kept[key] = cost;
          _keptCost += cost;
          return;
        } catch (_) {
        }
      }
    }
    if (had == null) return;
    await flush();
    try {
      await _defaults.remove(key);
    } catch (_) {}
  });

  Future<void> _forget(Iterable<String> keys) async {
    final gone = [for (final k in keys) if (_data.remove(k) != null) k];
    if (gone.isEmpty) return;
    _changed(now: true);
    await _inTurn(() async {
      for (final k in gone) {
        await _letGo(k);
      }
    });
  }


  Future<Object?> read(String key) async {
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

  Future<void> _set(String valueType, String key, Object value) async {
    await _ready();
    final v = _plain(value);
    if (v == null) throw PlatformException(code: 'InvalidOperation', message: '"$valueType" is not a supported type.');
    _data[key] = v;
    _changed();
    await _keep(key, v);
  }


  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await _set(valueType, key, value);
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    await _ready();
    await _forget([key]);
    return true;
  }

  @override
  Future<bool> clear() => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(ClearParameters(filter: PreferencesFilter(prefix: prefix)));

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    await _ready();
    final f = parameters.filter;
    await _forget([for (final k in _data.keys) if (k.startsWith(f.prefix) && (f.allowList == null || f.allowList!.contains(k))) k]);
    return true;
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

final class AppleTvPrefsAsync extends SharedPreferencesAsyncPlatform {
  AppleTvPrefsAsync(this._store);
  final AppleTvPrefs _store;

  @override
  Future<void> setString(String key, String value, SharedPreferencesOptions options) => _store._set('String', key, value);

  @override
  Future<void> setBool(String key, bool value, SharedPreferencesOptions options) => _store._set('Bool', key, value);

  @override
  Future<void> setDouble(String key, double value, SharedPreferencesOptions options) => _store._set('Double', key, value);

  @override
  Future<void> setInt(String key, int value, SharedPreferencesOptions options) => _store._set('Int', key, value);

  @override
  Future<void> setStringList(String key, List<String> value, SharedPreferencesOptions options) => _store._set('StringList', key, value);

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) async => await _store.read(key) as String?;

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async => await _store.read(key) as bool?;

  @override
  Future<double?> getDouble(String key, SharedPreferencesOptions options) async => await _store.read(key) as double?;

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) async => await _store.read(key) as int?;

  @override
  Future<List<String>?> getStringList(String key, SharedPreferencesOptions options) async => await _store.read(key) as List<String>?;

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
