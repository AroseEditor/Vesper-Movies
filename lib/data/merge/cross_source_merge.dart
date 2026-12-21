import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../models/novel/novel.dart';
import '../../services/manga/manga_service.dart';
import '../app_settings.dart';
import '../manga/plugin_comics.dart';
import '../manga/sites/site_comics.dart';
import '../manga/sites/site_list.dart';
import '../novel/novel_plugins.dart';

String normalizeTitleKey(String raw) {
  var s = raw.toLowerCase().trim();
  if (s.isEmpty) return '';
  s = s.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}'), ' ');
  s = s.replaceAll(RegExp(r'\b(light novel|web novel|wn|ln|novel|manga|manhwa|manhua|official)\b'), ' ');
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '');
  if (s.startsWith('the') && s.length > 5) s = s.substring(3);
  return s;
}

bool titlesMatch(String a, String b) {
  final na = normalizeTitleKey(a);
  final nb = normalizeTitleKey(b);
  return na.length >= 2 && na == nb;
}

@immutable
class MergedGroup<T> {
  const MergedGroup({
    required this.key,
    required this.primary,
    this.alternates = const [],
  });

  final String key;
  final T primary;
  final List<T> alternates;

  int get sourceCount => 1 + alternates.length;
  List<T> get all => [primary, ...alternates];
}

List<MergedGroup<T>> mergeByTitle<T>({
  required Iterable<T> items,
  required String Function(T item) titleOf,
  required String Function(T item) idOf,
  required String Function(T item) coverOf,
  String Function(T item)? sourceKeyOf,
}) {
  final seenIds = <String>{};
  final buckets = <String, List<T>>{};
  final order = <String>[];

  for (final item in items) {
    final id = idOf(item);
    if (id.isEmpty || !seenIds.add(id)) continue;
    final norm = normalizeTitleKey(titleOf(item));
    final key = norm.isEmpty ? 'id:$id' : norm;
    if (!buckets.containsKey(key)) {
      buckets[key] = [item];
      order.add(key);
    } else {
      final list = buckets[key]!;
      final src = sourceKeyOf?.call(item);
      if (src == null || !list.any((e) => sourceKeyOf?.call(e) == src)) {
        list.add(item);
      }
    }
  }

  final out = <MergedGroup<T>>[];
  for (final key in order) {
    final list = buckets[key]!;
    var primaryIdx = list.indexWhere((e) => coverOf(e).trim().isNotEmpty);
    if (primaryIdx < 0) primaryIdx = 0;
    final primary = list[primaryIdx];
    final alts = [
      for (var i = 0; i < list.length; i++)
        if (i != primaryIdx) list[i],
    ];
    out.add(MergedGroup<T>(key: key, primary: primary, alternates: alts));
  }
  return out;
}

String mangaSourceName(Manga m) {
  final site = MangaSites.resolve(m.id)?.site;
  if (site != null) return site.name;
  if (PluginComics.isPlugin(m.id)) {
    final rest = m.id.substring(3);
    final parts = rest.split(':');
    if (parts.length >= 2 && parts[1].isNotEmpty) return parts[1];
    return 'Plugin';
  }
  return 'WeebCentral';
}

String mangaSourceKey(Manga m) {
  final site = MangaSites.resolve(m.id)?.site;
  if (site != null) return 'ms:${site.id}';
  if (PluginComics.isPlugin(m.id)) {
    final parts = m.id.split(':');
    if (parts.length >= 3) return 'pl:${parts[1]}:${parts[2]}';
    return 'pl';
  }
  return 'builtin';
}

double? _extractChapterNum(String? label) {
  if (label == null || label.isEmpty) return null;
  final m = RegExp(r'(?:ch(?:apter|\.)?|ep(?:isode|\.)?)\s*(\d+(?:\.\d+)?)|^(\d+(?:\.\d+)?)\b', caseSensitive: false)
      .firstMatch(label.trim());
  if (m == null) return null;
  return double.tryParse(m.group(1) ?? m.group(2) ?? '');
}

int bestMatchingNovelChapterIndex(
  List<NovelChapter> chapters, {
  String? previousName,
  double? previousNumber,
  int fallbackIndex = 0,
}) {
  if (chapters.isEmpty) return 0;
  final targetNum = previousNumber ?? _extractChapterNum(previousName);
  if (targetNum != null) {
    for (var i = 0; i < chapters.length; i++) {
      final n = chapters[i].chapterNumber ?? _extractChapterNum(chapters[i].name);
      if (n != null && (n - targetNum).abs() < 0.01) return i;
    }
  }
  final cleanPrev = normalizeTitleKey(previousName ?? '');
  if (cleanPrev.isNotEmpty) {
    for (var i = 0; i < chapters.length; i++) {
      if (normalizeTitleKey(chapters[i].name) == cleanPrev) return i;
    }
  }
  return fallbackIndex.clamp(0, chapters.length - 1);
}

