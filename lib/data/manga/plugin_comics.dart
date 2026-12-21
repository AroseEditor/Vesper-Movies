
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../downloads/downloads.dart' show Downloads;
import '../sources/addons.dart';
import '../sources/plugins/js_plugins.dart';
import '../sources/plugins/plugin_catalogs.dart';
import 'manga_library.dart' show MangaArt, mangaService;
import 'sites/fixed_picture.dart';
import 'sites/site_comics.dart';
import 'sites/site_list.dart';

@immutable
class ComicSource {
  const ComicSource(this.addon, this.plugin);
  final Addon addon;
  final PluginEntry plugin;

  String get name => PluginCatalogs.plainName(plugin.name);
  String get key => '${addon.manifestUrl}#${plugin.id}';

  List<PluginCatalog> get shelves => [for (final c in plugin.catalogs) if (!c.searchOnly && !c.genreRequired) c];

  PluginCatalog? get search => plugin.catalogs.where((c) => c.search).firstOrNull;

  @override
  bool operator ==(Object other) => other is ComicSource && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

abstract final class PluginComics {
  static bool isPlugin(String id) => id.startsWith('pl:');

  static Future<List<ComicSource>> sources() async {
    final out = <ComicSource>[];
    for (final a in Addons.list.value) {
      if (!a.enabled || !a.plugins) continue;
      try {
        final info = await PluginRepos.local(a.manifestUrl) ?? await PluginRepos.install(a.manifestUrl);
        for (final p in info.plugins) {
          if (p.comic && p.catalogs.isNotEmpty && !a.comicsOff.contains(p.id)) out.add(ComicSource(a, p));
        }
      } catch (_) {}
    }
    return out;
  }

  static Future<List<Manga>> page(ComicSource s, PluginCatalog c, {int page = 1, String? search, String? genre}) async {
    final url = s.addon.manifestUrl;
    final Object? r;
    if (s.plugin.vega) {
      r = await PluginRepos.ask(url, s.plugin.id, '__vegaCatalog', {'filter': c.filter ?? '', 'page': page, 'search': ?search, 'genre': ?genre, 'comic': true});
    } else {
      r = await PluginRepos.ask(url, s.plugin.id, '__scraperCatalog', {
        'catalogId': c.id,
        'type': c.type,
        'page': page,
        'skip': page > 1 ? (page - 1) * 24 : 0,
        'search': ?search,
        'genre': ?genre,
      });
    }
    final metas = r is Map && r['metas'] is List ? r['metas'] as List : const [];
    return [
      for (final m in metas.take(200))
        if (m is Map && m['id'] != null && '${m['name'] ?? m['title'] ?? ''}'.trim().isNotEmpty) _series(s, m),
    ];
  }

  static Manga _series(ComicSource s, Map m) {
    final own = '${m['id']}';
    final cover = m['poster'] is String && (m['poster'] as String).startsWith('http') ? m['poster'] as String : null;
    return Manga(
      id: PluginCatalogs.wrap(s.addon.manifestUrl, s.plugin.id, own),
      title: '${m['name'] ?? m['title']}'.trim(),
      url: own,
      coverNormal: cover,
      coverSmall: cover,
      type: s.name,
    );
  }

  static ({Addon addon, String pluginId, String own})? _resolve(String id) {
    for (final a in Addons.list.value) {
      if (!a.plugins) continue;
      final u = PluginCatalogs.unwrap(a.manifestUrl, id);
      if (u != null) return (addon: a, pluginId: u.plugin, own: u.own);
    }
    return null;
  }

  static final _seriesCache = <String, Future<({Manga manga, List<MangaChapter> chapters})>>{};

  static Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) {
    final f = _seriesCache[m.id] ??= _load(m);
    f.then((_) {}, onError: (Object _) {
      if (_seriesCache[m.id] == f) _seriesCache.remove(m.id);
    });
    return f;
  }

