
import 'package:flutter/foundation.dart';

import '../addons.dart';
import 'js_plugins.dart';

abstract final class PluginCatalogs {
  static String prefix(String repoUrl) => 'pl:${PluginRepos.repoKey(repoUrl)}:';

  static String wrap(String repoUrl, String plugin, String own) => '${prefix(repoUrl)}$plugin:$own';

  static ({String plugin, String own})? unwrap(String repoUrl, String? id) {
    final p = prefix(repoUrl);
    if (id == null || !id.startsWith(p)) return null;
    final rest = id.substring(p.length);
    final at = rest.indexOf(':');
    if (at <= 0 || at == rest.length - 1) return null;
    return (plugin: rest.substring(0, at), own: rest.substring(at + 1));
  }

  static String plainName(String name) => name.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '').trim();

  static AddonCatalog addonCatalog(PluginEntry p, PluginCatalog c) => AddonCatalog(
    type: c.kind,
    id: '${p.id}/${c.id}',
    name: '${plainName(p.name)} · ${c.name}',
    genres: c.genres,
    genreRequired: c.genreRequired,
    search: c.search,
    searchOnly: c.searchOnly,
    skip: true,
    adult: p.isAdult || isAdultMetadataText('${c.type} ${c.id} ${c.name} ${c.genres.join(' ')}'),
  );

  static final _size = <String, int>{};
  static final _next = <String, String>{};
  static final _paged = <String>{};
  static final _cursor = <String, ({int minSkip, String token, int nextPage})>{};

  @visibleForTesting
  static void debugReset() {
    _size.clear();
    _next.clear();
    _paged.clear();
    _cursor.clear();
  }

  static Future<PluginEntry?> _plugin(String repoUrl, String id) async {
    final info = await PluginRepos.local(repoUrl) ?? await PluginRepos.install(repoUrl);
    return info.plugins.where((p) => p.id == id).firstOrNull;
  }

  static Future<Map<String, Object?>> page(Addon a, AddonCatalog c, {String? genre, String? search, int skip = 0}) async {
    final at = c.id.indexOf('/');
    if (at <= 0) return const {'metas': []};
    final p = await _plugin(a.manifestUrl, c.id.substring(0, at));
    final pc = p?.catalogs.where((x) => x.id == c.id.substring(at + 1)).firstOrNull;
    if (p == null || pc == null) return const {'metas': []};
    final key = '${a.manifestUrl}|${c.id}|${genre ?? ''}|${search ?? ''}';
    if (skip <= 0) {
      _paged.remove(key);
      _cursor.remove(key);
    }
    final Object? r;
    var reqPage = 1;
    if (p.vega) {
      final size = _size[key];
      reqPage = skip <= 0 ? 1 : 1 + (size == null || size == 0 ? 1 : (skip / size).round());
      r = await PluginRepos.ask(a.manifestUrl, p.id, '__vegaCatalog', {'filter': pc.filter ?? '', 'page': reqPage, 'search': ?search, 'genre': ?genre, 'type': pc.kind});
    } else {
      String? token;
      if (skip > 0 && _paged.contains(key)) {
        final fb = _cursor[key];
        token = _next['$key|$skip'] ?? (fb != null && skip >= fb.minSkip ? fb.token : null);
        reqPage = fb?.nextPage ?? 2;
        if (token == null) return const {'metas': []};
      }
      r = await PluginRepos.ask(a.manifestUrl, p.id, '__scraperCatalog', {
        'catalogId': pc.id,
        'type': pc.type,
        'page': reqPage,
        'skip': skip,
        'pageToken': ?token,
        'search': ?search,
        'genre': ?genre,
      });
    }
    final metas = r is Map && r['metas'] is List ? r['metas'] as List : const [];
    final out = [for (final m in metas.take(200)) if (m is Map && m['id'] != null) _own(a.manifestUrl, p.id, m, pc.kind)];
    if (p.vega && skip <= 0) _size[key] = out.length;
    if (r is Map && r['next'] is String && out.isNotEmpty) {
      final nextToken = r['next'] as String;
      final parsedNext = int.tryParse(nextToken);
      _paged.add(key);
      _next['$key|${skip + out.length}'] = nextToken;
      _cursor[key] = (
        minSkip: skip + 1,
        token: nextToken,
        nextPage: parsedNext != null && parsedNext > 1 ? parsedNext : reqPage + 1,
      );
    } else if (skip > 0) {
      _cursor.remove(key);
    }
    return {'metas': out};
  }

  static Future<Map<String, Object?>> meta(Addon a, String type, String id) async {
    final own = unwrap(a.manifestUrl, id);
    if (own == null) return const {'meta': null};
    final p = await _plugin(a.manifestUrl, own.plugin);
    if (p == null || !p.details) return const {'meta': null};
    final r = p.vega
        ? await PluginRepos.ask(a.manifestUrl, p.id, '__vegaMeta', {'link': own.own})
        : await PluginRepos.ask(a.manifestUrl, p.id, '__scraperMeta', {'id': own.own, 'type': type == 'series' ? 'tv' : type});
    final m = r is Map ? r['meta'] : null;
    if (m is! Map || m.isEmpty) return const {'meta': null};
    return {
      'meta': {..._own(a.manifestUrl, p.id, m, type), 'id': id},
    };
  }

  static Map<String, Object?> _own(String repoUrl, String plugin, Map raw, String kind) {
    final m = <String, Object?>{for (final e in raw.entries) '${e.key}': e.value};
    final ownId = '${raw['id']}';
    m['id'] = wrap(repoUrl, plugin, ownId);
    final t = '${raw['type'] ?? kind}';
    m['type'] = t == 'tv' || t == 'show' ? 'series' : t;
    if (m['name'] == null && raw['title'] != null) m['name'] = raw['title'];
    if (m['background'] is! String && m['poster'] is String) m['background'] = m['poster'];
    if (raw['videos'] is List) {
      m['videos'] = [
        for (final v in raw['videos'] as List)
          if (v is Map) {for (final e in v.entries) '${e.key}': e.value, 'id': wrap(repoUrl, plugin, '${v['id'] ?? '$ownId:${v['season']}:${v['episode']}'}')},
      ];
    }
    return m;
  }
}
