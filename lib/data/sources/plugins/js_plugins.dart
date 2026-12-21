
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../../core/platform/webos.dart';
import '../../../core/platform/tizen_tv.dart';
import '../../net.dart';
import '../../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import '../film_sources/common.dart';
import 'web_crypto.dart';

const _maxPlugins = 100;
const _maxNovelPlugins = 1000;
const _maxScript = 512 * 1024;
const _maxBody = 8 * 1024 * 1024;

const _maxNovelBody = 32 * 1024 * 1024;
const _runTimeout = Duration(seconds: 40);

const _memoryLimit = 96 * 1024 * 1024;

const _tvMemoryLimit = 48 * 1024 * 1024;

const _tvEngines = 2;

bool get _onTv => PlatformDetector.isTV() || LinuxTv.isTv;

int get _memoryHere => _onTv ? _tvMemoryLimit : _memoryLimit;

int get _atOnce => _onTv ? _tvEngines : math.max(3, math.min(8, Platform.numberOfProcessors));

abstract final class _Engines {
  static var _running = 0;
  static final _waiting = Queue<Completer<void>>();

  static Future<T> run<T>(Future<T> Function() start, Duration limit) async {
    final tv = _onTv;
    if (tv) await _take();
    final Future<T> engine;
    try {
      engine = start();
    } catch (_) {
      if (tv) _give();
      rethrow;
    }
    if (tv) unawaited(engine.then<void>((_) {}, onError: (Object _) {}).whenComplete(_give));
    return engine.timeout(limit);
  }

  static Future<void> _take() async {
    if (_running < _tvEngines) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future;
  }

  static void _give() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _running--;
    }
  }
}

const _downloadsAtOnce = 8;


@immutable
class PluginCatalog {
  const PluginCatalog({
    required this.id,
    required this.name,
    this.type = 'movie',
    this.filter,
    this.genres = const [],
    this.search = false,
    this.searchOnly = false,
    this.genreRequired = false,
  });

  final String id;
  final String name;

  final String type;

  final String? filter;

  final List<String> genres;
  final bool genreRequired;

  final bool search, searchOnly;

  String get kind => type == 'tv' || type == 'series' || type == 'show' ? 'series' : type;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'filter': ?filter,
    if (genres.isNotEmpty) 'genres': genres,
    if (search) 'search': true,
    if (searchOnly) 'searchOnly': true,
    if (genreRequired) 'genreRequired': true,
  };

  static PluginCatalog? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || (j['id'] as String).isEmpty) return null;
    return PluginCatalog(
      id: j['id'] as String,
      name: '${j['name'] ?? j['id']}',
      type: '${j['type'] ?? 'movie'}',
      filter: j['filter'] is String ? j['filter'] as String : null,
      genres: [for (final g in j['genres'] is List ? j['genres'] as List : const []) '$g'],
      search: j['search'] == true,
      searchOnly: j['searchOnly'] == true,
      genreRequired: j['genreRequired'] == true,
    );
  }
}

bool isAdultMetadataText(String text) {
  final low = text.toLowerCase();
  if (low.contains('18+') || low.contains('+18') || low.contains('nsfw')) return true;
  return _adultWordRe.hasMatch(low);
}

final _adultWordRe = RegExp(
  r'\b(adult|adults|hentai|hanime|xxx|porn|pornhub|eporner|xvideos|xnxx|xhamster|spankbang|missav|javhd|javgg|jav|r18|r-18|erotic|erotica|ecchi|doujin|doujinshi|nhentai|e-hentai|hentaihaven|rule34|uncensored|onlyfans|chaturbate)\b',
);

const _catalogFormat = 2;

@immutable
class PluginEntry {
  const PluginEntry({
    required this.id,
    required this.name,
    required this.url,
    this.version = '',
    this.note = '',
    this.types = const ['movie', 'tv'],
    this.vega = false,
    this.scraper = false,
    this.catalogs = const [],
    this.details = false,
    this.format = 1,
    this.comic = false,
    this.novel = false,
    this.adult = false,
    this.lang = '',
    this.site = '',
    this.iconUrl = '',
  });

  final String id;
  final String name;

  final String url;
  final String version, note;

  final List<String> types;

  final bool vega;

  final bool scraper;

  final List<PluginCatalog> catalogs;
  final bool details;

  final int format;

  final bool comic;

  final bool novel;
  final bool adult;
  final String lang, site, iconUrl;

  bool get isAdult => adult || isAdultMetadataText('$id $name $note $site $url ${types.join(' ')}');

  bool get isShorts =>
      types.contains('shorts') || catalogs.any((c) => c.type == 'shorts' || c.type == 'short');

  bool get isShortsOnly =>
      isShorts &&
      ((catalogs.isNotEmpty && catalogs.every((c) => c.type == 'shorts' || c.type == 'short')) ||
          (!types.contains('movie') && !types.contains('tv') && !types.contains('anime')));

  bool get stale => (vega || scraper) && format < _catalogFormat;

  PluginEntry withCatalogs(List<PluginCatalog> catalogs, {required bool details}) => PluginEntry(
    id: id,
    name: name,
    url: url,
    version: version,
    note: note,
    types: types,
    vega: vega,
    scraper: scraper,
    catalogs: catalogs,
    details: details,
    format: format,
    comic: comic,
    novel: novel,
    adult: adult,
    lang: lang,
    site: site,
    iconUrl: iconUrl,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'version': version,
    'note': note,
    'types': types,
    if (vega) 'vega': true,
    if (scraper) 'scraper': true,
    if (catalogs.isNotEmpty) 'catalogs': [for (final c in catalogs) c.toJson()],
    if (details) 'details': true,
    if (format != 1) 'format': format,
    if (comic) 'comic': true,
    if (novel) 'novel': true,
    if (adult) 'adult': true,
    if (lang.isNotEmpty) 'lang': lang,
    if (site.isNotEmpty) 'site': site,
    if (iconUrl.isNotEmpty) 'iconUrl': iconUrl,
  };

  static PluginEntry? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['name'] is! String || j['url'] is! String) return null;
    final types = _types(j['types']);
    return PluginEntry(
      id: j['id'] as String,
      name: j['name'] as String,
      url: j['url'] as String,
      version: '${j['version'] ?? ''}',
      note: '${j['note'] ?? ''}',
      types: types,
      vega: j['vega'] == true,
      scraper: j['scraper'] == true,
      catalogs: [for (final c in j['catalogs'] is List ? j['catalogs'] as List : const []) ?PluginCatalog.fromJson(c)],
      details: j['details'] == true,
      format: j['format'] is int ? j['format'] as int : 1,
      comic: j['comic'] == true || (j['vega'] == true && (j['note'] == 'comic' || j['note'] == 'manga')),
      novel: j['novel'] == true || _hasNovelType(j['types']),
      adult: j['adult'] == true || j['nsfw'] == true,
      lang: '${j['lang'] ?? ''}',
      site: '${j['site'] ?? ''}',
      iconUrl: '${j['iconUrl'] ?? ''}',
    );
  }
}

bool _hasNovelType(Object? v) {
  if (v is! List) return false;
  for (final e in v) {
    final s = '$e'.trim().toLowerCase();
    if (s == 'novel' || s == 'lightnovel' || s == 'light_novel') return true;
  }
  return false;
}

List<String> _types(Object? v) {
  final t = <String>{
    if (v is List)
      for (final x in v)
        if (x == 'movie')
          'movie'
        else if (x == 'shorts' || x == 'short')
          'shorts'
        else if (x == 'anime')
          'anime'
        else if (x == 'tv' || x == 'series')
          'tv',
  }.toList();
  return t.isEmpty ? const ['movie', 'tv'] : t;
}

@immutable
class PluginRepoInfo {
  const PluginRepoInfo({required this.url, required this.name, required this.plugins});

  final String url;
  final String name;
  final List<PluginEntry> plugins;
}

class RepoGone extends FormatException {
  RepoGone(String url) : super('That link is gone (404): the repository file was deleted or moved.', url);
}