int bestMatchingMangaChapterIndex(
  List<MangaChapter> chapters, {
  String? previousLabel,
  double? previousNumber,
  int fallbackIndex = 0,
}) {
  if (chapters.isEmpty) return 0;
  final targetNum = previousNumber ?? _extractChapterNum(previousLabel);
  if (targetNum != null) {
    for (var i = 0; i < chapters.length; i++) {
      final n = chapters[i].number ?? _extractChapterNum(chapters[i].rawName);
      if (n != null && (n - targetNum).abs() < 0.01) return i;
    }
  }
  final cleanPrev = normalizeTitleKey(previousLabel ?? '');
  if (cleanPrev.isNotEmpty) {
    for (var i = 0; i < chapters.length; i++) {
      if (normalizeTitleKey(chapters[i].rawName) == cleanPrev) return i;
    }
  }
  return fallbackIndex.clamp(0, chapters.length - 1);
}

abstract final class MergedNovelLinks {
  static const _key = 'novel.merged';
  static final revision = ValueNotifier(0);
  static Map<String, List<Novel>> _map = {};

  static List<Novel> linksFor(String primaryId) => List.unmodifiable(_map[primaryId] ?? const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      _map = {};
      revision.value++;
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _map = {};
      } else {
        final next = <String, List<Novel>>{};
        for (final e in decoded.entries) {
          if (e.value is! List) continue;
          final list = [for (final x in e.value as List) ?Novel.fromJson(x)];
          if (list.isNotEmpty) next['${e.key}'] = list;
        }
        _map = next;
      }
    } catch (_) {
      _map = {};
    }
    revision.value++;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final out = <String, Object?>{
      for (final e in _map.entries)
        if (e.value.isNotEmpty) e.key: [for (final n in e.value) n.toJson()],
    };
    await prefs.setString(_key, jsonEncode(out));
  }

  static Future<void> setLinks(String primaryId, List<Novel> mirrors) async {
    final dedup = <String, Novel>{};
    for (final m in mirrors) {
      if (m.id != primaryId) dedup[m.id] = m;
    }
    if (dedup.isEmpty) {
      _map.remove(primaryId);
    } else {
      _map[primaryId] = dedup.values.toList();
    }
    await _save();
    revision.value++;
  }

  static Future<void> mergeAutoMirrors(String primaryId, List<Novel> mirrors) async {
    if (mirrors.isEmpty) return;
    final cur = {for (final n in linksFor(primaryId)) n.id: n};
    var changed = false;
    for (final m in mirrors) {
      if (m.id == primaryId || cur.containsKey(m.id)) continue;
      cur[m.id] = m;
      changed = true;
    }
    if (!changed) return;
    await setLinks(primaryId, cur.values.toList());
  }

  static Future<void> addLink(String primaryId, Novel mirror) => setLinks(primaryId, [...linksFor(primaryId), mirror]);

  static Future<void> removeLink(String primaryId, String mirrorId) =>
      setLinks(primaryId, [for (final n in linksFor(primaryId)) if (n.id != mirrorId) n]);

  static Future<List<Novel>> searchCandidates(
    Novel target, {
    String? query,
    List<NovelSource>? pool,
  }) async {
    final q = (query ?? target.title).trim();
    if (q.isEmpty) return const [];
    final all = pool ?? await NovelPlugins.sources();
    final ranked = <NovelSource>[
      ...all.where((s) => s.lang.toLowerCase().contains('en')),
      ...all.where((s) => !s.lang.toLowerCase().contains('en')),
    ];
    final picked = <NovelSource>[];
    final seen = <String>{'${target.sourceRepo}|${target.sourcePluginId}'};
    for (final s in ranked) {
      if (seen.add('${s.repoUrl}|${s.pluginId}')) picked.add(s);
      if (picked.length >= 8) break;
    }

    final found = <Novel>[];
    await Future.wait([
      for (final s in picked)
        NovelPlugins.search(s, q, page: 1)
            .timeout(const Duration(seconds: 6))
            .then((list) => found.addAll(list.take(4)))
            .catchError((Object _) {}),
    ]);

    final targetNorm = normalizeTitleKey(target.title);
    found.sort((a, b) {
      final am = normalizeTitleKey(a.title) == targetNorm ? 0 : 1;
      final bm = normalizeTitleKey(b.title) == targetNorm ? 0 : 1;
      return am.compareTo(bm);
    });
    return found;
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {
    for (final e in _map.entries)
      e.key: {'items': [for (final n in e.value) n.toJson()]},
  };

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    if (data == null || data['items'] is! List) {
      _map.remove(id);
    } else {
      final list = [for (final x in data['items'] as List) ?Novel.fromJson(x)];
      if (list.isEmpty) {
        _map.remove(id);
      } else {
        _map[id] = list;
      }
    }
    await _save();
    revision.value++;
  }
}

