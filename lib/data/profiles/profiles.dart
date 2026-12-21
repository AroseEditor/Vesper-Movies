
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_settings.dart';
import '../trackers/token_store.dart';
import '../trackers/tracker.dart';

class Profile {
  const Profile({required this.id, required this.name, this.color = 0});
  final String id;
  final String name;

  final int color;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'color': color};
  static Profile? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return Profile(id: j['id'] as String, name: '${j['name'] ?? 'Profile'}', color: (j['color'] as num?)?.toInt() ?? 0);
  }

  Profile copyWith({String? name, int? color}) => Profile(id: id, name: name ?? this.name, color: color ?? this.color);
}

abstract final class Profiles {
  static const most = 5;

  static const colors = [0xFF4F7CFF, 0xFFE5484D, 0xFF2EB67D, 0xFFF5A524, 0xFFA855F7, 0xFF14B8C4, 0xFFEC4899, 0xFF8B9BB4];

  static const _listKey = 'vyse.profiles.list';
  static const _activeKey = 'vyse.profiles.active';
  static const _nextKey = 'vyse.profiles.next';
  static const _askKey = 'vyse.profiles.ask';
  static const _pickedKey = 'vyse.profiles.picked';

  static final list = ValueNotifier<List<Profile>>(const []);

  static final active = ValueNotifier<String?>(null);

  static final ask = ValueNotifier<bool>(true);

  static Profile? get current => list.value.where((p) => p.id == active.value).firstOrNull;

  static bool get askNow => list.value.length > 1 && ask.value;

  @visibleForTesting
  static bool mine(String k) {
    if (k.startsWith('vyse.profiles.') || k.startsWith('device.')) return false;
    return AppSettings.keys.contains(k) ||
        k == 'watch.progress' ||
        k == 'watch.upNext' ||
        k == 'mylist.items' ||
        k.startsWith('music.') ||
        k.startsWith('manga.') ||
        k.startsWith('novel.') ||
        k.startsWith('radio.') ||
        k.startsWith('ai_trans.') ||
        k == 'audiobooks.recents' ||
        k.startsWith('live_tv_favorite_') ||
        k == 'iptv.vod.places' ||
        k.startsWith('trackers.');
  }