String normalizeRepoUrl(String input) {
  var u = input.trim();
  final parsed = Uri.tryParse(u);
  if (parsed != null && (parsed.scheme == 'vyse' || parsed.scheme == 'vysetv') && parsed.host == 'plugin') {
    final target = (parsed.queryParameters['repo'] ?? parsed.queryParameters['url'] ?? '').trim();
    if (target.isNotEmpty) u = target;
  }
  final blob = RegExp(r'^https?://github\.com/([^/]+)/([^/]+)/blob/(.+)$').firstMatch(u);
  if (blob != null) return 'https://raw.githubusercontent.com/${blob[1]}/${blob[2]}/${blob[3]}';
  final bare = RegExp(r'^https?://github\.com/([^/]+)/([^/#?]+?)(?:\.git)?/?$').firstMatch(u);
  if (bare != null) return 'https://raw.githubusercontent.com/${bare[1]}/${bare[2]}/HEAD/repo.json';
  return u;
}

bool isPluginRepo(Object? j) =>
    (j is Map && (j['plugins'] is List || j['scrapers'] is List)) ||
    (j is List && j.isNotEmpty && (_isVegaManifest(j) || _isNovelRepoList(j)));

bool _isVegaManifest(List<Object?> l) => l.every((p) => p is Map && p['value'] is String);

bool _isNovelRepoList(List<Object?> l) =>
    l.any((p) => p is Map && p['id'] is String && p['url'] is String && p['site'] is String);

const novelMarker = '// @novel-plugin ';

String composeNovelPlugin(String id, String version, String code) =>
    '$novelMarker$id\n// @novel-version $version\n$code';

({String name, List<PluginEntry> plugins}) _parseNovelRepoList(List<Object?> list, String repoUrl) {
  final base = Uri.parse(repoUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in list) {
    if (p is! Map || p['url'] is! String) continue;
    if (p['isNovel'] == true && (p['pkg'] != null || p['apk'] != null)) continue;
    final url = base.resolve((p['url'] as String).trim());
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    final id = '${p['id'] ?? ''}'.trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,80}$').hasMatch(id) || !seen.add(id)) continue;
    final lang = '${p['lang'] ?? ''}'.trim();
    final site = '${p['site'] ?? ''}'.trim();
    final iconRaw = '${p['iconUrl'] ?? p['icon'] ?? ''}'.trim();
    final iconUrl = iconRaw.isEmpty ? '' : '${base.resolve(iconRaw)}';
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}'.trim().isEmpty ? id : '${p['name']}'.trim(),
      url: '$url',
      version: '${p['version'] ?? ''}'.trim(),
      note: lang.isEmpty ? site : (site.isEmpty ? lang : '$lang · $site'),
      types: const ['novel'],
      novel: true,
      lang: lang,
      site: site,
      iconUrl: iconUrl,
    ));
    if (out.length >= _maxNovelPlugins) break;
  }
  return (name: '', plugins: out);
}


const scraperMarker = '// @scraper ';

({String name, List<PluginEntry> plugins}) _parseScraperList(Map<Object?, Object?> j, String manifestUrl) {
  final base = Uri.parse(manifestUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in j['scrapers'] as List) {
    if (p is! Map || p['filename'] is! String || p['enabled'] == false) continue;
    final url = base.resolve(p['filename'] as String);
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    final id = '${p['id'] ?? ''}'.trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(id) || !seen.add(id)) continue;
    final langs = [for (final l in p['contentLanguage'] is List ? p['contentLanguage'] as List : const []) '$l'.toUpperCase()];
    final resources = [for (final r in p['resources'] is List ? p['resources'] as List : const []) r is Map ? '${r['name']}' : '$r'];
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}',
      url: '$url',
      version: '${p['version'] ?? ''}',
      note: langs.join(' · '),
      types: _types(p['supportedTypes'] ?? p['types']),
      scraper: true,
      catalogs: _scraperCatalogs(p['catalogs']),
      details: resources.contains('meta'),
      format: _catalogFormat,
      comic: [
        for (final k in const ['supportedTypes', 'types'])
          if (p[k] is List)
            for (final t in p[k] as List) '$t'.toLowerCase(),
      ].any((t) => t == 'manga' || t == 'comic'),
      adult: p['adult'] == true || p['nsfw'] == true,
    ));
    if (out.length >= _maxPlugins) break;
  }
  return (name: '${j['name'] ?? ''}'.trim(), plugins: out);
}

List<PluginCatalog> _scraperCatalogs(Object? v) {
  final out = <PluginCatalog>[];
  final seen = <String>{};
  for (final c in v is List ? v : const []) {
    if (c is! Map) continue;
    final id = '${c['id'] ?? ''}'.trim();
    if (id.isEmpty || id.length > 120 || !seen.add(id)) continue;
    final extra = [for (final e in c['extra'] is List ? c['extra'] as List : const []) if (e is Map && e['name'] != null) e];
    bool has(String n) => extra.any((e) => e['name'] == n);
    bool required(String n) => extra.any((e) => e['name'] == n && e['isRequired'] == true);
    final genre = extra.where((e) => e['name'] == 'genre').firstOrNull;
    final name = '${c['name'] ?? ''}'.trim();
    out.add(PluginCatalog(
      id: id,
      name: name.isEmpty ? id : name,
      type: '${c['type'] ?? 'movie'}'.trim(),
      genres: genre != null && genre['options'] is List ? [for (final o in genre['options'] as List) '$o'] : const [],
      search: has('search'),
      searchOnly: required('search'),
      genreRequired: required('genre'),
    ));
    if (out.length >= 40) break;
  }
  return out;
}

String composeScraperPlugin(String id, String version, String code) =>
    '$scraperMarker$id\n// @scraper-version $version\n'
    '__scrapers.load(${jsonEncode(id)}, function (module, exports, require) {\n$code\n});\n'
    'var getStreams = __scrapers.getStreams;\n';


const _vegaSkip = {'torrentio', 'youtube', 'durbinLive', 'liveTgTv'};

const vegaMarker = '// @vega-provider ';

({String name, List<PluginEntry> plugins}) _parseVegaManifest(List<Object?> list, String manifestUrl) {
  final clean = manifestUrl.split(RegExp(r'[?#]')).first;
  final base = clean.substring(0, clean.lastIndexOf('/'));
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in list) {
    if (p is! Map || p['value'] is! String) continue;
    final value = (p['value'] as String).trim();
    if (p['disabled'] == true || _vegaSkip.contains(value) || !RegExp(r'^[A-Za-z0-9_.-]{1,60}$').hasMatch(value)) continue;
    final id = 'vega-$value';
    if (!seen.add(id)) continue;
    final kind = '${p['type'] ?? ''}';
    out.add(
      PluginEntry(
        id: id,
        name: '${p['display_name'] ?? value}',
        url: '$base/dist/$value',
        version: '${p['version'] ?? ''}',
        note: kind,
        vega: true,
        format: _catalogFormat,
        comic: kind == 'comic' || kind == 'manga',
        adult: p['adult'] == true || p['nsfw'] == true,
      ),
    );
    if (out.length >= _maxPlugins) break;
  }
  return (name: 'Vega providers', plugins: out);
}

Future<String> composeVegaPlugin(String distUrl, String version, Future<String> Function(String url) fetch) async {
  final value = distUrl.substring(distUrl.lastIndexOf('/') + 1);
  final base = distUrl.substring(0, distUrl.length - '/dist/$value'.length);
  final b = StringBuffer('$vegaMarker$value\n// @vega-version $version\n__vega.source(${jsonEncode(base)}, ${jsonEncode(value)});\n');
  const modules = ['posts', 'meta', 'stream', 'episodes', 'catalog'];
  final codes = await Future.wait([
    for (final m in modules)
      fetch('$distUrl/$m.js').then<String?>((c) => c, onError: (Object e) {
        if ((m == 'episodes' || m == 'catalog') && e is HttpError && e.status == 404) return null;
        throw e;
      }),
  ]);
  for (final (i, m) in modules.indexed) {
    if (codes[i] case final code?) b.write('__vega.module(${jsonEncode(m)}, function (exports, module, require, __awaiter, providerGlobal) {\n$code\n});\n');
  }
  return b.toString();
}