abstract final class MergedMangaLinks {
  static const _key = 'manga.merged';
  static final revision = ValueNotifier(0);
  static Map<String, List<Manga>> _map = {};

  static List<Manga> linksFor(String primaryId) => List.unmodifiable(_map[primaryId] ?? const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      _map = {};
      revision.value++;
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _map = {};
      } else {
        final next = <String, List<Manga>>{};
        for (final e in decoded.entries) {
          if (e.value is! List) continue;
          final list = [
            for (final x in e.value as List)
              if (x is Map) Manga.fromJson(Map<String, dynamic>.from(x)),
          ];
          if (list.isNotEmpty) next['${e.key}'] = list;
        }
        _map = next;
      }
    } catch (_) {
      _map = {};
    }
    revision.value++;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final out = <String, Object?>{
      for (final e in _map.entries)
        if (e.value.isNotEmpty) e.key: [for (final m in e.value) m.toJson()],
    };
    await prefs.setString(_key, jsonEncode(out));
  }

  static Future<void> setLinks(String primaryId, List<Manga> mirrors) async {
    final dedup = <String, Manga>{};
    for (final m in mirrors) {
      if (m.id != primaryId) dedup[m.id] = m;
    }
    if (dedup.isEmpty) {
      _map.remove(primaryId);
    } else {
      _map[primaryId] = dedup.values.toList();
    }
    await _save();
    revision.value++;
  }

  static Future<void> mergeAutoMirrors(String primaryId, List<Manga> mirrors) async {
    if (mirrors.isEmpty) return;
    final cur = {for (final m in linksFor(primaryId)) m.id: m};
    var changed = false;
    for (final m in mirrors) {
      if (m.id == primaryId || cur.containsKey(m.id)) continue;
      cur[m.id] = m;
      changed = true;
    }
    if (!changed) return;
    await setLinks(primaryId, cur.values.toList());
  }

  static Future<void> addLink(String primaryId, Manga mirror) => setLinks(primaryId, [...linksFor(primaryId), mirror]);

  static Future<void> removeLink(String primaryId, String mirrorId) =>
      setLinks(primaryId, [for (final m in linksFor(primaryId)) if (m.id != mirrorId) m]);

  static Future<List<Manga>> searchCandidates(Manga target, {String? query}) async {
    final q = (query ?? target.title).trim();
    if (q.isEmpty) return const [];
    final originKey = mangaSourceKey(target);
    final found = <Manga>[];
    final futures = <Future<void>>[];

    if (!AppSettings.userSourcesOnly.value && originKey != 'builtin') {
      futures.add(
        MangaService()
            .searchManga(q, page: 1)
            .timeout(const Duration(seconds: 6))
            .then((l) => found.addAll(l.take(4)))
            .catchError((Object _) {}),
      );
    }

    if (!AppSettings.userSourcesOnly.value) {
      for (final id in MangaSites.pinned.value) {
        final s = MangaSites.byId(id);
        if (s == null || !s.searchable || originKey == 'ms:${s.id}') continue;
        futures.add(
          SiteComics.search(s, q, page: 1)
              .timeout(const Duration(seconds: 6))
              .then((l) => found.addAll(l.take(4)))
              .catchError((Object _) {}),
        );
      }
    }

    final plugins = await PluginComics.sources().catchError((Object _) => const <ComicSource>[]);
    for (final p in plugins) {
      if (p.search == null || originKey == 'pl:${p.key}') continue;
      futures.add(
        PluginComics.page(p, p.search!, search: q)
            .timeout(const Duration(seconds: 6))
            .then((l) => found.addAll(l.take(4)))
            .catchError((Object _) {}),
      );
    }

    await Future.wait(futures);
    final targetNorm = normalizeTitleKey(target.title);
    found.sort((a, b) {
      final am = normalizeTitleKey(a.title) == targetNorm ? 0 : 1;
      final bm = normalizeTitleKey(b.title) == targetNorm ? 0 : 1;
      return am.compareTo(bm);
    });
    return found;
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {
    for (final e in _map.entries)
      e.key: {'items': [for (final m in e.value) m.toJson()]},
  };

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    if (data == null || data['items'] is! List) {
      _map.remove(id);
    } else {
      final list = [
        for (final x in data['items'] as List)
          if (x is Map) Manga.fromJson(Map<String, dynamic>.from(x)),
      ];
      if (list.isEmpty) {
        _map.remove(id);
      } else {
        _map[id] = list;
      }
    }
    await _save();
    revision.value++;
  }
}
