
import 'dart:convert';

import '../app_settings.dart';
import 'auto_sync.dart';

abstract final class SyncMemory {
  static const _most = 300;

  static Map<String, dynamic> _all() {
    try {
      final j = json.decode(AppSettings.subtitleSyncMemory.value);
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  static ({SyncMap map, String by})? recall(String key) {
    final j = _all()[key];
    if (j is! Map) return null;
    try {
      final parts = [
        for (final p in j['p'] as List) ((p[0] as num).toDouble(), (p[1] as num).toDouble(), (p[2] as num).toDouble()),
      ];
      return parts.isEmpty ? null : (map: SyncMap(parts), by: '${j['by'] ?? 'an earlier sync'}');
    } catch (_) {
      return null;
    }
  }

  static void forget(String key) {
    final all = _all();
    if (all.remove(key) != null) AppSettings.subtitleSyncMemory.set(json.encode(all));
  }

  static void remember(String key, SyncMap map, String by) {
    final all = _all()..remove(key);
    all[key] = {
      'p': [for (final (a, b, c) in map.parts) [a, b, c]],
      'by': by,
    };
    while (all.length > _most) {
      all.remove(all.keys.first);
    }
    AppSettings.subtitleSyncMemory.set(json.encode(all));
  }
}
