import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/iptv/m3u_models.dart';
import 'm3u_parser.dart';

class M3uStore {
  static const _key = 'pt_iptv_m3u_playlists_v1';
  static const int _syncChannelInlineLimit = 1500;
  static final changes = ValueNotifier<int>(0);
  static Future<void> Function()? onRemoteUpdated;

  static Future<List<M3uPlaylist>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final arr = json.decode(raw) as List;
      return arr
          .map((e) => M3uPlaylist.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('M3uStore.loadAll failed: $e');
      return [];
    }
  }

  static Future<void> _saveAllRaw(List<M3uPlaylist> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      json.encode(list.map((p) => p.toJson()).toList()),
    );
  }

  static Future<void> saveAll(List<M3uPlaylist> list) async {
    await _saveAllRaw(list);
    changes.value++;
  }

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    final list = await loadAll();
    final out = <String, Map<String, dynamic>>{};
    for (final p in list) {
      final j = Map<String, dynamic>.from(p.toJson());
      final hasUrl = (p.sourceUrl ?? '').trim().isNotEmpty;
      if (hasUrl && p.channels.length > _syncChannelInlineLimit) {
        j['channels'] = const <Object>[];
        j['lazy'] = true;
      }
      out[p.id] = j;
    }
    return out;
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final list = [...await loadAll()];
    if (data == null) {
      list.removeWhere((p) => p.id == id);
      await _saveAllRaw(list);
      await onRemoteUpdated?.call();
      return;
    }
    final incomingLazy = data['lazy'] == true;
    final cleanMap = Map<String, dynamic>.from(data)..remove('lazy');
    cleanMap['id'] ??= id;
    var parsed = M3uPlaylist.fromJson(cleanMap);
    final idx = list.indexWhere((p) => p.id == parsed.id);
    if (incomingLazy && parsed.channels.isEmpty && idx >= 0 && list[idx].sourceUrl == parsed.sourceUrl && list[idx].channels.isNotEmpty) {
      final mergedJson = Map<String, dynamic>.from(parsed.toJson());
      mergedJson['channels'] = list[idx].channels.map((c) => c.toJson()).toList();
      parsed = M3uPlaylist.fromJson(mergedJson);
    }
    if (idx >= 0) {
      list[idx] = parsed;
    } else {
      list.add(parsed);
    }
    await _saveAllRaw(list);
    await onRemoteUpdated?.call();

    final url = (parsed.sourceUrl ?? '').trim();
    if (incomingLazy && parsed.channels.isEmpty && url.isNotEmpty) {
      unawaited(_hydrateLazyPlaylist(parsed.id, url));
    }
  }

  static Future<void> _hydrateLazyPlaylist(String id, String url) async {
    try {
      final channels = await M3uFetcher.fetchAndParse(url);
      final current = [...await loadAll()];
      final idx = current.indexWhere((p) => p.id == id);
      if (idx < 0 || current[idx].sourceUrl?.trim() != url) return;
      final updatedJson = Map<String, dynamic>.from(current[idx].toJson());
      updatedJson['channels'] = channels.map((c) => c.toJson()).toList();
      current[idx] = M3uPlaylist.fromJson(updatedJson);
      await _saveAllRaw(current);
      await onRemoteUpdated?.call();
    } catch (_) {}
  }

  static String newId() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final r = Random.secure().nextInt(1 << 32).toRadixString(16);
    return '${ts.toRadixString(16)}_$r';
  }
}

class M3uFetcher {
  static const _ua = 'VLC/3.0.20 LibVLC/3.0.20';

  static Future<String> fetch(String url) async {
    final uri = Uri.parse(url);
    final res = await http
        .get(uri, headers: const {'User-Agent': _ua})
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
          'HTTP ${res.statusCode} while fetching playlist',
          uri: uri);
    }
    final body = res.body;
    if (body.trim().isEmpty) {
      throw const FormatException('Empty response body');
    }
    return body;
  }

  static Future<List<M3uChannel>> fetchAndParse(String url) async {
    final body = await fetch(url);
    return M3uParser.parse(body);
  }
}