({String name, List<PluginEntry> plugins}) parseRepoFile(String text, String repoUrl) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    throw const FormatException('That link is not a JSON file.');
  }
  if (j is List) {
    if (_isVegaManifest(j)) return _parseVegaManifest(j, repoUrl);
    if (_isNovelRepoList(j)) return _parseNovelRepoList(j, repoUrl);
    throw const FormatException('Not a supported plugin list.');
  }
  if (j is Map && j['plugins'] is! List && j['scrapers'] is List) return _parseScraperList(j, repoUrl);
  if (j is Map && j['plugins'] is List) {
    final entries = (j['plugins'] as List).whereType<Map<Object?, Object?>>();
    if (entries.isNotEmpty && entries.every((p) => p['url'] is! String && p['filename'] is String)) {
      return _parseScraperList({...j, 'scrapers': j['plugins']}, repoUrl);
    }
  }
  if (j is! Map || j['plugins'] is! List) throw const FormatException('Not a plugin repository: it has no "plugins" list.');
  final base = Uri.parse(repoUrl);
  final out = <PluginEntry>[];
  final seen = <String>{};
  for (final p in j['plugins'] as List) {
    if (p is! Map || p['url'] is! String) continue;
    final url = base.resolve(p['url'] as String);
    if (url.scheme != 'https' && url.scheme != 'http') continue;
    final id = '${p['id'] ?? ''}'.trim().isEmpty ? url.pathSegments.last.replaceAll(RegExp(r'\.js$'), '') : '${p['id']}'.trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(id) || !seen.add(id)) continue;
    final isNovel = p['novel'] == true || _hasNovelType(p['types']);
    final lang = '${p['lang'] ?? ''}'.trim();
    final site = '${p['site'] ?? ''}'.trim();
    final iconRaw = '${p['iconUrl'] ?? p['icon'] ?? ''}'.trim();
    final iconUrl = iconRaw.isEmpty ? '' : '${base.resolve(iconRaw)}';
    out.add(PluginEntry(
      id: id,
      name: '${p['name'] ?? id}',
      url: '$url',
      version: '${p['version'] ?? ''}',
      note: '${p['note'] ?? ''}',
      types: _types(p['types']),
      novel: isNovel,
      adult: p['adult'] == true || p['nsfw'] == true,
      lang: lang,
      site: site,
      iconUrl: iconUrl,
    ));
    if (out.length >= _maxPlugins) break;
  }
  return (name: '${j['name'] ?? ''}'.trim(), plugins: out);
}

abstract final class PluginLog {
  static final lines = ValueNotifier<List<String>>(const []);
  static const _max = 300;

  static void add(String source, List<String> entries) {
    if (entries.isEmpty) return;
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final tag = source.isEmpty ? '' : '[$source] ';
    final next = [...lines.value, for (final e in entries) '$stamp $tag$e'];
    lines.value = next.length > _max ? next.sublist(next.length - _max) : next;
    if (kDebugMode) {
      for (final e in entries) {
        debugPrint('[plugin${source.isEmpty ? '' : ' $source'}] $e');
      }
    }
  }

  static void clear() => lines.value = const [];
}

class _Run {
  final at = DateTime.now();
  final hits = ValueNotifier<List<PluginHit>>(const []);
  late final Future<List<PluginHit>> done;
}

@immutable
class PluginHit {
  const PluginHit(this.plugin, this.stream, [this.index = 0]);
  final PluginEntry plugin;
  final FoundStream stream;

  final int index;
}

@immutable
class PluginRef {
  const PluginRef({
    required this.repo,
    required this.id,
    required this.name,
    this.server = '',
    this.quality = '',
    this.label = '',
    this.audio = '',
    this.type = '',
    this.host = '',
    this.index = 0,
  });

  factory PluginRef.of(String repo, PluginHit h) {
    final s = h.stream, label = s.label?.trim() ?? '';
    return PluginRef(
      repo: repo,
      id: h.plugin.id,
      name: h.plugin.name,
      server: s.server,
      quality: s.quality,
      label: label.length > 200 ? label.substring(0, 200) : label,
      audio: s.audio ?? '',
      type: s.type,
      host: Uri.tryParse(s.url)?.host ?? '',
      index: h.index,
    );
  }

  final String repo, id, name;

  final String server, quality, label, audio, type, host;

  final int index;

  String get key => '$repo#$id#$index|$server|$quality|$label|$audio';

  Map<String, Object?> toJson() => {
    'repo': repo,
    'id': id,
    'name': name,
    'server': server,
    'quality': quality,
    'label': label.length > 200 ? label.substring(0, 200) : label,
    'audio': audio,
    'type': type,
    'host': host,
    'index': index,
  };

  static PluginRef? fromJson(Object? j) {
    if (j is! Map || j['repo'] is! String || j['id'] is! String) return null;
    final repo = j['repo'] as String, u = Uri.tryParse(repo);
    if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    final name = s('name').trim().isEmpty ? j['id'] as String : s('name').trim();
    return PluginRef(
      repo: repo,
      id: j['id'] as String,
      name: name.length > 60 ? '${name.substring(0, 60)}…' : name,
      server: s('server'),
      quality: s('quality'),
      label: s('label'),
      audio: s('audio'),
      type: s('type'),
      host: s('host'),
      index: j['index'] is num ? (j['index'] as num).toInt() : 0,
    );
  }
}

List<PluginHit> closestHits(PluginRef ref, List<PluginHit> hits) {
  String n(String? s) => (s ?? '').trim().toLowerCase();
  int score(PluginHit h) {
    final s = h.stream;
    return (h.plugin.id == ref.id ? 64 : 0) +
        (n(s.audio) == n(ref.audio) ? 32 : 0) +
        (n(s.label) == n(ref.label) ? 16 : 0) +
        (n(s.server) == n(ref.server) ? 8 : 0) +
        (n(s.quality) == n(ref.quality) ? 4 : 0) +
        (s.type == ref.type ? 2 : 0) +
        (ref.host.isNotEmpty && Uri.tryParse(s.url)?.host == ref.host ? 1 : 0);
  }

  final scored = [for (final h in hits) (h: h, score: score(h), gap: (h.index - ref.index).abs())];
  scored.sort((a, b) => a.score != b.score ? b.score - a.score : a.gap - b.gap);
  return [for (final x in scored) x.h];
}

abstract final class PluginRepos {
  @visibleForTesting
  static Directory? debugDir;

  @visibleForTesting
  static void debugReset() {
    _info.clear();
    _scripts.clear();
    _found.clear();
    _failures.clear();
    _listed.clear();
    PluginLog.clear();
  }

  static final _info = <String, PluginRepoInfo?>{};
  static final _scripts = <String, String>{};
  static final _busy = <String, Future<PluginRepoInfo>>{};

  static final _listed = <String, Future<PluginRepoInfo>>{};

