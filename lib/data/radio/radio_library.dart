import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/radio/radio_station.dart';

class RadioLibrary {
  RadioLibrary._();

  static const _favsKey = 'radio.favorites';
  static const _recentsKey = 'radio.recents';
  static const _customKey = 'radio.custom';

  static final favorites = ValueNotifier<List<RadioStation>>(const []);
  static final recents = ValueNotifier<List<RadioStation>>(const []);
  static final custom = ValueNotifier<List<RadioStation>>(const []);

  static bool _loaded = false;

  static Future<void> reload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      favorites.value = _decodeList(prefs.getString(_favsKey));
      recents.value = _decodeList(prefs.getString(_recentsKey));
      custom.value = _decodeList(prefs.getString(_customKey));
      _loaded = true;
    } catch (_) {}
  }

  static Future<void> _ensureLoaded() async {
    if (!_loaded) await reload();
  }

  static bool isFavorite(String id) => favorites.value.any((s) => s.id == id);

  static Future<void> setFavorite(RadioStation station, bool fav) async {
    await _ensureLoaded();
    final next = [...favorites.value]..removeWhere((s) => s.id == station.id);
    if (fav) next.insert(0, station);
    favorites.value = next;
    await _save(_favsKey, next);
  }

  static Future<void> toggleFavorite(RadioStation station) => setFavorite(station, !isFavorite(station.id));

  static Future<void> recordRecent(RadioStation station) async {
    await _ensureLoaded();
    final next = [station, ...recents.value.where((s) => s.id != station.id)].take(30).toList();
    recents.value = next;
    await _save(_recentsKey, next);
  }

  static Future<void> clearRecents() async {
    await _ensureLoaded();
    recents.value = const [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_recentsKey);
  }

  static Future<void> addCustom(RadioStation station) async {
    await _ensureLoaded();
    final next = [station, ...custom.value.where((s) => s.id != station.id)];
    custom.value = next;
    await _save(_customKey, next);
  }

  static Future<void> removeCustom(String id) async {
    await _ensureLoaded();
    final next = custom.value.where((s) => s.id != id).toList();
    custom.value = next;
    await _save(_customKey, next);
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await _ensureLoaded();
    return {
      for (final s in favorites.value) s.id: s.toJson(),
    };
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    await _ensureLoaded();
    final cur = [...favorites.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = RadioStation.fromJson(data);
      if (parsed.id.isEmpty || parsed.streamUrl.isEmpty) return;
      final idx = cur.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        cur[idx] = parsed;
      } else {
        cur.insert(0, parsed);
      }
    }
    favorites.value = cur;
    await _save(_favsKey, cur);
  }

  static Future<Map<String, Map<String, dynamic>>> syncCustomSnapshot() async {
    await _ensureLoaded();
    return {
      for (final s in custom.value) s.id: s.toJson(),
    };
  }

  static Future<void> syncCustomApply(String id, Map<String, dynamic>? data) async {
    await _ensureLoaded();
    final cur = [...custom.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = RadioStation.fromJson(data);
      if (parsed.id.isEmpty || parsed.streamUrl.isEmpty) return;
      final idx = cur.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        cur[idx] = parsed;
      } else {
        cur.insert(0, parsed);
      }
    }
    custom.value = cur;
    await _save(_customKey, cur);
  }

  static Future<Map<String, Map<String, dynamic>>> syncRecentsSnapshot() async {
    await _ensureLoaded();
    return {
      for (final s in recents.value) s.id: s.toJson(),
    };
  }

  static Future<void> syncRecentsApply(String id, Map<String, dynamic>? data) async {
    await _ensureLoaded();
    final cur = [...recents.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = RadioStation.fromJson(data);
      if (parsed.id.isEmpty || parsed.streamUrl.isEmpty) return;
      cur.removeWhere((e) => e.id == id);
      cur.insert(0, parsed);
      if (cur.length > 30) cur.removeRange(30, cur.length);
    }
    recents.value = cur;
    await _save(_recentsKey, cur);
  }

  static List<RadioStation> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final j in decoded)
          if (j is Map) RadioStation.fromJson(Map<String, dynamic>.from(j)),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _save(String key, List<RadioStation> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode([for (final s in list) s.toJson()]));
  }
}
