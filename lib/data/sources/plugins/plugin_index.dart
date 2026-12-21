
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../server_config.dart' show accountServer;
import '../../net.dart';

@immutable
class PluginListing {
  const PluginListing({
    required this.url,
    required this.name,
    this.kind = 'scrapers',
    this.author = '',
    this.description = '',
    this.plugins = 0,
    this.names = const [],
    this.languages = const [],
    this.types = const ['movie', 'tv'],
    this.updated,
    this.stars = 0,
    this.icon,
    this.featured = false,
    this.adult = false,
  });

  final String url;
  final String name;

  final String kind;
  final String author;
  final String description;

  final int plugins;
  final List<String> names;

  final List<String> languages;
  final List<String> types;

  final DateTime? updated;
  final int stars;
  final String? icon;

  final bool featured;

  final bool adult;

  static PluginListing? fromJson(Object? j) {
    if (j is! Map || j['url'] is! String || '${j['url']}'.isEmpty) return null;
    List<String> strings(Object? v) => [for (final x in v is List ? v : const []) '$x'];
    final icon = '${j['icon'] ?? ''}';
    return PluginListing(
      url: j['url'] as String,
      name: '${j['name'] ?? ''}'.trim().isEmpty ? Uri.parse(j['url'] as String).pathSegments.elementAtOrNull(1) ?? 'Plugins' : '${j['name']}'.trim(),
      kind: '${j['kind'] ?? 'scrapers'}',
      author: '${j['author'] ?? ''}',
      description: '${j['description'] ?? ''}',
      plugins: (j['plugins'] as num?)?.toInt() ?? 0,
      names: strings(j['names']),
      languages: strings(j['languages']),
      types: strings(j['types']).isEmpty ? const ['movie', 'tv'] : strings(j['types']),
      updated: DateTime.tryParse('${j['updated'] ?? ''}'),
      stars: (j['stars'] as num?)?.toInt() ?? 0,
      icon: icon.startsWith('https://') ? icon : null,
      featured: j['featured'] == true,
      adult: j['adult'] == true,
    );
  }

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        author.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        names.any((n) => n.toLowerCase().contains(q));
  }
}

@immutable
class PluginIndexData {
  const PluginIndexData(this.built, this.repos);
  final DateTime? built;
  final List<PluginListing> repos;

  static PluginIndexData parse(String text) {
    final j = json.decode(text);
    if (j is! Map || j['repos'] is! List) throw const FormatException('not a plugin index');
    return PluginIndexData(DateTime.tryParse('${j['updated'] ?? ''}'), [for (final r in j['repos'] as List) ?PluginListing.fromJson(r)]);
  }
}

abstract final class PluginIndex {
  @visibleForTesting
  static String? debugUrl;

  @visibleForTesting
  static Directory? debugDir;

  static String get _url => debugUrl ?? '$accountServer/plugins/index.json';

  static PluginIndexData? _memory;
  static DateTime? _fetched;
  static Future<PluginIndexData>? _loading;

  @visibleForTesting
  static void debugReset() {
    _memory = null;
    _fetched = null;
    _loading = null;
  }

  static Future<File> _file() async {
    final dir = debugDir ?? await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}plugin_index.json');
  }

  static Future<PluginIndexData> load({bool fresh = false}) {
    final m = _memory, at = _fetched;
    if (!fresh && m != null && at != null && DateTime.now().difference(at) < const Duration(hours: 6)) return Future.value(m);
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<PluginIndexData?> kept() async {
    if (_memory case final m?) return m;
    try {
      final f = await _file();
      if (f.existsSync()) return _memory = PluginIndexData.parse(await f.readAsString());
    } catch (_) {}
    return null;
  }

  static Future<PluginIndexData> _load() async {
    try {
      if (_url.startsWith('/')) throw StateError('no server');
      final r = await netClient.get(Uri.parse(_url), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
      final text = utf8.decode(r.bodyBytes);
      final data = PluginIndexData.parse(text);
      _memory = data;
      _fetched = DateTime.now();
      try {
        await (await _file()).writeAsString(text);
      } catch (_) {}
      return data;
    } catch (_) {
      final copy = await kept();
      if (copy != null) return copy;
      throw "Couldn't load the plugin list. Check your connection and try again.";
    }
  }
}
