import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/novel/novel.dart';
import 'local_epub.dart';
import '../sources/addons.dart';
import '../sources/plugins/js_plugins.dart';

@immutable
class NovelSource {
  const NovelSource({
    required this.repoUrl,
    required this.pluginId,
    required this.name,
    this.lang = '',
    this.site = '',
    this.iconUrl = '',
    this.version = '',
  });

  final String repoUrl;
  final String pluginId;
  final String name;
  final String lang;
  final String site;
  final String iconUrl;
  final String version;

  String get repoKey => PluginRepos.repoKey(repoUrl);
  String get key => '$repoKey:$pluginId';

  String novelId(String novelPath) => 'nl:$repoKey:$pluginId:$novelPath';

  @override
  bool operator ==(Object other) =>
      other is NovelSource && other.repoUrl == repoUrl && other.pluginId == pluginId;

  @override
  int get hashCode => Object.hash(repoUrl, pluginId);
}

@immutable
class NovelFilterOption {
  const NovelFilterOption({required this.label, required this.value});
  final String label;
  final String value;
}

@immutable
class NovelFilterField {
  const NovelFilterField({
    required this.key,
    required this.label,
    required this.type,
    required this.defaultValue,
    this.options = const [],
  });

  final String key;
  final String label;
  final String type;
  final Object? defaultValue;
  final List<NovelFilterOption> options;
}

abstract final class NovelPlugins {
  @visibleForTesting
  static List<NovelSource>? debugSources;

  @visibleForTesting
  static Future<Object?> Function(NovelSource source, String call, Map<String, Object?> args)? debugAsk;

  static Future<Object?> _ask(NovelSource s, String call, Map<String, Object?> args) =>
      debugAsk?.call(s, call, args) ?? PluginRepos.ask(s.repoUrl, s.pluginId, call, args);

  static Future<List<NovelSource>> sources() async {
    if (debugSources case final made?) return made;
    final addons = [
      for (final a in Addons.list.value)
        if (a.enabled && a.plugins) a,
    ];
    if (addons.isEmpty) return const [];
    final infos = await Future.wait<PluginRepoInfo>([
      for (final a in addons)
        () async {
          try {
            return await PluginRepos.local(a.manifestUrl) ?? await PluginRepos.install(a.manifestUrl);
          } catch (_) {
            return PluginRepoInfo(url: a.manifestUrl, name: a.name, plugins: const []);
          }
        }(),
    ]);
    final out = <NovelSource>[];
    for (var i = 0; i < addons.length; i++) {
      final a = addons[i];
      final off = a.novelsOff.toSet();
      for (final p in infos[i].plugins) {
        if (!p.novel || off.contains(p.id)) continue;
        out.add(NovelSource(
          repoUrl: a.manifestUrl,
          pluginId: p.id,
          name: p.name,
          lang: p.lang,
          site: p.site,
          iconUrl: p.iconUrl,
          version: p.version,
        ));
      }
    }
    return out;
  }

  static Future<NovelSource?> sourceFor(Novel n) async {
    if (LocalEpubs.owns(n)) return LocalEpubs.source;
    final all = await sources();
    for (final s in all) {
      if (s.repoUrl == n.sourceRepo && s.pluginId == n.sourcePluginId) return s;
    }
    final info = await PluginRepos.local(n.sourceRepo);
    final p = info?.plugins.where((e) => e.id == n.sourcePluginId).firstOrNull;
    if (p == null) return null;
    return NovelSource(
      repoUrl: n.sourceRepo,
      pluginId: p.id,
      name: p.name,
      lang: p.lang,
      site: p.site,
      iconUrl: p.iconUrl,
      version: p.version,
    );
  }

  static Future<void> addRepo(String rawUrl) async {
    await Addons.install(rawUrl.trim());
  }

  static const lnReaderRepo = 'https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json';

  static bool hasLnReader(Iterable<NovelSource> sources) =>
      sources.any((s) => s.repoUrl.toLowerCase() == lnReaderRepo.toLowerCase());

  static final _filtersCache = <String, List<NovelFilterField>>{};