  static Future<void> prepare() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _read(prefs);
      final next = prefs.getString(_nextKey);
      await prefs.remove(_pickedKey);
      if (next == null) return;
      await prefs.remove(_nextKey);
      final from = active.value;
      if (from == null || next == from || !list.value.any((p) => p.id == next)) return;
      await _swap(prefs, from: from, to: next);
      active.value = next;
      await prefs.setString(_activeKey, next);
    } catch (e) {
      debugPrint('Profiles: $e');
    }
  }

  static void _read(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_listKey);
      final l = raw == null ? const [] : (json.decode(raw) as List);
      list.value = [for (final j in l) ?Profile.fromJson(j)];
    } catch (_) {
      list.value = const [];
    }
    final a = prefs.getString(_activeKey);
    active.value = list.value.any((p) => p.id == a) ? a : list.value.firstOrNull?.id;
    ask.value = prefs.getBool(_askKey) ?? true;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_listKey, json.encode([for (final p in list.value) p.toJson()]));
    if (active.value != null) await prefs.setString(_activeKey, active.value!);
    await prefs.setBool(_askKey, ask.value);
  }

  static Future<void> setAsk(bool on) async {
    ask.value = on;
    await _save();
  }

  static int _made = 0;
  static String _newId() {
    String id;
    do {
      id = 'p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_made++).toRadixString(36)}';
    } while (list.value.any((p) => p.id == id));
    return id;
  }

  static Future<Profile?> add(String name, {int color = 1, bool copySettings = true, Set<String> settingKeys = const {}, String youName = 'You'}) async {
    if (list.value.length >= most) return null;
    final prefs = await SharedPreferences.getInstance();
    var l = [...list.value];
    if (l.isEmpty) {
      final me = Profile(id: _newId(), name: youName, color: 0);
      l = [me];
      active.value = me.id;
    }
    final p = Profile(id: _newId(), name: name.trim().isEmpty ? 'Profile ${l.length + 1}' : name.trim(), color: color);
    final prefsOut = <String, Object?>{};
    if (copySettings) {
      for (final k in prefs.getKeys()) {
        if (!mine(k) || !settingKeys.contains(k)) continue;
        prefsOut[k] = _value(prefs.get(k));
      }
    }
    await _write(p.id, {'prefs': prefsOut, 'tokens': const {}, 'outbox': null});
    list.value = [...l, p];
    await _save();
    return p;
  }

  static Future<void> rename(String id, {String? name, int? color}) async {
    list.value = [for (final p in list.value) p.id == id ? p.copyWith(name: name, color: color) : p];
    await _save();
  }

  static Future<bool> remove(String id) async {
    if (id == active.value) return false;
    list.value = [for (final p in list.value) if (p.id != id) p];
    try {
      final f = await _file(id);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    if (list.value.length == 1) list.value = const [];
    await _save();
    return true;
  }

  static Future<void> swapTo(String id) async {
    final from = active.value;
    if (from == null || id == from || !list.value.any((p) => p.id == id)) return;
    final prefs = await SharedPreferences.getInstance();
    await _swap(prefs, from: from, to: id);
    active.value = id;
    await _save();
  }

  @visibleForTesting
  static Directory? debugDir;


  static Future<Directory> _support() async => debugDir ?? await getApplicationSupportDirectory();

  static Future<File> _file(String id) async {
    final dir = Directory('${(await _support()).path}${Platform.pathSeparator}profiles');
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$id.json');
  }

  static Future<void> _write(String id, Map<String, Object?> data) async {
    final f = await _file(id);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json.encode(data), flush: true);
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
  }

  static Object? _value(Object? v) => v is List ? [for (final x in v) '$x'] : v;

  static Future<File> _outbox() async => File('${(await _support()).path}${Platform.pathSeparator}tracker_outbox.json');

  static Future<void> _put(SharedPreferences prefs, String k, Object? v) async {
    if (v is bool) {
      await prefs.setBool(k, v);
    } else if (v is int) {
      await prefs.setInt(k, v);
    } else if (v is double) {
      await prefs.setDouble(k, v);
    } else if (v is String) {
      await prefs.setString(k, v);
    } else if (v is List) {
      await prefs.setStringList(k, [for (final x in v) '$x']);
    }
  }

  static Future<void> _swap(SharedPreferences prefs, {required String from, required String to}) async {
    final keep = <String, Object?>{};
    for (final k in prefs.getKeys()) {
      if (mine(k)) keep[k] = _value(prefs.get(k));
    }
    final tokens = <String, Object?>{};
    for (final id in TrackerId.values) {
      final t = await TokenStore.read(id);
      if (t != null) tokens[id.name] = t.toJson();
    }
    final outbox = await _outbox();
    final pending = await outbox.exists() ? await outbox.readAsString() : null;
    await _write(from, {'prefs': keep, 'tokens': tokens, 'outbox': pending});

    final f = await _file(to);
    final Map<String, dynamic> theirs = await f.exists() ? (json.decode(await f.readAsString()) as Map<String, dynamic>) : const {};
    for (final k in keep.keys) {
      await prefs.remove(k);
    }
    final p = (theirs['prefs'] as Map?) ?? const {};
    for (final e in p.entries) {
      final k = '${e.key}';
      if (k.startsWith('vyse.profiles.') || k.startsWith('device.')) continue;
      if (mine(k) || !prefs.containsKey(k)) await _put(prefs, k, e.value);
    }
    final t = (theirs['tokens'] as Map?) ?? const {};
    for (final id in TrackerId.values) {
      final j = t[id.name];
      if (j is Map) {
        await TokenStore.write(id, TrackerToken.fromJson(Map<String, dynamic>.from(j)));
      } else {
        await TokenStore.delete(id);
      }
    }
    final o = theirs['outbox'];
    if (o is String) {
      await outbox.writeAsString(o, flush: true);
    } else if (await outbox.exists()) {
      await outbox.delete();
    }
  }
}