  static Future<Directory> _dir(String url) async {
    final root = debugDir ?? Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}plugins');
    return Directory('${root.path}${Platform.pathSeparator}${repoKey(url)}');
  }

  static String repoKey(String url) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(url)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  static Future<PluginRepoInfo?> local(String url) async {
    if (_info.containsKey(url)) return _info[url];
    PluginRepoInfo? info;
    try {
      final f = File('${(await _dir(url)).path}${Platform.pathSeparator}index.json');
      if (f.existsSync()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map && j['plugins'] is List) {
          info = PluginRepoInfo(url: url, name: '${j['name'] ?? ''}', plugins: [for (final p in j['plugins'] as List) ?PluginEntry.fromJson(p)]);
        }
      }
    } catch (_) {}
    return _info[url] = info;
  }

  @visibleForTesting
  static ({List<String> keep, List<String> fetch, List<String> drop}) planUpdate(List<PluginEntry> installed, List<PluginEntry> listed) {
    final have = {for (final p in installed) p.id: p};
    final keep = <String>[], fetch = <String>[];
    for (final e in listed) {
      final h = have[e.id];
      if (h != null && e.version.isNotEmpty && h.version == e.version && h.url == e.url && h.format == e.format) {
        keep.add(e.id);
      } else {
        fetch.add(e.id);
      }
    }
    final listedIds = {for (final e in listed) e.id};
    return (keep: keep, fetch: fetch, drop: [for (final p in installed) if (!listedIds.contains(p.id)) p.id]);
  }

  static final installing = ValueNotifier<({String url, int done, int total})?>(null);

  static Future<PluginRepoInfo> install(String url, {String? text}) => _busy[url] ??= () async {
    try {
      return await _install(url, text);
    } finally {
      unawaited(_busy.remove(url));
    }
  }();

  static Future<PluginRepoInfo> _install(String url, String? text) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http') || uri.host.isEmpty) {
      throw const FormatException('Paste a link starting with https://');
    }
    if (text == null) {
      try {
        text = await _readSourceText(url);
      } catch (e) {
        if (e is HttpError && (e.status == 404 || e.status == 410)) throw RepoGone(url);
        throw FormatException('Could not open that link ($e).');
      }
    }
    final parsed = parseRepoFile(text, url);
    if (parsed.plugins.isEmpty) throw const FormatException('That repository lists no plugins.');
    final old = await local(url);
    final plan = planUpdate(old?.plugins ?? const [], parsed.plugins);
    final dir = await _dir(url);
    dir.createSync(recursive: true);
    File file(PluginEntry e) => File('${dir.path}${Platform.pathSeparator}${e.id}.js');
    final entries = parsed.plugins;
    final had = {for (final p in old?.plugins ?? const <PluginEntry>[]) p.id: p};
    final got = <PluginEntry?>[
      for (final e in entries)
        if (plan.keep.contains(e.id) && file(e).existsSync())
          e.vega && had[e.id] != null ? e.withCatalogs(had[e.id]!.catalogs, details: had[e.id]!.details) : e
        else if (e.novel && !file(e).existsSync())
          e
        else
          null,
    ];
    final todo = [for (var i = 0; i < entries.length; i++) if (got[i] == null) i];
    var next = 0, done = 0;
    installing.value = (url: url, done: 0, total: todo.length);
    Future<void> worker() async {
      while (next < todo.length) {
        final i = todo[next++];
        final e = entries[i];
        try {
          final code = await _download(e);
          if (code.length <= _maxScript) {
            await file(e).writeAsString(code);
            _scripts.remove('$url#${e.id}');
            got[i] = e.vega ? await _describeVega(e, code) : e;
          }
        } catch (_) {
          if (file(e).existsSync()) got[i] = old?.plugins.where((p) => p.id == e.id).firstOrNull ?? e;
        }
        installing.value = (url: url, done: ++done, total: todo.length);
      }
    }

    try {
      await Future.wait([for (var w = 0; w < _downloadsAtOnce; w++) worker()]);
    } finally {
      installing.value = null;
    }
    final kept = [for (final e in got) ?e];
    if (kept.isEmpty && !entries.every((e) => e.novel)) {
      throw const FormatException("None of the repository's scripts could be downloaded.");
    }
    final finalList = [for (var i = 0; i < entries.length; i++) got[i] ?? (entries[i].novel ? entries[i] : null)].whereType<PluginEntry>().toList();
    if (finalList.isEmpty) throw const FormatException("None of the repository's scripts could be downloaded.");
    for (final id in plan.drop) {
      try {
        File('${dir.path}${Platform.pathSeparator}$id.js').deleteSync();
      } catch (_) {}
      try {
        File('${dir.path}${Platform.pathSeparator}${id}_storage.json').deleteSync();
      } catch (_) {}
      _scripts.remove('$url#$id');
    }
    final info = PluginRepoInfo(url: url, name: parsed.name.isEmpty ? uri.host : parsed.name, plugins: finalList);
    await File('${dir.path}${Platform.pathSeparator}index.json').writeAsString(jsonEncode({
      'url': url,
      'name': info.name,
      'plugins': [for (final p in finalList) p.toJson()],
    }));
    _info[url] = info;
    _listed.remove(url);
    _found.removeWhere((k, _) => k.startsWith('$url|'));
    return info;
  }

  static Future<void> remove(String url) async {
    _info.remove(url);
    _scripts.removeWhere((k, _) => k.startsWith('$url#'));
    _found.removeWhere((k, _) => k.startsWith('$url|'));
    try {
      final d = await _dir(url);
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }

  static Future<String?> _script(String url, PluginEntry p, {bool fetch = false}) async {
    final key = '$url#${p.id}';
    if (_scripts[key] case final s?) return s;
    try {
      final d = await _dir(url);
      final f = File('${d.path}${Platform.pathSeparator}${p.id}.js');
      if (f.existsSync()) return _scripts[key] = await f.readAsString();
      if ((!fetch && !p.novel) || _plainlyLocal(Uri.parse(p.url))) return null;
      final code = await _download(p);
      if (code.length > _maxScript) return null;
      if (p.novel) {
        try {
          d.createSync(recursive: true);
          await f.writeAsString(code);
        } catch (_) {}
      }
      return _scripts[key] = code;
    } catch (_) {
      return null;
    }
  }

  static Future<File> _storageFile(String url, String id) async {
    final d = await _dir(url);
    return File('${d.path}${Platform.pathSeparator}${id}_storage.json');
  }

  static Future<Map<String, String>> _readStorage(String url, String id) async {
    try {
      final f = await _storageFile(url, id);
      if (!f.existsSync()) return {};
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return {};
      return {for (final e in raw.entries) '${e.key}': '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeStorage(String url, String id, Map<String, String> data) async {
    try {
      final f = await _storageFile(url, id);
      f.parent.createSync(recursive: true);
      await f.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  static Future<Object?> ask(String url, String id, String entry, Map<String, Object?> args) async {
    var info = await local(url) ?? await install(url);
    var p = info.plugins.where((x) => x.id == id).firstOrNull;
    if (p == null) {
      info = await install(url);
      p = info.plugins.where((x) => x.id == id).firstOrNull;
    }
    if (p == null) throw StateError('the repository no longer has that plugin');
    final plugin = p;
    final code = await _script(url, plugin, fetch: true);
    if (code == null) throw StateError("the plugin's script isn't on this device");
    final initialStorage = plugin.novel ? await _readStorage(url, plugin.id) : null;
    return callPlugin(
      code,
      entry,
      args,
      name: plugin.name,
      storage: initialStorage,
      onStorageChanged: plugin.novel ? (updated) => unawaited(_writeStorage(url, plugin.id, updated)) : null,
    );
  }

  static Future<PluginEntry> _describeVega(PluginEntry e, String code) async {
    try {
      final r = await callPlugin('$_describeStub\n$code', '__vyseDescribe', const {}, name: e.name, bare: true);
      if (r is! Map) return e;
      List<({String title, String filter})> list(Object? v) => [
        for (final x in v is List ? v : const [])
          if (x is Map && x['title'] is String && (x['title'] as String).trim().isNotEmpty) (title: (x['title'] as String).trim(), filter: '${x['filter'] ?? ''}'),
      ];
      final cats = list(r['catalogs']), genres = list(r['genres']);
      String kind(String title) {
        final t = title.toLowerCase();
        if (RegExp(r'\b(movies?|films?)\b').hasMatch(t)) return 'movie';
        if (RegExp(r'\b(series|shows?|tv|seasons?|dramas?|anime|web)\b').hasMatch(t)) return 'series';
        return 'movie';
      }

      return e.withCatalogs([
        for (final (i, c) in cats.take(30).indexed) PluginCatalog(id: 'c$i', name: c.title, type: e.comic ? 'comic' : kind(c.title), filter: c.filter),
        if (genres.isNotEmpty) PluginCatalog(id: 'genre', name: 'Genres', type: e.comic ? 'comic' : 'movie', genres: [for (final g in genres.take(60)) g.title], genreRequired: true),
        if (r['search'] == true) PluginCatalog(id: 'search', name: 'Search', type: e.comic ? 'comic' : 'movie', search: true, searchOnly: true),
      ], details: r['meta'] == true);
    } catch (_) {
      return e;
    }
  }

  static Future<String> _readSourceText(String url) =>
      fetchText(url, timeout: const Duration(seconds: 20));

  static Future<String> _download(PluginEntry e) async => e.vega
      ? await composeVegaPlugin(e.url, e.version, _readSourceText)
      : e.scraper
      ? composeScraperPlugin(e.id, e.version, await _readSourceText(e.url))
      : e.novel
      ? composeNovelPlugin(e.id, e.version, await _readSourceText(e.url))
      : await _readSourceText(e.url);

  static Future<PluginRepoInfo> _listing(String url) {
    final f = _listed[url] ??= () async {
      final uri = Uri.tryParse(url);
      if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http') || _plainlyLocal(uri)) throw const FormatException('Not a web link.');
      final parsed = parseRepoFile(await fetchText(url, timeout: const Duration(seconds: 20)), url);
      return PluginRepoInfo(url: url, name: parsed.name.isEmpty ? uri.host : parsed.name, plugins: parsed.plugins);
    }();
    unawaited(f.then<void>((_) {}, onError: (Object _) {
      if (_listed[url] == f) _listed.remove(url);
    }));
    return f;
  }

  static final _found = <String, _Run>{};

  static final _failures = <String, int>{};

  static Future<List<PluginHit>> find(String url, Map<String, Object?> query, {void Function(List<PluginHit> soFar)? onSome}) =>
      _cached('$url|${jsonEncode(query)}', (soFar) => _find(url, query, soFar), onSome);

  static Future<List<PluginHit>> findFor(String url, Map<String, Object?> query, {String? only, String? except}) => _cached(
    '$url|${only ?? ''}|${except ?? ''}|${jsonEncode(query)}',
    (soFar) => _find(url, query, soFar, only: only, except: except, borrow: true, untilFound: except != null),
    null,
  );

  static Future<List<PluginHit>> _cached(String key, Future<List<PluginHit>> Function(ValueNotifier<List<PluginHit>> soFar) start, void Function(List<PluginHit> soFar)? onSome) async {
    final had = _found[key];
    final _Run run;
    if (had != null && DateTime.now().difference(had.at) < const Duration(minutes: 10)) {
      run = had;
    } else {
      run = _found[key] = _Run();
      run.done = start(run.hits);
      unawaited(run.done.then((l) {
        if (l.isEmpty && _found[key] == run) _found.remove(key);
      }, onError: (Object _) {
        if (_found[key] == run) _found.remove(key);
      }));
    }
    if (onSome == null) return run.done;
    void tell() => onSome(run.hits.value);
    if (run.hits.value.isNotEmpty) tell();
    run.hits.addListener(tell);
    try {
      return await run.done;
    } finally {
      run.hits.removeListener(tell);
    }
  }

  static Future<List<PluginHit>> _find(
    String url,
    Map<String, Object?> query,
    ValueNotifier<List<PluginHit>> soFar, {
    String? only,
    String? except,
    bool borrow = false,
    bool untilFound = false,
  }) async {
    var info = await local(url);
    if (borrow && (info == null || (only != null && !info.plugins.any((p) => p.id == only)))) {
      info = await _listing(url);
    }
    info ??= await install(url);
    final tv = query['isTv'] == true;
    final shorts = query['isShorts'] == true || '${query['type'] ?? ''}'.toLowerCase() == 'shorts';
    final plugins = [
      for (final p in info.plugins)
        if (((!p.comic && !p.novel) || only != null) &&
            (only != null ||
                (shorts ? p.isShorts : (!p.isShortsOnly && p.types.contains(tv ? 'tv' : 'movie')))) &&
            (only == null || p.id == only) &&
            p.id != except)
          p,
    ];
    int fails(int i) => _failures['$url#${plugins[i].id}'] ?? 0;
    final order = [for (var i = 0; i < plugins.length; i++) i]..sort((a, b) => fails(a) != fails(b) ? fails(a) - fails(b) : a - b);
    final found = List<List<PluginHit>>.filled(plugins.length, const []);
    var next = 0;
    Future<void> worker() async {
      while (next < order.length && !(untilFound && soFar.value.isNotEmpty)) {
        final i = order[next++];
        final p = plugins[i];
        final code = await _script(url, p, fetch: borrow);
        if (code == null) continue;
        try {
          found[i] = [for (final (n, s) in (await runPlugin(code, query, name: p.name)).indexed) PluginHit(p, s, n)];
          _failures.remove('$url#${p.id}');
        } catch (_) {
          _failures['$url#${p.id}'] = fails(i) + 1;
        }
        if (found[i].isNotEmpty) soFar.value = [for (final l in found) ...l];
      }
    }

    await Future.wait([for (var w = 0; w < _atOnce; w++) worker()]);
    return [for (final l in found) ...l];
  }
}


const _prelude = r'''
var __cb = {}, __n = 0;
function http(url, opts) {
  return new Promise(function (resolve) {
    var id = ++__n;
    __cb[id] = resolve;
    sendMessage('http', JSON.stringify({ id: id, url: String(url), opts: opts || {} }));
  });
}
function __reply(id, r) { var f = __cb[id]; delete __cb[id]; if (f) f(r); }
// WebCrypto, as a browser has it: crypto.subtle's usual parts (AES-GCM, AES-CBC, AES-CTR, SHA
// digests, HMAC, PBKDF2), done by the app and answered like http() (web_crypto.dart); and
// crypto.getRandomValues. Some scrapers decrypt their links with it.
(function () {
  var c = globalThis.crypto || (globalThis.crypto = {});
  function bytes(d) {
    if (d == null) return new Uint8Array(0);
    if (d instanceof ArrayBuffer) return new Uint8Array(d);
    if (ArrayBuffer.isView(d)) return new Uint8Array(d.buffer, d.byteOffset, d.byteLength);
    if (Array.isArray(d)) return new Uint8Array(d);
    throw new TypeError('crypto.subtle: expected an ArrayBuffer or a typed array');
  }
  function b64(d) { var u = bytes(d), s = ''; for (var i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); }
  function unb64(s) { var b = atob(s), u = new Uint8Array(b.length); for (var i = 0; i < b.length; i++) u[i] = b.charCodeAt(i); return u.buffer; }
  function b64url(s) { s = String(s).replace(/-/g, '+').replace(/_/g, '/'); while (s.length % 4) s += '='; return s; }
  function name(a) { return String(typeof a === 'string' ? a : (a && a.name) || '').toUpperCase(); }
  function hashOf(a) { var h = a && a.hash; return h ? name(h) : 'SHA-256'; }
  function key(raw, alg, extractable, usages) { return { type: 'secret', extractable: !!extractable, usages: usages || [], algorithm: typeof alg === 'string' ? { name: alg } : alg, __raw: raw }; }
  function ask(m) {
    return new Promise(function (resolve, reject) {
      var id = ++__n;
      __cb[id] = function (r) { if (!r || r.error) reject(new Error((r && r.error) || 'crypto.subtle failed')); else resolve(unb64(r.data)); };
      m.id = id;
      sendMessage('subtle', JSON.stringify(m));
    });
  }
  function cipher(op, alg, k, data) {
    var n = name(alg), m = { op: op, alg: n, key: k.__raw, data: b64(data) };
    if (n === 'AES-GCM') { m.iv = b64(alg.iv); m.tagLength = alg.tagLength || 128; if (alg.additionalData) m.aad = b64(alg.additionalData); }
    else if (n === 'AES-CBC') m.iv = b64(alg.iv);
    else if (n === 'AES-CTR') m.iv = b64(alg.counter);
    return ask(m);
  }
  if (typeof c.getRandomValues !== 'function') {
    c.getRandomValues = function (a) {
      var u = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
      for (var i = 0; i < u.length; i++) u[i] = Math.floor(Math.random() * 256);
      return a;
    };
  }
  if (c.subtle) return;
  var s = c.subtle = {
    importKey: function (format, data, alg, extractable, usages) {
      try {
        if (format === 'raw') return Promise.resolve(key(b64(data), alg, extractable, usages));
        if (format === 'jwk' && data && data.k) return Promise.resolve(key(b64url(data.k), alg, extractable, usages));
      } catch (e) { return Promise.reject(e); }
      return Promise.reject(new Error('crypto.subtle: only raw and jwk keys'));
    },
    exportKey: function (format, k) {
      if (format === 'raw') return Promise.resolve(unb64(k.__raw));
      if (format === 'jwk') return Promise.resolve({ kty: 'oct', k: k.__raw.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''), ext: true });
      return Promise.reject(new Error('crypto.subtle: only raw and jwk keys'));
    },
    encrypt: function (alg, k, data) { return cipher('encrypt', alg, k, data); },
    decrypt: function (alg, k, data) { return cipher('decrypt', alg, k, data); },
    digest: function (alg, data) { return ask({ op: 'digest', hash: name(alg), data: b64(data) }); },
    sign: function (alg, k, data) { return ask({ op: 'sign', hash: hashOf(k.algorithm), key: k.__raw, data: b64(data) }); },
    verify: function (alg, k, sig, data) {
      return s.sign(alg, k, data).then(function (mac) {
        var a = new Uint8Array(mac), b = bytes(sig), d = a.length ^ b.length;
        for (var i = 0; i < a.length && i < b.length; i++) d |= a[i] ^ b[i];
        return d === 0;
      });
    },
    deriveBits: function (alg, k, length) {
      if (name(alg) !== 'PBKDF2') return Promise.reject(new Error('crypto.subtle: deriveBits does PBKDF2 only'));
      return ask({ op: 'pbkdf2', hash: hashOf(alg), salt: b64(alg.salt), iterations: alg.iterations, key: k.__raw, length: length || 256 });
    },
    deriveKey: function (alg, k, derived, extractable, usages) {
      return s.deriveBits(alg, k, (derived && derived.length) || 256).then(function (bits) { return key(b64(bits), derived, extractable, usages); });
    }
  };
})();
// timers: the engine's setTimeout gives no id back and has no clearTimeout; these do, over it
(function () {
  var later = typeof setTimeout === 'function' ? setTimeout : null, on = {}, n = 0;
  if (!later) return;
  globalThis.setTimeout = function (fn, ms) {
    var args = Array.prototype.slice.call(arguments, 2), id = ++n;
    on[id] = true;
    later(function () { if (on[id]) { delete on[id]; if (typeof fn === 'function') fn.apply(null, args); } }, ms || 0);
    return id;
  };
  globalThis.clearTimeout = function (id) { delete on[id]; };
  globalThis.setInterval = function (fn, ms) {
    var args = Array.prototype.slice.call(arguments, 2), id = ++n;
    on[id] = true;
    (function tick() { later(function () { if (!on[id]) return; if (typeof fn === 'function') fn.apply(null, args); if (on[id]) tick(); }, ms || 0); })();
    return id;
  };
  globalThis.clearInterval = globalThis.clearTimeout;
})();
var __b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function btoa(s) {
  s = String(s); var o = '';
  for (var i = 0; i < s.length; i += 3) {
    var a = s.charCodeAt(i), b = s.charCodeAt(i + 1), c = s.charCodeAt(i + 2);
    o += __b64[a >> 2] + __b64[((a & 3) << 4) | (b >> 4 || 0)] +
      (isNaN(b) ? '=' : __b64[((b & 15) << 2) | (c >> 6 || 0)]) + (isNaN(c) ? '=' : __b64[c & 63]);
  }
  return o;
}
function atob(s) {
  s = String(s).replace(/[^A-Za-z0-9+\/]/g, ''); var o = '';
  for (var i = 0; i < s.length; i += 4) {
    var a = __b64.indexOf(s[i]), b = __b64.indexOf(s[i + 1]), c = __b64.indexOf(s[i + 2]), d = __b64.indexOf(s[i + 3]);
    o += String.fromCharCode((a << 2) | (b >> 4));
    if (c >= 0) o += String.fromCharCode(((b & 15) << 4) | (c >> 2));
    if (d >= 0) o += String.fromCharCode(((c & 3) << 6) | d);
  }
  return o;
}
function __run(q) {
  try {
    Promise.resolve(getStreams(q)).then(
      function (r) { sendMessage('done', JSON.stringify({ ok: true, streams: r || [] })); },
      function (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); });
  } catch (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); }
}
// another of the plugin's functions (a catalog page, a title's details), by its global name
function __call(name, q) {
  try {
    var f = globalThis[name];
    if (typeof f !== 'function') { sendMessage('done', JSON.stringify({ ok: false, error: 'no ' + name + ' function' })); return; }
    Promise.resolve(f(q)).then(
      function (r) { sendMessage('done', JSON.stringify({ ok: true, value: r === undefined ? null : r })); },
      function (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); });
  } catch (e) { sendMessage('done', JSON.stringify({ ok: false, error: String((e && e.message) || e) })); }
}
// console.log / info / warn / error: kept in the plugin log (a TV has no readable logcat)
console.log = console.info = console.warn = console.error = function () {
  var a = [];
  for (var i = 0; i < arguments.length; i++) a.push(String(arguments[i]));
  sendMessage('plog', JSON.stringify(a.join(' ')));
};
''';

@visibleForTesting
Future<Map<String, Object?>> Function(String code, Map<String, Object?> query)? debugPluginEngine;

@visibleForTesting
Future<Map<String, Object?>> Function(String code, String entry, Map<String, Object?> args)? debugPluginCall;

@visibleForTesting
String get vegaDescribeStub => _describeStub;

const _describeStub = r'''
var __vegaMods = {};
var __vega = { source: function () {}, module: function (n, f) { __vegaMods[n] = f; } };
function __vyseDescribe() {
  var ex = {};
  if (__vegaMods.catalog) {
    var m = { exports: ex };
    try { __vegaMods.catalog(m.exports, m, function () { return {}; }, function () { return Promise.resolve(); }, {}); ex = m.exports || {}; }
    catch (e) { console.log('catalog: ' + ((e && e.message) || e)); }
  }
  function list(v) {
    return Array.isArray(v) ? v.filter(function (x) { return x && typeof x.title === 'string'; })
      .map(function (x) { return { title: x.title, filter: x.filter == null ? '' : String(x.filter) }; }) : [];
  }
  return { catalogs: list(ex.catalog), genres: list(ex.genres), search: !!__vegaMods.posts, meta: !!__vegaMods.meta };
}
''';

JavascriptRuntime _newRuntime(int memoryLimit) {
  if (Platform.isAndroid || Platform.isLinux || Platform.isWindows) {
    return QuickJsRuntime2(timeout: 20000, memoryLimit: _canLimitMemory ? memoryLimit : null);
  }
  return getJavascriptRuntime(xhr: false);
}

final bool _canLimitMemory = () {
  try {
    final lib = Platform.isWindows
        ? DynamicLibrary.open('quickjs_c_bridge.dll')
        : Platform.isLinux
        ? DynamicLibrary.open(Platform.environment['LIBQUICKJSC_PATH'] ?? Platform.environment['LIBQUICKJSC_TEST_PATH'] ?? _quickJsLibrary)
        : Platform.isAndroid
        ? DynamicLibrary.open('libfastdev_quickjs_runtime.so')
        : null;
    return lib?.providesSymbol('jsSetMemoryLimit') ?? false;
  } catch (_) {
    return false;
  }
}();

@visibleForTesting
bool get pluginMemoryLimited => _canLimitMemory;

bool _deepBound = false;

String get _quickJsLibrary => WebOS.isTv
    ? '${File(Platform.resolvedExecutable).parent.path}/lib/libquickjs_c_bridge_plugin.so'
    : (TizenTv.isTv ? (TizenTv.library('libquickjs_c_bridge_plugin.so') ?? 'libquickjs_c_bridge_plugin.so') : 'libquickjs_c_bridge_plugin.so');

void _loadQuickJsDeepBound() {
  if (_deepBound || !Platform.isLinux) return;
  _deepBound = true;
  try {
    final dlopen = DynamicLibrary.process().lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>('dlopen');
    final name = _quickJsLibrary.toNativeUtf8();
    dlopen(name, 0x2 | 0x8);
    malloc.free(name);
  } catch (_) {}
}

String? _vegaRuntimeJs, _scraperRuntimeJs, _novelRuntimeJs;

Future<String> _vegaRuntime() async => _vegaRuntimeJs ??= await rootBundle.loadString('assets/plugins/vega_runtime.js');

Future<String> _scraperRuntime() async => _scraperRuntimeJs ??= await rootBundle.loadString('assets/plugins/scraper_runtime.js');

Future<String> _novelRuntime() async => _novelRuntimeJs ??= await rootBundle.loadString('assets/plugins/novel_runtime.js');

String? _helpersJs;

Future<String> _helpers() async {
  if (_helpersJs != null) return _helpersJs!;
  try {
    return _helpersJs = await rootBundle.loadString('assets/plugins/helpers.js');
  } catch (_) {
    return '';
  }
}

Future<List<FoundStream>> runPlugin(String code, Map<String, Object?> query, {String name = ''}) async {
  final Map<String, Object?> res;
  final engine = debugPluginEngine;
  if (engine != null) {
    res = await engine(code, query);
  } else {
    _loadQuickJsDeepBound();
    final helpers = await _helpers();
    final script = await _withRuntime(code);
    final memory = _memoryHere;
    final dns = EncryptedDns.carry();
    try {
      res = await _Engines.run(() => Isolate.run(() {
        EncryptedDns.adopt(dns);
        return _execute(script, query, helpers, memoryLimit: memory);
      }), _runTimeout + const Duration(seconds: 5));
    } on TimeoutException {
      PluginLog.add(name, ['stopped: no answer in ${(_runTimeout + const Duration(seconds: 5)).inSeconds} s']);
      rethrow;
    }
  }
  final error = res['error'] as String?;
  final streams = parseStreams(res['streams']);
  PluginLog.add(name, [
    ...((res['log'] as List?) ?? const []).map((l) => '$l'),
    if (error != null) 'ERROR: $error' else 'done: ${streams.length} stream${streams.length == 1 ? '' : 's'}',
  ]);
  if (error != null) throw StateError(error);
  return streams;
}

Future<String> _withRuntime(String code) async {
  if (code.startsWith(vegaMarker)) return '${await _vegaRuntime()}\n$code';
  if (code.startsWith(scraperMarker)) return '${await _vegaRuntime()}\n${await _scraperRuntime()}\n$code';
  if (code.startsWith(novelMarker)) return '${await _vegaRuntime()}\n${await _novelRuntime()}\n$code';
  return code;
}

Future<Object?> callPlugin(
  String code,
  String entry,
  Map<String, Object?> args, {
  String name = '',
  bool bare = false,
  Map<String, String>? storage,
  void Function(Map<String, String> updated)? onStorageChanged,
}) async {
  final Map<String, Object?> res;
  final hook = debugPluginCall;
  if (hook != null) {
    res = await hook(code, entry, args);
  } else {
    _loadQuickJsDeepBound();
    final helpers = bare ? '' : await _helpers();
    final script = bare ? code : await _withRuntime(code);
    final memory = _memoryHere;
    final dns = EncryptedDns.carry();
    try {
      res = await _Engines.run(() => Isolate.run(() {
        EncryptedDns.adopt(dns);
        return _execute(script, args, helpers, entry: entry, memoryLimit: memory, storage: storage);
      }), _runTimeout + const Duration(seconds: 5));
    } on TimeoutException {
      PluginLog.add(name, ['$entry stopped: no answer in ${(_runTimeout + const Duration(seconds: 5)).inSeconds} s']);
      rethrow;
    }
  }
  if (onStorageChanged != null && res['storage'] is Map) {
    onStorageChanged({for (final e in (res['storage'] as Map).entries) '${e.key}': '${e.value}'});
  }
  final error = res['error'] as String?;
  PluginLog.add(name, [
    ...((res['log'] as List?) ?? const []).map((l) => '$l'),
    if (error != null) '$entry ERROR: $error',
  ]);
  if (error != null) throw StateError(error);
  return res['value'];
}

@visibleForTesting
Future<Map<String, Object?>> executeScriptForTest(
  String code,
  Map<String, Object?> query,
  String helpers, {
  String? entry,
  Map<String, String>? storage,
}) {
  _loadQuickJsDeepBound();
  return _execute(code, query, helpers, entry: entry, storage: storage);
}

Future<Map<String, Object?>> _execute(
  String code,
  Map<String, Object?> query,
  String helpers, {
  String? entry,
  int memoryLimit = _memoryLimit,
  Map<String, String>? storage,
}) async {
  final logs = <String>[];
  final storageState = <String, String>{...?storage};
  var storageDirty = false;
  final rt = _newRuntime(memoryLimit);
  final done = Completer<Map<String, dynamic>>();
  var closed = false;
  final pump = Timer.periodic(const Duration(milliseconds: 15), (_) {
    if (!closed) rt.executePendingJob();
  });
  try {
    rt.onMessage('plog', (a) {
      if (a is String && logs.length < 300) logs.add(a.length > 400 ? '${a.substring(0, 400)}…' : a);
      return null;
    });
    rt.onMessage('storage', (a) {
      if (a is! Map) return null;
      final op = '${a['op'] ?? ''}';
      final key = '${a['key'] ?? ''}';
      if (op == 'set' && key.isNotEmpty && storageState.length < 256) {
        final v = '${a['value'] ?? ''}';
        if (v.length <= 65536) {
          storageState[key] = v;
          storageDirty = true;
        }
      } else if (op == 'delete') {
        if (storageState.remove(key) != null) storageDirty = true;
      } else if (op == 'clear') {
        if (storageState.isNotEmpty) {
          storageState.clear();
          storageDirty = true;
        }
      }
      return null;
    });
    rt.onMessage('done', (a) {
      if (!done.isCompleted) done.complete(a is Map ? Map<String, dynamic>.from(a) : {'ok': false, 'error': 'bad answer'});
      return null;
    });
    rt.onMessage('http', (a) {
      final id = a is Map ? a['id'] : null;
      if (id is! int) return null;
      unawaited(() async {
        Map<String, Object?> res;
        try {
          res = await _request('${a['url']}', a['opts'] is Map ? Map<String, dynamic>.from(a['opts'] as Map) : const {});
        } catch (e) {
          res = {'status': 0, 'error': '$e', 'text': '', 'headers': <String, String>{}, 'url': '${a['url']}'};
        }
        if (closed) return;
        rt.evaluate('__reply($id, ${jsonEncode(res)})');
        rt.executePendingJob();
      }());
      return null;
    });
    rt.onMessage('subtle', (a) {
      final id = a is Map ? a['id'] : null;
      if (id is! int) return null;
      Map<String, Object?> res;
      try {
        res = {'data': base64Encode(webCrypto(Map<String, dynamic>.from(a as Map)))};
      } catch (e) {
        res = {'error': '$e'.split('\n').first};
      }
      unawaited(
        Future(() {
          if (closed) return;
          rt.evaluate('__reply($id, ${jsonEncode(res)})');
          rt.executePendingJob();
        }),
      );
      return null;
    });
    final pre = rt.evaluate(_prelude);
    if (pre.isError) throw StateError('engine: ${pre.stringResult}');
    if (storageState.isNotEmpty) {
      final st = rt.evaluate('globalThis.__novelStorage = ${jsonEncode(storageState)};');
      if (st.isError) throw StateError('storage: ${st.stringResult}');
    }
    if (helpers.isNotEmpty) {
      final h = rt.evaluate(helpers, sourceUrl: 'helpers.js');
      if (h.isError) throw StateError('helpers: ${h.stringResult}');
    }
    final loaded = rt.evaluate(code, sourceUrl: 'plugin.js');
    if (loaded.isError) throw StateError('script: ${loaded.stringResult}');
    final started = rt.evaluate(
      entry != null
          ? '__call(${jsonEncode(entry)}, ${jsonEncode(query)})'
          : 'typeof getStreams === "function" ? __run(${jsonEncode(query)}) : sendMessage("done", JSON.stringify({ok:false,error:"no getStreams function"}))',
    );
    if (started.isError) throw StateError('script: ${started.stringResult}');
    rt.executePendingJob();
    final r = await done.future.timeout(_runTimeout);
    if (r['ok'] != true) throw StateError('${r['error']}');
    if (entry != null) {
      return {'value': r['value'], 'log': logs, if (storageDirty) 'storage': storageState};
    }
    return {'streams': r['streams'] is List ? r['streams'] as List : const [], 'log': logs};
  } catch (e) {
    return {if (entry == null) 'streams': const [], 'log': logs, 'error': e.toString().split('\n').first};
  } finally {
    closed = true;
    pump.cancel();
    try {
      rt.dispose();
    } catch (_) {}
  }
}

@visibleForTesting
List<FoundStream> parseStreams(Object? v) {
  if (v is! List) return const [];
  final out = <FoundStream>[];
  for (final s in v) {
    if (s is! Map) continue;
    final url = s['url'];
    if (url is! String || !(url.startsWith('http://') || url.startsWith('https://'))) continue;
    final h = s['headers'];
    final headers = h is Map ? {for (final e in h.entries) '${e.key}': '${e.value}'} : const <String, String>{};
    final server = s['server'] == null ? 'Server' : '${s['server']}';
    final subs = <SubtitleTrack>[];
    if (s['subtitles'] is List) {
      for (final (i, subItem) in (s['subtitles'] as List).indexed) {
        if (subItem is! Map) continue;
        final subUrl = subItem['url'];
        if (subUrl is! String || !(subUrl.startsWith('http://') || subUrl.startsWith('https://'))) continue;
        final subHeaders = subItem['headers'] is Map
            ? {...headers, for (final e in (subItem['headers'] as Map).entries) '${e.key}': '${e.value}'}
            : headers;
        final rawFmt = '${subItem['format'] ?? ''}'.trim().toLowerCase();
        final extMatch = RegExp(r'\.(vtt|ass|ssa|srt)(?:$|\?)', caseSensitive: false).firstMatch(subUrl)?.group(1)?.toLowerCase();
        final fmt = rawFmt.isNotEmpty ? (rawFmt == 'ssa' ? 'ass' : rawFmt) : (extMatch == 'ssa' ? 'ass' : (extMatch ?? 'srt'));
        final rawLang = '${subItem['lang'] ?? subItem['language'] ?? 'en'}'.trim();
        final subLabel = '${subItem['label'] ?? subItem['name'] ?? ''}'.trim();
        subs.add(
          streamSubtitle(
            i,
            server,
            rawLang.isEmpty ? 'en' : rawLang,
            subUrl,
            format: fmt,
            release: subLabel,
            headers: subHeaders,
          ),
        );
      }
    }
    final quals = <({String label, String url})>[];
    if (s['qualities'] is List) {
      for (final q in s['qualities'] as List) {
        if (q is! Map) continue;
        final qUrl = q['url'];
        if (qUrl is! String || !(qUrl.startsWith('http://') || qUrl.startsWith('https://'))) continue;
        final label = '${q['label'] ?? q['quality'] ?? ''}'.trim();
        if (label.isEmpty) continue;
        quals.add((label: label, url: qUrl));
      }
    }
    out.add(
      FoundStream(
        url: url,
        type: s['type'] is String ? s['type'] as String : null,
        quality: s['quality'] == null ? 'Auto' : '${s['quality']}',
        server: server,
        label: s['label'] is String ? s['label'] as String : null,
        audio: audioOf(s['audio']),
        headers: headers,
        qualities: quals.length > 1 ? quals : const [],
        subtitles: subs,
        thumbsVtt: s['thumbsVtt'] is String ? s['thumbsVtt'] as String : null,
      ),
    );
  }
  return out;
}


@visibleForTesting
bool isPrivateAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal || a.isMulticast) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 || b[0] == 0 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  if (b.length == 16) {
    if ((b[0] & 0xfe) == 0xfc) return true;
    if (b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
      return isPrivateAddress(InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))));
    }
  }
  return false;
}