  static Future<List<NovelFilterField>> filters(NovelSource s) async {
    if (_filtersCache[s.key] case final hit?) return hit;
    try {
      final res = await _ask(s, '__novelInfo', const {});
      if (res is! Map || res['filters'] is! Map) return const [];
      final raw = res['filters'] as Map;
      final out = <NovelFilterField>[];
      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final cfg = entry.value as Map;
        final type = '${cfg['type'] ?? 'Picker'}';
        final label = '${cfg['label'] ?? entry.key}'.trim();
        final opts = <NovelFilterOption>[
          for (final o in cfg['options'] is List ? cfg['options'] as List : const [])
            if (o is Map && o['value'] != null)
              NovelFilterOption(label: '${o['label'] ?? o['value']}', value: '${o['value']}'),
        ];
        if (opts.isEmpty && type != 'Switch') continue;
        final def = cfg['value'];
        out.add(NovelFilterField(
          key: '${entry.key}',
          label: label.isEmpty ? '${entry.key}' : label,
          type: type,
          defaultValue: def is List ? [for (final x in def) '$x'] : (def is bool ? def : '${def ?? ''}'),
          options: opts,
        ));
      }
      if (out.isNotEmpty) _filtersCache[s.key] = out;
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Novel>> popular(
    NovelSource s, {
    int page = 1,
    bool latest = false,
    Map<String, Object?> filters = const {},
  }) async {
    final res = await _ask(s, '__novelPopular', {
      'page': page,
      'latest': latest,
      if (filters.isNotEmpty) 'filters': filters,
    });
    return parseNovelList(res, s);
  }

  static Future<List<Novel>> search(NovelSource s, String query, {int page = 1}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final res = await _ask(s, '__novelSearch', {
      'query': q,
      'page': page,
    });
    return parseNovelList(res, s);
  }

  static Future<NovelDetails> details(NovelSource s, Novel n) async {
    if (LocalEpubs.isSource(s)) return LocalEpubs.details(n);
    final res = await _ask(s, '__novelDetails', {
      'path': n.path,
    });
    return parseNovelDetails(res, s, n);
  }

  static Future<List<NovelChapter>> chaptersPage(NovelSource s, Novel n, int page) async {
    if (LocalEpubs.isSource(s)) return const [];
    final res = await _ask(s, '__novelPage', {
      'path': n.path,
      'page': page,
    });
    if (res is! Map) return const [];
    return parseChapterList(res['chapters']);
  }

  static final _chapterCache = <String, String>{};
  static const _maxMemChapters = 24;

  static Future<String> chapterHtml(NovelSource s, NovelChapter ch, {bool refresh = false}) async {
    final cacheKey = '${s.key}|${ch.path}';
    if (LocalEpubs.isSource(s)) {
      if (!refresh) {
        if (_chapterCache[cacheKey] case final hit?) return hit;
      }
      final html = await LocalEpubs.chapterHtml(ch);
      if (html.trim().isNotEmpty) _rememberChapter(cacheKey, html);
      return html;
    }
    if (!refresh) {
      if (_chapterCache[cacheKey] case final hit?) return hit;
      final disk = await _readChapterDisk(cacheKey);
      if (disk != null) {
        _rememberChapter(cacheKey, disk);
        return disk;
      }
    }
    final res = await _ask(s, '__novelChapter', {'path': ch.path});
    final html = res is Map ? '${res['html'] ?? ''}' : '${res ?? ''}';
    if (html.trim().isNotEmpty) {
      _rememberChapter(cacheKey, html);
      await _writeChapterDisk(cacheKey, html);
    }
    return html;
  }

  static void _rememberChapter(String key, String html) {
    if (_chapterCache.length >= _maxMemChapters) {
      _chapterCache.remove(_chapterCache.keys.first);
    }
    _chapterCache[key] = html;
  }

  static Future<File?> _chapterFile(String cacheKey) async {
    try {
      final root = await getApplicationSupportDirectory();
      final bytes = utf8.encode(cacheKey);
      var h = 2166136261;
      for (final b in bytes) {
        h = ((h ^ b) * 16777619) & 0x7FFFFFFF;
      }
      return File('${root.path}${Platform.pathSeparator}novel_cache${Platform.pathSeparator}$h.html');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _readChapterDisk(String cacheKey) async {
    try {
      final f = await _chapterFile(cacheKey);
      if (f != null && f.existsSync()) return await f.readAsString();
    } catch (_) {}
    return null;
  }

  static Future<void> _writeChapterDisk(String cacheKey, String html) async {
    try {
      final f = await _chapterFile(cacheKey);
      if (f == null) return;
      f.parent.createSync(recursive: true);
      await f.writeAsString(html);
    } catch (_) {}
  }

  @visibleForTesting
  static List<Novel> parseNovelList(Object? raw, NovelSource s) {
    final list = raw is Map ? raw['items'] : raw;
    if (list is! List) return const [];
    final out = <Novel>[];
    final seen = <String>{};
    for (final item in list) {
      if (item is! Map) continue;
      final path = '${item['path'] ?? ''}'.trim();
      if (path.isEmpty || !seen.add(path)) continue;
      final title = '${item['name'] ?? item['title'] ?? 'Untitled'}'.trim();
      out.add(Novel(
        id: s.novelId(path),
        title: title.isEmpty ? 'Untitled' : title,
        path: path,
        sourceRepo: s.repoUrl,
        sourcePluginId: s.pluginId,
        sourceName: s.name,
        cover: '${item['cover'] ?? ''}'.trim(),
      ));
    }
    return out;
  }

  @visibleForTesting
  static NovelDetails parseNovelDetails(Object? raw, NovelSource s, Novel fallback) {
    if (raw is! Map) throw const FormatException('Novel plugin returned invalid details');
    final genres = <String>[
      for (final g in raw['genres'] is List ? raw['genres'] as List : const [])
        if ('$g'.trim().isNotEmpty) '$g'.trim(),
    ];
    final cover = '${raw['cover'] ?? ''}'.trim();
    final updated = Novel(
      id: fallback.id,
      title: '${raw['name'] ?? fallback.title}'.trim().isEmpty ? fallback.title : '${raw['name'] ?? fallback.title}'.trim(),
      path: fallback.path,
      sourceRepo: s.repoUrl,
      sourcePluginId: s.pluginId,
      sourceName: s.name,
      cover: cover.isEmpty ? fallback.cover : cover,
      author: '${raw['author'] ?? fallback.author}'.trim(),
      artist: '${raw['artist'] ?? fallback.artist}'.trim(),
      status: '${raw['status'] ?? fallback.status}'.trim(),
      summary: '${raw['summary'] ?? fallback.summary}'.trim(),
      genres: genres.isEmpty ? fallback.genres : genres,
    );
    final totalPages = raw['totalPages'] is num ? (raw['totalPages'] as num).toInt() : null;
    return NovelDetails(
      novel: updated,
      chapters: parseChapterList(raw['chapters']),
      totalPages: totalPages,
    );
  }

  @visibleForTesting
  static List<NovelChapter> parseChapterList(Object? raw) {
    if (raw is! List) return const [];
    final out = <NovelChapter>[];
    for (final c in raw) {
      final ch = NovelChapter.fromJson(c);
      if (ch != null) out.add(ch);
    }
    return out;
  }
}