  static Future<({Manga manga, List<MangaChapter> chapters})> _load(Manga m) async {
    final at = _resolve(m.id);
    if (at == null) throw StateError("the repository with this series isn't one of your addons now");
    final info = await PluginRepos.local(at.addon.manifestUrl) ?? await PluginRepos.install(at.addon.manifestUrl);
    final p = info.plugins.where((x) => x.id == at.pluginId).firstOrNull;
    if (p == null) throw StateError('its repository no longer has that plugin');
    final url = at.addon.manifestUrl;
    String chapterId(String link) => PluginCatalogs.wrap(url, p.id, 'ch:$link');
    if (p.vega) {
      final r = await PluginRepos.ask(url, p.id, '__vegaComic', {'link': at.own});
      final meta = r is Map && r['meta'] is Map ? r['meta'] as Map : const {};
      final list = r is Map && r['chapters'] is List ? r['chapters'] as List : const [];
      final cover = meta['image'] is String && (meta['image'] as String).startsWith('http') ? meta['image'] as String : null;
      final tags = [for (final t in meta['tags'] is List ? meta['tags'] as List : const []) '$t'];
      return (
        manga: Manga(
          id: m.id,
          title: '${meta['title'] ?? ''}'.trim().isEmpty ? m.title : '${meta['title']}'.trim(),
          url: m.url,
          coverNormal: cover ?? m.cover,
          coverSmall: cover ?? m.cover,
          author: meta['author'] is String ? meta['author'] as String : m.author,
          tags: tags.isEmpty ? m.tags : tags.take(24).toList(),
          type: m.type,
          year: m.year,
          status: meta['status'] is String ? _title(meta['status'] as String) : m.status,
          synopsis: meta['synopsis'] is String ? meta['synopsis'] as String : m.synopsis,
        ),
        chapters: [
          for (final (i, c) in list.whereType<Map>().indexed)
            if (c['link'] is String)
              MangaChapter(
                id: chapterId(c['link'] as String),
                rawName: '${c['title'] ?? ''}'.trim().isEmpty ? 'Chapter ${i + 1}' : '${c['title']}'.trim(),
                url: c['link'] as String,
                number: (c['number'] as num?)?.toDouble(),
                name: '${c['title'] ?? ''}'.trim().isEmpty ? null : '${c['title']}'.trim(),
              ),
        ],
      );
    }
    final r = await PluginRepos.ask(url, p.id, '__scraperMeta', {'id': at.own, 'type': 'manga'});
    final meta = r is Map && r['meta'] is Map ? r['meta'] as Map : const {};
    final videos = meta['videos'] is List ? meta['videos'] as List : const [];
    return (
      manga: Manga(
        id: m.id,
        title: m.title,
        url: m.url,
        coverNormal: m.cover,
        coverSmall: m.cover,
        type: m.type,
        synopsis: meta['description'] is String ? meta['description'] as String : m.synopsis,
      ),
      chapters: [
        for (final (i, v) in videos.whereType<Map>().indexed)
          if (v['id'] != null)
            MangaChapter(
              id: chapterId('${v['id']}'),
              rawName: '${v['title'] ?? v['name'] ?? 'Chapter ${i + 1}'}',
              url: '${v['id']}',
              number: (v['episode'] as num?)?.toDouble() ?? (v['number'] as num?)?.toDouble(),
            ),
      ],
    );
  }

  static String _title(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1).toLowerCase()}';

  static final _headers = <String, Map<String, String>>{};
  static Map<String, String>? headersFor(String url) => _headers[url];

  static Future<List<String>> pages(MangaChapter c) async {
    final at = _resolve(c.id);
    if (at == null || !at.own.startsWith('ch:')) throw StateError("the repository with this series isn't one of your addons now");
    final link = at.own.substring(3);
    final info = await PluginRepos.local(at.addon.manifestUrl) ?? await PluginRepos.install(at.addon.manifestUrl);
    final p = info.plugins.where((x) => x.id == at.pluginId).firstOrNull;
    if (p == null) throw StateError('its repository no longer has that plugin');
    final List list;
    if (p.vega) {
      final r = await PluginRepos.ask(at.addon.manifestUrl, p.id, '__vegaPages', {'link': link});
      list = r is Map && r['pages'] is List ? r['pages'] as List : const [];
    } else {
      final hits = await PluginRepos.findFor(at.addon.manifestUrl, {'ownId': link, 'type': 'manga'}, only: p.id);
      list = [for (final h in hits) {'url': h.stream.url, 'headers': h.stream.headers}];
    }
    final out = <String>[];
    for (final x in list) {
      if (x is! Map || x['url'] is! String) continue;
      final url = x['url'] as String;
      final h = x['headers'];
      if (h is Map && h.isNotEmpty) _headers[url] = {for (final e in h.entries) '${e.key}': '${e.value}'};
      out.add(url);
    }
    return out;
  }

  @visibleForTesting
  static void debugReset() {
    _seriesCache.clear();
    _headers.clear();
  }
}

Future<List<MangaChapter>> chaptersOf(Manga m) => PluginComics.isPlugin(m.id)
    ? PluginComics.series(m).then((x) => x.chapters)
    : MangaSites.isSite(m.id)
    ? SiteComics.series(m).then((x) => x.chapters)
    : mangaService.getChapters(m.id);

Future<List<String>> pagesOf(MangaChapter c) async {
  final saved = await Downloads.instance.chapterPages(c.id);
  if (saved != null) return [for (final p in saved) Uri.file(p).toString()];
  return PluginComics.isPlugin(c.id)
      ? PluginComics.pages(c)
      : MangaSites.isSite(c.id)
      ? SiteComics.pages(c)
      : mangaService.getChapterImages(c.id);
}

Map<String, String>? pictureHeaders(String url) => PluginComics.headersFor(url) ?? MangaSites.headersFor(url);

ImageProvider mangaPicture(String url) {
  if (url.startsWith('file:')) return FileImage(File.fromUri(Uri.parse(url)));
  final fix = SitePictures.fixFor(url);
  return fix != null ? FixedPicture(url, fix, headers: pictureHeaders(url)) : CachedNetworkImageProvider(url, headers: pictureHeaders(url));
}