Future<void> _checkHost(Uri u) async {
  if (u.scheme != 'http' && u.scheme != 'https') throw StateError('only http and https links');
  if (_plainlyLocal(u)) throw StateError("this device's network is off limits");
  final host = u.host.toLowerCase();
  final literal = InternetAddress.tryParse(host);
  final addrs = literal != null ? [literal] : await EncryptedDns.lookup(host);
  if (addrs.isEmpty || addrs.any(isPrivateAddress)) throw StateError("this device's network is off limits");
}

bool _plainlyLocal(Uri u) {
  final host = u.host.toLowerCase();
  if (host.isEmpty || host == 'localhost' || host.endsWith('.local') || host.endsWith('.localhost') || host.endsWith('.internal')) return true;
  final literal = InternetAddress.tryParse(host);
  return literal != null && isPrivateAddress(literal);
}

const _novelHeaders = {
  'Accept': '*/*',
  'Accept-Language': '*',
  'Sec-Fetch-Mode': 'cors',
  'Cache-Control': 'max-age=0',
};

@visibleForTesting
void addPluginHeaderDefaults(Map<String, String> headers, Map<String, String> defaults) {
  final have = {for (final k in headers.keys) k.toLowerCase()};
  for (final e in defaults.entries) {
    if (!have.contains(e.key.toLowerCase())) headers[e.key] = e.value;
  }
}

