import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const _storeKey = 'gofile.manual_links';

String gofileKeyFor({String? imdbId, required String title}) {
  if (imdbId != null && imdbId.isNotEmpty) return imdbId;
  return title.trim().toLowerCase();
}

String? extractGofileCode(String url) {
  final trimmed = url.trim();
  final match = RegExp(r'gofile\.io/d/([A-Za-z0-9]+)', caseSensitive: false).firstMatch(trimmed);
  if (match != null) return match.group(1);
  if (RegExp(r'^[A-Za-z0-9]{6,}$').hasMatch(trimmed)) return trimmed;
  return null;
}

class GofileLinksStore {
  GofileLinksStore._();

  static final GofileLinksStore instance = GofileLinksStore._();

  Future<Map<String, List<String>>> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storeKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          entry.key as String: List<String>.from(entry.value as List),
      };
    } on Object {
      return {};
    }
  }

  Future<void> _save(Map<String, List<String>> data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storeKey, jsonEncode(data));
    } on Object {
      return;
    }
  }

  Future<List<String>> codesFor(String key) async {
    final data = await _load();
    return data[key] ?? const [];
  }

  Future<bool> addLink(String key, String rawUrl) async {
    final code = extractGofileCode(rawUrl);
    if (code == null) return false;
    final data = await _load();
    final list = [...(data[key] ?? const <String>[])];
    if (!list.contains(code)) list.add(code);
    data[key] = list;
    await _save(data);
    return true;
  }

  Future<void> removeCode(String key, String code) async {
    final data = await _load();
    final list = data[key];
    if (list == null) return;
    list.remove(code);
    if (list.isEmpty) {
      data.remove(key);
    } else {
      data[key] = list;
    }
    await _save(data);
  }
}