Future<Map<String, Object?>> _request(String url, Map<String, dynamic> opts) async {
  var u = Uri.parse(url);
  final method = '${opts['method'] ?? 'GET'}'.toUpperCase();
  final headers = <String, String>{
    if (opts['headers'] is Map)
      for (final e in (opts['headers'] as Map).entries) '${e.key}': '${e.value}',
  };
  addPluginHeaderDefaults(headers, {'User-Agent': sdkUA, if (opts['novel'] == true) ..._novelHeaders});
  String? reqReferer;
  for (final e in headers.entries) {
    if (e.key.toLowerCase() == 'referer' && e.value.isNotEmpty) {
      reqReferer = e.value;
      learnHotlinkReferer(u.host, reqReferer);
      break;
    }
  }
  String? body;
  if (opts['formEntries'] is List) {
    final pairs = <String>[];
    for (final entry in opts['formEntries'] as List) {
      if (entry is Map && entry['key'] != null) {
        pairs.add('${Uri.encodeQueryComponent('${entry['key']}')}=${Uri.encodeQueryComponent('${entry['value'] ?? ''}')}');
      }
    }
    body = pairs.join('&');
    if (!headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
      headers['Content-Type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
    }
  } else if (opts['body'] != null) {
    body = opts['body'] is String ? opts['body'] as String : jsonEncode(opts['body']);
  }
  final textEncoding = '${opts['textEncoding'] ?? ''}'.trim().toLowerCase();
  final binary = opts['binary'] == true;
  final maxBody = opts['large'] == true ? _maxNovelBody : _maxBody;
  final timeout = Duration(milliseconds: ((opts['timeout'] as num?)?.toInt() ?? 15000).clamp(1000, 30000));
  http.Response? res;
  for (var hop = 0; hop < 6; hop++) {
    await _checkHost(u);
    final rq = http.Request(hop == 0 ? method : 'GET', u)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (hop == 0 && body != null) rq.body = body;
    final streamed = await netClient.send(rq).timeout(timeout);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in streamed.stream.timeout(timeout)) {
      bytes.add(chunk);
      if (bytes.length > maxBody) throw StateError('answer too large');
    }
    res = http.Response.bytes(bytes.takeBytes(), streamed.statusCode, headers: streamed.headers, request: rq);
    final loc = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && loc != null) {
      u = u.resolve(loc);
      continue;
    }
    break;
  }
  final r = res!;
  final text = switch (textEncoding) {
    'latin1' || 'iso-8859-1' => latin1.decode(r.bodyBytes, allowInvalid: true),
    'ascii' => ascii.decode(r.bodyBytes, allowInvalid: true),
    _ => utf8.decode(r.bodyBytes, allowMalformed: true),
  };
  return {
    'status': r.statusCode,
    'url': '$u',
    'headers': {for (final e in r.headers.entries) e.key.toLowerCase(): e.value},
    'text': text,
    if (binary || (opts['large'] == true && _binaryType(r.headers['content-type'] ?? ''))) 'base64': base64Encode(r.bodyBytes),
  };
}

bool _binaryType(String type) {
  final t = type.toLowerCase();
  return t.startsWith('image/') ||
      t.startsWith('audio/') ||
      t.startsWith('video/') ||
      t.startsWith('font/') ||
      t.contains('zip') ||
      t.contains('epub') ||
      t.contains('octet-stream') ||
      t.contains('pdf') ||
      t.contains('protobuf');
}
