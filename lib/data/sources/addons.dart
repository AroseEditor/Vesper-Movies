import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../anime/anilist.dart';
import '../app_settings.dart';
import 'badges.dart';
import 'debrid/utils/parse_torrent_title.dart';
import 'film_sources/common.dart' show getTmdbMetadata, fetchText, HttpError;
import 'knaben.dart';
import '../usenet/usenet_engine.dart' show UsenetEngine;
import '../usenet/usenet_play.dart' show UsenetFallback;
import '../usenet/usenet_release.dart' show UsenetReleases;
import '../usenet/usenet_search.dart' show UsenetSearch;
import '../usenet/usenet_sources.dart' show UsenetSourcesStore;
import 'plugins/js_plugins.dart';
import 'plugins/plugin_catalogs.dart';
import '../net.dart';
import 'sources.dart' show StreamSource;
import '../playback/decode_check.dart';
import '../playback/stream_proxy.dart';
import '../subtitles/subtitles.dart' show SubtitleTrack, subtitleTrack;
import '../catalog/meta_addons.dart';
import '../catalog/tmdb.dart';
import 'torrents.dart';

const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';

@immutable
class AddonCatalog {
  const AddonCatalog({
    required this.type,
    required this.id,
    required this.name,
    this.genres = const [],
    this.genreRequired = false,
    this.search = false,
    this.searchOnly = false,
    this.skip = false,
    this.otherRequired = false,
    this.adult = false,
  });

  final String type;
  final String id;
  final String name;

  final List<String> genres;

  final bool genreRequired;

  final bool search;
  final bool searchOnly;

  final bool skip;

  final bool otherRequired;

  final bool adult;

  bool get isAdult => adult || Addons.isAdultRepo('$type $id $name ${genres.join(' ')}');

  bool get board => !genreRequired && !searchOnly && !otherRequired;

  bool get browsable => !searchOnly && !otherRequired && (!genreRequired || genres.isNotEmpty);

  static AddonCatalog? fromManifest(Object? j) {
    if (j is! Map || j['type'] == null || j['id'] == null) return null;
    List<String> strings(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];
    final extra = [for (final e in (j['extra'] is List ? j['extra'] as List : const [])) if (e is Map && e['name'] != null) e];
    final supported = {...strings(j['extraSupported']), for (final e in extra) '${e['name']}'};
    final required = {...strings(j['extraRequired']), for (final e in extra) if (e['isRequired'] == true) '${e['name']}'};
    final genre = extra.where((e) => e['name'] == 'genre').firstOrNull;
    final genres = genre != null && genre['options'] is List ? strings(genre['options']) : strings(j['genres']);
    final name = '${j['name'] ?? ''}'.trim();
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    return AddonCatalog(
      type: '${j['type']}',
      id: '${j['id']}',
      name: name.isEmpty ? '${j['id']}' : name,
      genres: genres,
      genreRequired: required.contains('genre'),
      search: supported.contains('search'),
      searchOnly: required.contains('search'),
      skip: supported.contains('skip'),
      otherRequired: required.any((n) => n != 'genre' && n != 'search' && n != 'skip'),
      adult: j['adult'] == true || j['nsfw'] == true || hints['adult'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    't': type,
    'i': id,
    'n': name,
    if (genres.isNotEmpty) 'g': genres,
    if (genreRequired) 'gr': true,
    if (search) 's': true,
    if (searchOnly) 'so': true,
    if (skip) 'k': true,
    if (otherRequired) 'x': true,
    if (adult) 'ad': true,
  };

  static AddonCatalog? fromJson(Object? j) {
    if (j is! Map || j['t'] is! String || j['i'] is! String) return null;
    return AddonCatalog(
      type: j['t'] as String,
      id: j['i'] as String,
      name: '${j['n'] ?? j['i']}',
      genres: [for (final g in (j['g'] is List ? j['g'] as List : const [])) '$g'],
      genreRequired: j['gr'] == true,
      search: j['s'] == true,
      searchOnly: j['so'] == true,
      skip: j['k'] == true,
      otherRequired: j['x'] == true,
      adult: j['ad'] == true,
    );
  }
}

@immutable
class Addon {
  const Addon({
    required this.manifestUrl,
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.logo,
    this.streams = false,
    this.subtitles = false,
    this.configurable = false,
    this.streamTypes = const [],
    this.streamPrefixes = const [],
    this.subtitleTypes = const [],
    this.subtitlePrefixes = const [],
    this.enabled = true,
    this.catalogs = const [],
    this.meta = false,
    this.metaTypes = const [],
    this.metaPrefixes = const [],
    this.catalogsRead = true,
    this.addonCatalogs = const [],
    this.needsSetup = false,
    this.plugins = false,
    this.browse,
    this.comicsOff = const [],
    this.novelsOff = const [],
    this.catalogsOff = const [],
    this.adult = false,
  });

  final String manifestUrl;
  final String id;
  final String name;
  final String version;
  final String description;
  final String? logo;
  final bool streams;
  final bool subtitles;
  final bool configurable;
  final List<String> streamTypes;
  final List<String> streamPrefixes;
  final List<String> subtitleTypes;
  final List<String> subtitlePrefixes;
  final bool enabled;

  final List<AddonCatalog> catalogs;

  final bool meta;
  final List<String> metaTypes;
  final List<String> metaPrefixes;

  final bool catalogsRead;

  final List<AddonCatalog> addonCatalogs;

  final bool needsSetup;

  final bool plugins;

  final List<String>? browse;

  final List<String> comicsOff;

  final List<String> novelsOff;

  final List<String> catalogsOff;

  final bool adult;

  bool get isAdult =>
      adult ||
      Addons.isAdultRepo('$name $description $manifestUrl ${streamTypes.join(' ')}');

  static String catalogKey(AddonCatalog c) => '${c.type}/${c.id}';

  bool catalogOn(AddonCatalog c) => !catalogsOff.contains(catalogKey(c));

  bool get metadata => catalogs.isNotEmpty || meta;

  bool metaFor(String type, String id) =>
      meta && (metaTypes.isEmpty || metaTypes.contains(type)) && (metaPrefixes.isEmpty || metaPrefixes.any(id.startsWith));

  String get base => manifestUrl.replaceFirst(RegExp(r'/manifest\.json$'), '');
  String? get configureUrl => configurable && !plugins ? '$base/configure' : null;

  List<({String label, bool adult})> get categoryTags {
    final hay = '$name $description'.toLowerCase();
    bool hasWord(List<String> keys) => keys.any(hay.contains);
    final catTypes = {for (final c in catalogs) c.type.toLowerCase()};
    final out = <({String label, bool adult})>[];
    final is18Plus = isAdult || catalogs.any((c) => c.isAdult);
    if (is18Plus) out.add((label: '18+', adult: true));

    final isShorts =
        streamTypes.contains('shorts') || catTypes.contains('shorts') || catTypes.contains('short') || hasWord(const ['short drama', 'shorts']);
    if (isShorts) out.add((label: 'Shorts', adult: false));

    final isAnime =
        streamTypes.contains('anime') ||
        catTypes.contains('anime') ||
        (streams && (hasWord(const ['anime', 'donghua']) || RegExp(r'\bhentai\b').hasMatch(hay)));
    if (isAnime) out.add((label: 'Anime', adult: false));

    final isAsianDrama = hasWord(const ['asian drama', 'kdrama', 'k-drama', 'cdrama', 'c-drama']);
    if (isAsianDrama) out.add((label: 'Asian Drama', adult: false));

    final isManga = catTypes.contains('manga') || catTypes.contains('comic') || hasWord(const ['comic', 'manga', 'manhwa', 'manhua']);
    if (isManga) out.add((label: 'Manga', adult: false));

    final isNovels = hasWord(const ['novel', 'light novel', 'webnovel']);
    if (isNovels) out.add((label: 'Novels', adult: false));

    final broadNeeded = streamTypes.contains('movie') || streamTypes.contains('series') || (!isShorts && !isAnime && !isAsianDrama);
    if (broadNeeded) {
      if (streamTypes.contains('movie') || catTypes.contains('movie') || metaTypes.contains('movie')) {
        out.add((label: 'Movies', adult: false));
      }
      if (streamTypes.contains('series') || catTypes.contains('series') || metaTypes.contains('series')) {
        out.add((label: 'Series', adult: false));
      }
    }
    return out;
  }

  bool get builtIn => manifestUrl.startsWith('builtin:');

  static const knaben = Addon(
    manifestUrl: 'builtin:knaben',
    id: 'vyse.knaben',
    name: 'Knaben',
    description: 'Built in. Finds torrents for films and shows on Knaben, a torrent search engine. They play with P2P streaming or your debrid service.',
    streams: true,
    streamTypes: ['movie', 'series'],
  );

  static const tmdb = Addon(
    manifestUrl: 'builtin:tmdb',
    id: 'vyse.tmdb',
    name: 'TMDB',
    description: 'Built in. Home, Discover, details and search from The Movie Database. Turn it off to browse only your metadata addons.',
    meta: true,
    metaTypes: ['movie', 'series'],
  );

  static const usenet = Addon(
    manifestUrl: 'builtin:usenet',
    id: 'vyse.usenet',
    name: 'Usenet',
    description: 'Built in. Searches your own Newznab indexers and plays what they find from your own Usenet providers, straight from this device. Set it up in Settings > Sources > Usenet.',
    streams: true,
    streamTypes: ['movie', 'series'],
  );

  static const builtIns = [tmdb, knaben, usenet];

  Addon copyWith({bool? enabled, List<String>? catalogsOff}) => Addon(
    manifestUrl: manifestUrl,
    id: id,
    name: name,
    version: version,
    description: description,
    logo: logo,
    streams: streams,
    subtitles: subtitles,
    configurable: configurable,
    streamTypes: streamTypes,
    streamPrefixes: streamPrefixes,
    subtitleTypes: subtitleTypes,
    subtitlePrefixes: subtitlePrefixes,
    enabled: enabled ?? this.enabled,
    catalogs: catalogs,
    meta: meta,
    metaTypes: metaTypes,
    metaPrefixes: metaPrefixes,
    catalogsRead: catalogsRead,
    addonCatalogs: addonCatalogs,
    needsSetup: needsSetup,
    plugins: plugins,
    browse: browse,
    catalogsOff: catalogsOff ?? this.catalogsOff,
    comicsOff: comicsOff,
    novelsOff: novelsOff,
    adult: adult,
  );

  factory Addon.ofPlugins(
    PluginRepoInfo r, {
    List<String>? browse,
    List<String> comicsOff = const [],
    List<String> novelsOff = const [],
  }) {
    final on = browse ?? [for (final p in r.plugins) if (!p.vega && !p.comic && !p.novel && p.catalogs.isNotEmpty) p.id];
    final videoPlugins = [for (final p in r.plugins) if (!p.comic && !p.novel) p];
    final hasVideo = videoPlugins.isNotEmpty;
    final derivedTypes = <String>{};
    final allAnimePlugins =
        hasVideo &&
        videoPlugins.every((p) {
          if (p.isShorts) return false;
          final low = '${p.id} ${p.name} ${r.name} ${r.url}'.toLowerCase();
          return p.types.contains('anime') ||
              p.catalogs.any((c) => c.type.toLowerCase() == 'anime') ||
              Addons.isAnimeIdentifier(low);
        });
    if (allAnimePlugins) {
      derivedTypes.add('anime');
    } else {
      for (final p in videoPlugins) {
        if (p.isShorts) derivedTypes.add('shorts');
        if (!p.isShortsOnly) {
          for (final t in p.types) {
            if (t == 'movie') derivedTypes.add('movie');
            if (t == 'tv' || t == 'series') derivedTypes.add('series');
            if (t == 'anime') derivedTypes.add('anime');
          }
          for (final c in p.catalogs) {
            if (c.type == 'movie') derivedTypes.add('movie');
            if (c.type == 'series') derivedTypes.add('series');
            if (c.type == 'anime') derivedTypes.add('anime');
          }
        }
      }
    }
    return Addon(
      manifestUrl: r.url,
      id: 'plugins.${PluginRepos.repoKey(r.url)}',
      name: r.name,
      description: pluginsAbout(r.plugins),
      streams: hasVideo,
      streamTypes: !hasVideo
          ? const []
          : (derivedTypes.isEmpty ? const ['movie', 'series'] : derivedTypes.toList()),
      plugins: true,
      catalogs: [
        for (final p in r.plugins)
          if (on.contains(p.id) && !p.comic && !p.novel)
            for (final c in p.catalogs) PluginCatalogs.addonCatalog(p, c),
      ],
      meta: r.plugins.any((p) => p.catalogs.isNotEmpty && !p.comic && !p.novel),
      metaPrefixes: hasVideo ? [PluginCatalogs.prefix(r.url)] : const [],
      browse: on,
      comicsOff: comicsOff,
      novelsOff: novelsOff,
      adult: Addons.isAdultRepo('${r.name} ${r.url}') ||
          (videoPlugins.isNotEmpty && videoPlugins.every((p) => p.isAdult)),
    );
  }

  static String pluginsAbout(List<PluginEntry> l) {
    final names = l.map((p) => p.name).toList();
    final shown = names.take(3).join(', ');
    return '${l.length} plugin${l.length == 1 ? '' : 's'}: $shown${names.length > 3 ? ' and ${names.length - 3} more' : ''}';
  }

  factory Addon.fromManifest(String url, Map<String, dynamic> j) {
    final resources = (j['resources'] as List?) ?? const [];
    List<String> strings(Object? v) => [for (final x in (v as List?) ?? const []) '$x'];
    final rootTypes = strings(j['types']);
    final rootPrefixes = strings(j['idPrefixes']);
    Map<dynamic, dynamic>? res(String n) => resources.whereType<Map>().where((r) => r['name'] == n).firstOrNull;
    bool has(String n) => resources.any((r) => r == n) || res(n) != null;
    List<String> types(String n) => res(n)?['types'] != null ? strings(res(n)!['types']) : rootTypes;
    List<String> prefixes(String n) => res(n)?['idPrefixes'] != null ? strings(res(n)!['idPrefixes']) : rootPrefixes;
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    final logo = '${j['logo'] ?? ''}';
    return Addon(
      manifestUrl: url,
      id: '${j['id'] ?? url}',
      name: '${j['name'] ?? 'Addon'}'.trim(),
      version: '${j['version'] ?? ''}',
      description: '${j['description'] ?? ''}'.trim(),
      logo: logo.startsWith('http') ? logo : null,
      streams: has('stream'),
      subtitles: has('subtitles'),
      configurable: hints['configurable'] == true,
      streamTypes: types('stream'),
      streamPrefixes: prefixes('stream'),
      subtitleTypes: types('subtitles'),
      subtitlePrefixes: prefixes('subtitles'),
      catalogs: [for (final c in (j['catalogs'] is List ? j['catalogs'] as List : const [])) ?AddonCatalog.fromManifest(c)],
      meta: has('meta'),
      metaTypes: types('meta'),
      metaPrefixes: prefixes('meta'),
      addonCatalogs: [for (final c in (j['addonCatalogs'] is List ? j['addonCatalogs'] as List : const [])) ?AddonCatalog.fromManifest(c)],
      needsSetup: hints['configurationRequired'] == true,
      adult: hints['adult'] == true || j['adult'] == true || rootTypes.any(Addons.isAdultRepo),
    );
  }

  Map<String, dynamic> toJson() => {
    'url': manifestUrl,
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'logo': ?logo,
    'streams': streams,
    'subtitles': subtitles,
    'configurable': configurable,
    'st': streamTypes,
    'sp': streamPrefixes,
    'ut': subtitleTypes,
    'up': subtitlePrefixes,
    'on': enabled,
    'cat': [for (final c in catalogs) c.toJson()],
    if (meta) 'meta': true,
    if (metaTypes.isNotEmpty) 'mt': metaTypes,
    if (metaPrefixes.isNotEmpty) 'mp': metaPrefixes,
    if (addonCatalogs.isNotEmpty) 'ac': [for (final c in addonCatalogs) c.toJson()],
    if (plugins) 'pl': true,
    'pb': ?browse,
    if (comicsOff.isNotEmpty) 'co': comicsOff,
    if (novelsOff.isNotEmpty) 'no': novelsOff,
    if (catalogsOff.isNotEmpty) 'cf': catalogsOff,
    if (adult) 'ad': true,
  };

  static Addon? fromJson(Map<String, dynamic> j) {
    try {
      List<String> l(String k) => [for (final x in (j[k] as List?) ?? const []) '$x'];
      return Addon(
        manifestUrl: j['url'] as String,
        id: j['id'] as String,
        name: j['name'] as String,
        version: j['version'] as String? ?? '',
        description: j['description'] as String? ?? '',
        logo: j['logo'] as String?,
        streams: j['streams'] == true,
        subtitles: j['subtitles'] == true,
        configurable: j['configurable'] == true,
        streamTypes: l('st'),
        streamPrefixes: l('sp'),
        subtitleTypes: l('ut'),
        subtitlePrefixes: l('up'),
        enabled: j['on'] != false,
        catalogs: [for (final c in (j['cat'] is List ? j['cat'] as List : const [])) ?AddonCatalog.fromJson(c)],
        meta: j['meta'] == true,
        metaTypes: l('mt'),
        metaPrefixes: l('mp'),
        catalogsRead: j.containsKey('cat'),
        addonCatalogs: [for (final c in (j['ac'] is List ? j['ac'] as List : const [])) ?AddonCatalog.fromJson(c)],
        plugins: j['pl'] == true,
        browse: j['pb'] is List ? [for (final x in j['pb'] as List) '$x'] : null,
        comicsOff: l('co'),
        novelsOff: l('no'),
        catalogsOff: l('cf'),
        adult: j['ad'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

@immutable
class AddonVideoRef {
  const AddonVideoRef({required this.season, required this.episode, required this.id, this.imdbSeason, this.imdbEpisode, this.inline = const []});
  final int season;
  final int episode;
  final String id;
  final int? imdbSeason;
  final int? imdbEpisode;

  final List<Map<String, dynamic>> inline;
}

@immutable
class AddonTarget {
  const AddonTarget({
    required this.type,
    this.imdb,
    this.tmdb,
    this.kitsu,
    this.season,
    this.episode,
    this.anime = false,
    this.title,
    this.year,
    this.raw,
    this.video,
    this.imdbSeason,
    this.imdbEpisode,
    this.videos = const [],
    this.inline = const [],
    this.inlineFrom,
  });
  final String type;
  final String? imdb;
  final int? tmdb;
  final int? kitsu;
  final int? season;
  final int? episode;
  final bool anime;

  final String? title;
  final int? year;

  final String? raw;
  final String? video;

  final int? imdbSeason;
  final int? imdbEpisode;

  final List<AddonVideoRef> videos;

  final List<Map<String, dynamic>> inline;
  final Addon? inlineFrom;

  AddonTarget withEpisode(int? season, int? episode) {
    if (raw != null) {
      final v = videos.where((v) => v.season == season && v.episode == episode).firstOrNull;
      return AddonTarget(
        type: type,
        imdb: imdb,
        tmdb: tmdb,
        season: season,
        episode: episode,
        title: title,
        year: year,
        raw: raw,
        video: v?.id,
        imdbSeason: v?.imdbSeason,
        imdbEpisode: v?.imdbEpisode,
        videos: videos,
        inline: v?.inline ?? const [],
        inlineFrom: inlineFrom,
      );
    }
    return AddonTarget(type: type, imdb: imdb, tmdb: tmdb, kitsu: kitsu, season: season, episode: episode, anime: anime, title: title, year: year);
  }

  String? idFor(List<String> prefixes) {
    bool takes(String id) => prefixes.isEmpty ? id.startsWith('tt') : prefixes.any(id.startsWith);
    if (raw != null) {
      final episodeOf = video != null || (season != null && episode != null);
      final own = video ?? (episodeOf ? '$raw:$season:$episode' : raw!);
      if (takes(own)) return own;
      final s = imdbSeason, e = imdbEpisode;
      final known = !episodeOf || type == 'movie' || (s != null && e != null);
      for (final id in [
        if (imdb != null && known) episodeOf && type != 'movie' ? '$imdb:$s:$e' : imdb!,
        if (tmdb != null && known) episodeOf && type != 'movie' ? 'tmdb:$tmdb:$s:$e' : 'tmdb:$tmdb',
      ]) {
        if (takes(id)) return id;
      }
      return null;
    }
    final series = isSeriesType;
    final tt = imdb == null ? null : (anime ? (series ? null : imdb) : (series ? '$imdb:$season:$episode' : imdb));
    final kt = kitsu == null ? null : (series ? 'kitsu:$kitsu:$episode' : 'kitsu:$kitsu');
    final tm = tmdb == null || anime ? null : (series ? 'tmdb:$tmdb:$season:$episode' : 'tmdb:$tmdb');
    for (final id in anime ? [kt, tt] : [tt, tm]) {
      if (id == null) continue;
      if (prefixes.isEmpty ? id.startsWith('tt') : prefixes.any(id.startsWith)) return id;
    }
    return null;
  }

  bool get isSeriesType => type == 'series' || type == 'shorts' || type == 'short';

  static bool typeMatches(String mediaType, {required bool anime, required List<String> streamTypes}) {
    if (streamTypes.isEmpty) return true;
    final t = mediaType.toLowerCase();
    if (t == 'shorts' || t == 'short') {
      return streamTypes.contains('shorts') || streamTypes.contains('short');
    }
    return streamTypes.contains(t) || (anime && streamTypes.contains('anime'));
  }

  bool typeOk(List<String> types) => typeMatches(type, anime: anime, streamTypes: types);

  static final _ptt = ParseTorrentTitle();
  static String _plainTitle(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  static final _explicitSeRe = RegExp(r'\bS(\d{1,2})[\s._-]*E(\d{1,3})\b|\b(\d{1,2})x(\d{1,3})\b', caseSensitive: false);
  static final _packWordRe = RegExp(r'\b(complete|season[\s._-]?\d+|s\d{1,2}\b(?!e\d)|e\d{1,3}[\s._-]*[-–][\s._-]*e?\d{1,3})\b', caseSensitive: false);

  bool matchesStream(AddonStream s) {
    final firstDesc = s.description.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => s.text);
    final probe = (s.filename?.trim().isNotEmpty == true ? s.filename! : firstDesc).trim();
    if (probe.isEmpty) return true;

    final wantSeason = imdbSeason ?? season;
    final wantEpisode = imdbEpisode ?? episode;
    if (isSeriesType && wantSeason != null && wantEpisode != null && !anime) {
      final matches = _explicitSeRe.allMatches(probe).toList();
      if (matches.isNotEmpty) {
        final ok = matches.any((m) {
          final ms = int.tryParse(m.group(1) ?? m.group(3) ?? '');
          final me = int.tryParse(m.group(2) ?? m.group(4) ?? '');
          return ms == wantSeason && me == wantEpisode;
        });
        if (!ok) return false;
      }
    }

    if (!s.torrent && !s.usenet && (s.filename == null || s.filename!.trim().isEmpty)) {
      return true;
    }

    try {
      final p = _ptt.parse(probe);
      final wantTitle = title == null ? '' : _plainTitle(title!);
      final gotTitle = _plainTitle('${p['title'] ?? ''}');
      if (wantTitle.isNotEmpty && gotTitle.isNotEmpty) {
        final minLen = wantTitle.length < gotTitle.length ? wantTitle.length : gotTitle.length;
        final close = minLen >= 4 ? (gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle)) : gotTitle == wantTitle;
        if (!close) return false;
      }

      if (type == 'movie' && year != null) {
        final pYear = p['year'] as int?;
        if (pYear != null && (pYear - year!).abs() > 1) return false;
      }

      if (isSeriesType && !anime && (wantSeason != null || wantEpisode != null)) {
        final pSeason = p['season'] as int?;
        final pEpisode = p['episode'] as int?;
        final range = p['episodeRange'] as List<int>?;
        if (wantSeason != null && pSeason != null && pSeason != wantSeason) return false;
        final inRange = wantEpisode != null && range != null && wantEpisode >= range[0] && wantEpisode <= range[1];
        final isPack = pEpisode == null && _packWordRe.hasMatch(probe);
        if (wantEpisode != null && pEpisode != null && pEpisode != wantEpisode && !inRange && !isPack) {
          return false;
        }
      }
    } catch (_) {}
    return true;
  }
}

class AddonStream {
  AddonStream({
    required this.addon,
    required this.url,
    required this.text,
    this.name = '',
    this.description = '',
    this.filename,
    this.bingeGroup,
    this.headers = const {},
    this.sizeBytes,
    this.infoHash,
    this.fileIdx,
    this.trackers = const [],
    this.external,
    this.subtitles = const [],
    this.qualities = const [],
    this.hls,
    this.plugin,
    this.nzbUrl,
    this.usenetServers = const [],
    this.fileMustInclude,
    this.usenetRelease,
    this.thumbsVtt,
  });
  final Addon addon;
  final String? thumbsVtt;

  final String? nzbUrl;
  bool get usenet => nzbUrl != null;

  final List<String> usenetServers;

  final String? fileMustInclude;

  final Object? usenetRelease;

  final bool? hls;
  final String url;

  final PluginRef? plugin;

  bool get findHere => plugin != null && url.isEmpty;

  String get partyKey => plugin?.key ?? (torrent ? '$infoHash:$fileIdx' : (usenet ? '$nzbUrl#${fileIdx ?? ''}' : url));

  bool sameAs(AddonStream o) => torrent
      ? o.torrent && infoHash == o.infoHash && fileIdx == o.fileIdx
      : usenet
      ? o.usenet && nzbUrl == o.nzbUrl && fileIdx == o.fileIdx && fileMustInclude == o.fileMustInclude
      : !o.torrent && !o.usenet && url == o.url;

  final String? external;

  final List<SubtitleTrack> subtitles;

  final List<({String label, String url})> qualities;
  final String? infoHash;
  final int? fileIdx;
  final List<String> trackers;
  bool get torrent => infoHash != null;
  final String text;
  final String name;
  final String description;
  final String? filename;
  final String? bingeGroup;
  final Map<String, String> headers;
  final int? sizeBytes;

  static AddonStream? parse(Addon addon, Map<String, dynamic> j) {
    final url = '${j['url'] ?? ''}';
    final hash = '${j['infoHash'] ?? ''}';
    final isTorrent = !url.startsWith('http') && RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(hash);
    final nzb = '${j['nzbUrl'] ?? ''}'.trim();
    final isNzb = !url.startsWith('http') && !isTorrent && (nzb.startsWith('https://') || nzb.startsWith('http://')) && UsenetEngine.supported;
    final yt = '${j['ytId'] ?? ''}'.trim(), page = '${j['externalUrl'] ?? ''}'.trim();
    final external = url.startsWith('http') || isTorrent || isNzb
        ? null
        : (yt.isNotEmpty ? 'https://www.youtube.com/watch?v=${Uri.encodeComponent(yt)}' : (page.startsWith('http') || page.startsWith('stremio:') ? page : null));
    if (!url.startsWith('http') && !(isTorrent && Torrents.supported) && !isNzb && external == null) return null;
    final hints = j['behaviorHints'] is Map ? j['behaviorHints'] as Map : const {};
    final proxy = hints['proxyHeaders'] is Map ? hints['proxyHeaders'] as Map : const {};
    final request = proxy['request'] is Map ? proxy['request'] as Map : const {};
    final text = [j['name'], j['description'] ?? j['title']].whereType<String>().join('\n').trim();
    return AddonStream(
      addon: addon,
      url: url,
      text: text,
      name: '${j['name'] ?? ''}'.trim(),
      description: '${j['description'] ?? j['title'] ?? ''}'.trim(),
      filename: hints['filename'] as String?,
      bingeGroup: hints['bingeGroup'] as String?,
      headers: {for (final e in request.entries) '${e.key}': '${e.value}'},
      sizeBytes: (hints['videoSize'] as num?)?.toInt(),
      infoHash: isTorrent ? hash.toLowerCase() : null,
      fileIdx: isTorrent || isNzb ? (j['fileIdx'] as num?)?.toInt() : null,
      nzbUrl: isNzb ? nzb : null,
      usenetServers: [
        if (isNzb)
          for (final s in (j['servers'] is List ? j['servers'] as List : const []))
            if ('$s'.startsWith('nntp://') || '$s'.startsWith('nntps://')) '$s',
      ],
      fileMustInclude: isNzb && '${j['fileMustInclude'] ?? ''}'.trim().isNotEmpty ? '${j['fileMustInclude']}'.trim() : null,
      trackers: [
        if (isTorrent)
          for (final s in (j['sources'] as List?) ?? const [])
            if ('$s'.startsWith('tracker:')) '$s'.substring(8),
      ],
      external: external,
      subtitles: [
        for (final (i, s) in (j['subtitles'] is List ? j['subtitles'] as List : const []).whereType<Map>().indexed)
          if ('${s['url'] ?? ''}'.startsWith('http'))
            subtitleTrack(
              'stream-${addon.id}-${hash.isEmpty ? url.hashCode : hash}-$i',
              addon.name,
              '${s['lang'] ?? 'eng'}',
              '${s['url']}',
              format: RegExp(r'\.(vtt|ass|ssa)(\?|$)').firstMatch('${s['url']}')?.group(1) ?? 'srt',
            ),
      ],
    );
  }

  bool get playable => external == null;

  bool get notice {
    final e = external;
    if (e == null || !e.startsWith('stremio:')) return false;
    final u = Uri.tryParse(e);
    return u == null || (u.host.isEmpty && u.pathSegments.every((p) => p.isEmpty) && !u.hasQuery);
  }

  late final String _raw = '$text\n${filename ?? ''}';
  late final String _t = _raw.replaceAll(RegExp(r'[._]'), ' ');
  bool _has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(_t);

  late final String quality = _resolution ?? (_has(r'\b4k\b|\buhd\b')
      ? '4K'
      : _has(r'1440p|\b2k\b')
          ? '1440p'
          : _has(r'1080p|\bfhd\b|full ?hd')
              ? '1080p'
              : _has(r'720p|\bhd\b')
                  ? '720p'
                  : _has(r'480p|576p')
                      ? '480p'
                      : 'SD');

  late final String? _resolution = () {
    for (final said in [filename ?? '', text]) {
      final m = RegExp(r'(?:^|[^0-9a-z])(2160|1440|1080|720|576|480)p(?![0-9a-z])', caseSensitive: false).firstMatch(said.replaceAll(RegExp(r'[._]'), ' '));
      if (m != null) {
        return switch (m[1]) { '2160' => '4K', '1440' => '1440p', '1080' => '1080p', '720' => '720p', _ => '480p' };
      }
    }
    return null;
  }();
  int get qualityRank => const {'4K': 5, '1440p': 4, '1080p': 3, '720p': 2, '480p': 1}[quality] ?? 0;

  String get bucket => switch (quality) {
    '4K' => '4K',
    '1440p' || '1080p' => '1080p',
    '720p' => '720p',
    _ => 'SD',
  };

  late final String? source = _has(r'\bremux\b')
      ? 'Remux'
      : _has(r'blu-?ray|\bbd ?rip\b|\bbr ?rip\b|\bbdremux\b|\bbd\b|\bbd(?=\d{3,4}p)')
          ? 'BluRay'
          : _has(r'web-?dl|\bwebdl\b')
              ? 'WEB-DL'
              : _has(r'web-?rip')
                  ? 'WEBRip'
                  : _has(r'\bhdtv\b')
                      ? 'HDTV'
                      : _has(r'dvd-?rip|\bdvd\b')
                          ? 'DVD'
                          : _has(r'\bcam(?:rip)?\b|\bhd-?cam\b|\btelesync\b|\bhd-?ts\b|\bts\b|\btelecine\b|\bhd-?tc\b')
                              ? 'Cam'
                              : null;

  bool get isCam => source == 'Cam';

  late final String? codec = _has(r'\bav1\b')
      ? 'AV1'
      : _has(r'hevc|x ?265|h ?265')
          ? 'HEVC'
          : _has(r'\bavc\b|x ?264|h ?264')
              ? 'AVC'
              : null;
  late final bool tenBit = _has(r'10 ?bit');

  late final String? hdr = _has(r'dolby ?vision|\bdovi\b|\bdv\b')
      ? 'Dolby Vision'
      : _has(r'hdr ?10 ?\+|hdr10plus')
          ? 'HDR10+'
          : _has(r'hdr ?10')
              ? 'HDR10'
              : _has(r'\bhdr\b')
                  ? 'HDR'
                  : null;

  late final String? audio = [
    if (_has(r'atmos')) 'Atmos',
    if (_has(r'true ?hd'))
      'TrueHD'
    else if (_has(r'dts ?-?hd ?(ma)?|dts ?x\b'))
      'DTS-HD'
    else if (_has(r'\bdts(?=\d|\b)'))
      'DTS'
    else if (_has(r'\bddp|dd\+|e-?ac-?3|eac3'))
      'Dolby Digital+'
    else if (_has(r'\bdd(?=\d|\b)|\bac-?3\b|dolby digital'))
      'Dolby Digital'
    else if (_has(r'\bflac(?=\d|\b)'))
      'FLAC'
    else if (_has(r'\baac(?=\d|\b)'))
      'AAC'
    else if (_has(r'\bopus(?=\d|\b)'))
      'Opus',
  ].join(' ').trim().let((s) => s.isEmpty ? null : s);

  late final String? channels = RegExp(r'(?<!\d)(?<!\d\.)([2578])[ .]([01])(?![\d])').firstMatch(_raw)?.let((m) => '${m[1]}.${m[2]}');

  late final int channelRank = ((double.tryParse(channels ?? '') ?? 0) * 10).round();

  late final int audioRank = () {
    final a = audio ?? '';
    final base = a.contains('TrueHD')
        ? 6
        : a.contains('DTS-HD')
        ? 5
        : a.contains('Digital+')
        ? 4
        : a.contains('Dolby Digital')
        ? 3
        : a.contains('DTS') || a.contains('FLAC')
        ? 2
        : a.isEmpty || a == 'Atmos'
        ? 0
        : 1;
    return (a.contains('Atmos') ? 10 : 0) + base;
  }();

  int get sourceRank => const {'Remux': 6, 'BluRay': 5, 'WEB-DL': 4, 'WEBRip': 3, 'HDTV': 2, 'DVD': 1, 'Cam': -5}[source] ?? 0;

  late final int rank = !playable
      ? -1
      : (source == 'Cam' ? 0 : 10000000) + (cached || !torrent ? 1000000 : 0) + qualityRank * 100000 + channelRank * 1000 + audioRank * 10;

  List<String> get languages => <String>{
    for (final m in _flags.allMatches(text)) ?_flagLanguage(m[0]!),
    for (final b in Badges.languages(badges)) b.name,
    if (_has(r'\bmulti\b|dual ?audio')) 'Multi',
  }.toList();

  static final _flags = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);

  late final String _badgeText = '$_raw ${[for (final m in _flags.allMatches(text)) ?_flagLanguage(m[0]!)].join(' ')}';

  List<SourceBadge> get badges => Badges.of(_badgeText);

  late final int? seeders = RegExp(r'👤\s*(\d+)').firstMatch(text)?.let((m) => int.tryParse(m[1]!));

  late final bool cached = RegExp(r'\[(RD|AD|PM|TB|DL|ED|OC|PKP|EN)\+\]|⚡|\bcached\b|instant', caseSensitive: false).hasMatch(text);

  late final int? size = sizeBytes ??
      RegExp(r'(\d+(?:[.,]\d+)?)\s*(TB|GB|GiB|MB|MiB)\b', caseSensitive: false).firstMatch(text)?.let((m) {
        final n = double.tryParse(m[1]!.replaceAll(',', '.')) ?? 0;
        final u = m[2]!.toUpperCase();
        final mult = u.startsWith('T') ? 1e12 : (u.startsWith('G') ? 1e9 : 1e6);
        return (n * mult).round();
      });

  String? get sizeLabel {
    final s = size;
    if (s == null || s <= 0) return null;
    return s >= 1e9 ? '${(s / 1e9).toStringAsFixed(s >= 1e10 ? 0 : 1)} GB' : '${(s / 1e6).round()} MB';
  }

  late final String? release = filename ??
      text.split('\n').skip(1).map((l) => l.trim()).where((l) => RegExp(r'\S+[.\s]\S+').hasMatch(l) && l.length > 12 && !l.contains('👤')).firstOrNull;

  StreamSource toSource() => StreamSource(
    url: url,
    server: addon.name,
    quality: quality,
    referrer: headers['Referer'] ?? headers['referer'] ?? '',
    userAgent: headers['User-Agent'] ?? headers['user-agent'] ?? _ua,
    headers: headers,
    hls: hls ?? url.contains('.m3u8'),
    qualities: qualities,
    playsUrlFirst: qualities.isNotEmpty,
    subtitles: subtitles,
    thumbsVtt: thumbsVtt,
  );
}

String? _flagLanguage(String flag) {
  final country = String.fromCharCodes(flag.runes.map((r) => r - 0x1F1E6 + 65));
  const lang = {
    'GB': 'English', 'US': 'English', 'AU': 'English', 'CA': 'English', 'JP': 'Japanese', 'FR': 'French',
    'ES': 'Spanish', 'MX': 'Latino', 'AR': 'Latino', 'DE': 'German', 'IT': 'Italian', 'RU': 'Russian',
    'UA': 'Ukrainian', 'KR': 'Korean', 'CN': 'Chinese', 'TW': 'Chinese', 'HK': 'Chinese', 'IN': 'Hindi',
    'BR': 'Portuguese', 'PT': 'Portuguese', 'NL': 'Dutch', 'PL': 'Polish', 'TR': 'Turkish', 'SA': 'Arabic',
    'AE': 'Arabic', 'EG': 'Arabic', 'SE': 'Swedish', 'DK': 'Danish', 'NO': 'Norwegian', 'FI': 'Finnish',
    'GR': 'Greek', 'IL': 'Hebrew', 'TH': 'Thai', 'VN': 'Vietnamese', 'ID': 'Indonesian', 'CZ': 'Czech',
    'HU': 'Hungarian', 'RO': 'Romanian', 'BG': 'Bulgarian', 'IR': 'Persian',
  };
  return lang[country];
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

@immutable
class AutoplayStep {
  const AutoplayStep({this.quality, this.audio, this.channels});
  final String? quality;
  final String? audio;
  final String? channels;

  static const qualities = ['4K', '1080p', '720p', 'SD'];
  static const audios = ['Atmos', 'TrueHD', 'DTS-HD', 'Dolby Digital+', 'Dolby Digital', 'DTS', 'AAC'];
  static const layouts = ['7.1', '5.1', '2.0'];

  bool matches(AddonStream s) =>
      (quality == null || s.bucket == quality) && (audio == null || (s.audio ?? '').contains(audio!)) && (channels == null || s.channels == channels);

  String get label => quality == null && audio == null && channels == null ? 'Anything' : [?quality, ?audio, ?channels].join(' · ');

  Map<String, String> toJson() => {'q': ?quality, 'a': ?audio, 'c': ?channels};

  static AutoplayStep? fromJson(Object? j) {
    if (j is! Map) return null;
    String? one(String key, List<String> of) => of.contains(j[key]) ? j[key] as String : null;
    return AutoplayStep(quality: one('q', qualities), audio: one('a', audios), channels: one('c', layouts));
  }
}

class AutoplayOrder {
  static List<AutoplayStep> get steps {
    try {
      return [for (final j in json.decode(AppSettings.autoplayOrder.value) as List) ?AutoplayStep.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  static void save(List<AutoplayStep> steps) => AppSettings.autoplayOrder.set(steps.isEmpty ? '' : json.encode([for (final s in steps) s.toJson()]));

  static List<AddonStream> arrange(Iterable<AddonStream> streams) {
    final order = steps;
    final groups = [for (var i = 0; i <= order.length; i++) <(int, AddonStream)>[]];
    for (final (i, s) in streams.indexed) {
      if (!s.playable) continue;
      final step = s.source == 'Cam' ? -1 : order.indexWhere((x) => x.matches(s));
      groups[step < 0 ? order.length : step].add((i, s));
    }
    if (order.isNotEmpty && !AppSettings.autoplayRest.value) groups.last.clear();
    final avoidSoftAv1 = AppSettings.avoidSoftwareAv1.value && DecodeCheck.cachedHardwareAv1 == false;
    int softAv1Rank(AddonStream s) => avoidSoftAv1 && s.codec == 'AV1' ? 1 : 0;
    for (final g in groups) {
      g.sort((a, b) {
        final av1 = softAv1Rank(a.$2) - softAv1Rank(b.$2);
        if (av1 != 0) return av1;
        final d = Addons.byBest(a.$2, b.$2);
        return d != 0 ? d : a.$1 - b.$1;
      });
    }
    return [
      for (final g in groups) ...g.take(2).map((e) => e.$2),
      for (final g in groups) ...g.skip(2).map((e) => e.$2),
    ];
  }
}

class SourceSearchFailed implements Exception {
  const SourceSearchFailed(this.notes);
  final List<String> notes;

  @override
  String toString() => notes.join('\n');
}

class AddonPick {
  const AddonPick(this.stream, this.target, {this.rest = const []});
  final AddonStream stream;
  final AddonTarget target;
  final List<AddonStream> rest;
}

class ReportedBadStreams {
  static String? _rawLoaded;
  static List<String> _keys = const [];

  static List<String> _load() {
    final raw = AppSettings.reportedBadStreams.value;
    if (_rawLoaded == raw) return _keys;
    _rawLoaded = raw;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return _keys = [for (final x in decoded) if (x is String && x.isNotEmpty) x];
      }
    } catch (_) {}
    return _keys = const [];
  }

  static void _save(List<String> next) {
    final capped = next.length > 100 ? next.sublist(next.length - 100) : next;
    _keys = capped;
    final raw = jsonEncode(capped);
    _rawLoaded = raw;
    AppSettings.reportedBadStreams.set(raw);
  }

  static String keyOf(AddonStream s) =>
      '${s.addon.manifestUrl}|${s.infoHash ?? ''}|${s.nzbUrl ?? ''}|${s.fileIdx ?? ''}|${s.url}|${s.name}|${s.description}';

  static bool isBad(AddonStream s) => _load().contains(keyOf(s));

  static void report(AddonStream s) {
    final k = keyOf(s);
    final cur = _load();
    if (cur.contains(k)) return;
    _save([...cur, k]);
  }

  static void clear(AddonStream s) {
    final k = keyOf(s);
    final cur = _load();
    if (!cur.contains(k)) return;
    _save([for (final x in cur) if (x != k) x]);
  }

  static bool toggle(AddonStream s) {
    if (isBad(s)) {
      clear(s);
      return false;
    }
    report(s);
    return true;
  }

  static void clearAll() => _save(const []);
}

enum AddonHealth { unknown, ok, unreachable }

class Addons {
  static final list = ValueNotifier<List<Addon>>(const []);
  static final health = ValueNotifier<Map<String, AddonHealth>>(const {});
  static bool _started = false;

  static void _setHealth(String manifestUrl, AddonHealth status) {
    if (health.value[manifestUrl] == status) return;
    health.value = {...health.value, manifestUrl: status};
  }

  static void start() {
    if (_started) return;
    _started = true;
    AppSettings.addons.addListener(_load);
    _load();
    unawaited(_rehydrateLocalPlugins());
    if (AppSettings.addonsAutoUpdate.value) unawaited(refresh());
  }

  static Future<void> _rehydrateLocalPlugins() async {
    final cur = [...list.value];
    var changed = false;
    for (var i = 0; i < cur.length; i++) {
      final a = cur[i];
      if (!a.plugins) continue;
      final info = await PluginRepos.local(a.manifestUrl);
      if (info == null) continue;
      final rebuilt = Addon.ofPlugins(info, browse: a.browse, comicsOff: a.comicsOff, novelsOff: a.novelsOff)
          .copyWith(enabled: a.enabled, catalogsOff: a.catalogsOff);
      final sameTypes =
          rebuilt.streamTypes.length == a.streamTypes.length &&
          rebuilt.streamTypes.every((t) => a.streamTypes.contains(t));
      if (!sameTypes || rebuilt.streams != a.streams || rebuilt.meta != a.meta) {
        cur[i] = rebuilt;
        changed = true;
      }
    }
    if (!changed) return;
    _save([for (final a in cur) if (!a.builtIn) a]);
  }

  static Future<void> refresh({bool force = false}) async {
    if (!force && !AppSettings.addonsAutoUpdate.value) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - AppSettings.addonsRefreshed.value < const Duration(days: 1).inMilliseconds) return;
    AppSettings.addonsRefreshed.set(now);
    final fresh = <String, Addon>{};
    await Future.wait([
      for (final a in list.value)
        if (!a.builtIn)
          () async {
            try {
              fresh[a.manifestUrl] = a.plugins
                  ? Addon.ofPlugins(await PluginRepos.install(a.manifestUrl), browse: a.browse, comicsOff: a.comicsOff, novelsOff: a.novelsOff)
                  : Addon.fromManifest(a.manifestUrl, await _manifest(a.manifestUrl));
              _setHealth(a.manifestUrl, AddonHealth.ok);
            } catch (_) {
              _setHealth(a.manifestUrl, AddonHealth.unreachable);
            }
          }(),
    ]);
    if (fresh.isEmpty) return;
    _save([for (final a in list.value) fresh[a.manifestUrl]?.copyWith(enabled: a.enabled, catalogsOff: a.catalogsOff) ?? a]);
  }

  static void _load() {
    List<Addon> saved;
    try {
      saved = [
        for (final j in (json.decode(AppSettings.addons.value) as List).cast<Map<String, dynamic>>()) ?Addon.fromJson(j),
      ];
    } catch (_) {
      saved = const [];
    }
    list.value = withBuiltIns(saved);
    for (final a in list.value) {
      if (!a.builtIn && !a.plugins && !a.catalogsRead && _reread.add(a.manifestUrl)) unawaited(_readAgain(a));
    }
  }

  static final _reread = <String>{};

  static Future<void> _readAgain(Addon old) async {
    try {
      final fresh = Addon.fromManifest(old.manifestUrl, await _manifest(old.manifestUrl));
      final l = [...list.value];
      final i = l.indexWhere((x) => x.manifestUrl == old.manifestUrl);
      if (i < 0) return;
      l[i] = fresh.copyWith(enabled: l[i].enabled, catalogsOff: l[i].catalogsOff);
      _save(l);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> _manifest(String url) async {
    final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': _ua, 'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
    return json.decode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  static List<Addon> withBuiltIns(List<Addon> saved) {
    Addon? builtIn(Addon a) => Addon.builtIns.where((b) => b.manifestUrl == a.manifestUrl).firstOrNull;
    return [
      for (final a in saved)
        if (!a.builtIn) a else if (builtIn(a) != null) builtIn(a)!.copyWith(enabled: a.enabled),
      for (final b in Addon.builtIns)
        if (!saved.any((a) => a.manifestUrl == b.manifestUrl)) b.manifestUrl == Addon.usenet.manifestUrl ? b.copyWith(enabled: false) : b,
    ];
  }

  static void _save(List<Addon> l) {
    list.value = l;
    AppSettings.addons.set(json.encode([for (final a in l) a.toJson()]));
  }

  static List<Addon> get streamAddons => [
    for (final a in list.value)
      if (a.enabled &&
          a.streams &&
          (a.manifestUrl != Addon.usenet.manifestUrl || usenetReady) &&
          (!AppSettings.userSourcesOnly.value || a.manifestUrl != Addon.knaben.manifestUrl))
        a,
  ];

  static bool get usenetReady => UsenetEngine.supported && UsenetSourcesStore.current.value.usable;

  static bool get usenetOn => list.value.where((a) => a.manifestUrl == Addon.usenet.manifestUrl).firstOrNull?.enabled ?? false;
  static List<Addon> get subtitleAddons => [for (final a in list.value) if (a.enabled && a.subtitles) a];

  static bool get tmdbOn => list.value.where((a) => a.manifestUrl == Addon.tmdb.manifestUrl).firstOrNull?.enabled ?? true;

  static List<Addon> get metaAddons => [for (final a in list.value) if (a.enabled && !a.builtIn && a.metadata) a];

  static List<Addon> get catalogAddons => [for (final a in metaAddons) if (a.catalogs.isNotEmpty) a];

  static bool get addonsOnly => !tmdbOn;

  static String normalize(String input) {
    var u = input.trim();
    if (u.startsWith('stremio://')) u = 'https://${u.substring(10)}';
    if (!u.startsWith('http')) u = 'https://$u';
    u = u.replaceFirst(RegExp(r'/configure/?$'), '');
    if (!u.endsWith('/manifest.json')) u = '${u.replaceFirst(RegExp(r'/+$'), '')}/manifest.json';
    return u;
  }

  static bool isAdultRepo(String text) => isAdultMetadataText(text);

  static bool isAnimeIdentifier(String text) {
    final low = text.toLowerCase();
    return low.contains('anime') || low.contains('donghua') || RegExp(r'\bhentai\b').hasMatch(low);
  }

  static Future<Addon> install(String input) async {
    final given = normalizeRepoUrl(input);
    if (given.startsWith('http') && RegExp(r'\.json(\?|#|$)').hasMatch(given)) {
      Object? j;
      String? text;
      try {
        text = await fetchText(given, timeout: const Duration(seconds: 20));
        j = json.decode(text);
      } catch (e) {
        if (!given.endsWith('/manifest.json')) {
          throw e is HttpError && (e.status == 404 || e.status == 410)
              ? "That link is gone (404): the file was deleted or moved."
              : "Couldn't read that link. Check it (a repo.json, or an addon's manifest.json).";
        }
      }
      if (isPluginRepo(j)) return _installPlugins(given, text!);
    }
    final url = normalize(input);
    final Map<String, dynamic> j;
    try {
      j = await _manifest(url);
    } catch (_) {
      throw "Couldn't read that addon. Check the link (it ends in manifest.json).";
    }
    final a = Addon.fromManifest(url, j);
    if ((j['behaviorHints'] is Map) && (j['behaviorHints'] as Map)['configurationRequired'] == true) {
      throw '${a.name} needs setting up first: open its configure page, then paste the link it gives you.';
    }
    if (!a.streams && !a.subtitles && !a.metadata && a.addonCatalogs.isEmpty) {
      throw "${a.name} doesn't offer catalogs, details, streams or subtitles, so it has nothing to add here.";
    }
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == url || x.id == a.id);
    if (i >= 0) {
      l[i] = a.copyWith(enabled: l[i].enabled);
    } else if (a.catalogs.isNotEmpty) {
      final t = l.indexWhere((x) => x.manifestUrl == Addon.tmdb.manifestUrl);
      l.insert(t < 0 ? l.length : t, a);
    } else {
      l.add(a);
    }
    _save(l);
    return a;
  }

  static Future<Addon> _installPlugins(String url, String text) async {
    final PluginRepoInfo info;
    try {
      info = await PluginRepos.install(url, text: text);
    } on FormatException catch (e) {
      throw e.message;
    }
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == url);
    final a = Addon.ofPlugins(
      info,
      browse: i >= 0 ? l[i].browse : null,
      comicsOff: i >= 0 ? l[i].comicsOff : const [],
      novelsOff: i >= 0 ? l[i].novelsOff : const [],
    );
    if (i >= 0) {
      l[i] = a.copyWith(enabled: l[i].enabled);
    } else if (a.catalogs.isNotEmpty) {
      final t = l.indexWhere((x) => x.manifestUrl == Addon.tmdb.manifestUrl);
      l.insert(t < 0 ? l.length : t, a);
    } else {
      l.add(a);
    }
    _save(l);
    return a;
  }

  static void setCatalogsOff(Addon a, List<String> off) {
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    if (i < 0) return;
    l[i] = l[i].copyWith(catalogsOff: off);
    _save(l);
  }

  static Future<void> setBrowse(Addon a, List<String> on, {List<String>? comicsOff, List<String>? novelsOff}) async {
    final info = await PluginRepos.local(a.manifestUrl) ?? await PluginRepos.install(a.manifestUrl);
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    if (i < 0) return;
    l[i] = Addon.ofPlugins(
      info,
      browse: on,
      comicsOff: comicsOff ?? l[i].comicsOff,
      novelsOff: novelsOff ?? l[i].novelsOff,
    ).copyWith(enabled: l[i].enabled);
    _save(l);
  }

  static void remove(Addon a) {
    if (a.builtIn) return setEnabled(a, false);
    if (a.plugins) unawaited(PluginRepos.remove(a.manifestUrl));
    _save([for (final x in list.value) if (x.manifestUrl != a.manifestUrl) x]);
  }
  static void setEnabled(Addon a, bool on) => _save([for (final x in list.value) x.manifestUrl == a.manifestUrl ? x.copyWith(enabled: on) : x]);

  static void move(Addon a, int by) {
    final l = [...list.value];
    final i = l.indexWhere((x) => x.manifestUrl == a.manifestUrl);
    final j = i + by;
    if (i < 0 || j < 0 || j >= l.length) return;
    l.insert(j, l.removeAt(i));
    _save(l);
  }


  static final _imdb = <String, Future<String?>>{};

  static Future<AddonTarget> target(Media m, {int? season, int? episode, Anime? anime}) async {
    if (m.isAddon && anime == null) return MetaAddons.target(m, season: season, episode: episode);
    if (anime != null) {
      final x = await AnimeExtras.of(anime.id);
      return AddonTarget(type: anime.isMovie ? 'movie' : 'series', imdb: x.imdbId, kitsu: x.kitsuId, episode: episode, anime: true);
    }
    final imdb = await (_imdb[m.key] ??= Tmdb.get('/${m.isTv ? 'tv' : 'movie'}/${m.id}/external_ids').then(
      (j) => (j['imdb_id'] as String?)?.let((s) => s.startsWith('tt') ? s : null),
      onError: (Object _) {
        _imdb.remove(m.key);
        return null;
      },
    ));
    return AddonTarget(
      type: m.isTv ? 'series' : 'movie',
      imdb: imdb,
      tmdb: m.id,
      season: season,
      episode: episode,
      title: m.title,
      year: int.tryParse(m.year ?? ''),
    );
  }

  static Future<({List<AddonStream> streams, int torrents})?> streams(Addon a, AddonTarget t, {void Function(List<AddonStream> soFar)? onSome}) async {
    if (a.plugins) return _pluginStreams(a, t, onSome);
    if (a.manifestUrl == Addon.usenet.manifestUrl) return _usenetStreams(a, t, onSome);
    if (a.builtIn) return _builtInStreams(a, t);
    final id = t.idFor(a.streamPrefixes);
    if (id == null || !t.typeOk(a.streamTypes)) return null;
    try {
      final r = await netClient
          .get(Uri.parse('${a.base}/stream/${t.type}/$id.json'), headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode}');
      _setHealth(a.manifestUrl, AddonHealth.ok);
      final j = await decodeJsonBytes(r.bodyBytes);
      final list = (j is Map ? (j['streams'] as List?) ?? const [] : const []).whereType<Map<String, dynamic>>().toList();
      return (
        streams: [for (final s in list) ?AddonStream.parse(a, s)],
        torrents: Torrents.supported ? 0 : list.where((s) => s['infoHash'] != null && s['url'] == null).length,
      );
    } catch (_) {
      _setHealth(a.manifestUrl, AddonHealth.unreachable);
      rethrow;
    }
  }

  static Future<({List<AddonStream> streams, int torrents})?> _builtInStreams(Addon a, AddonTarget t) async {
    final title = t.title;
    final series = t.isSeriesType;
    if (t.anime || title == null || title.trim().isEmpty || !t.typeOk(a.streamTypes)) return null;
    if (series && (t.season == null || t.episode == null)) return null;
    final season = t.imdbSeason ?? t.season, episode = t.imdbEpisode ?? t.episode;
    final hits = await Knaben.search(title: title, series: series, year: t.year, season: season, episode: episode);
    if (!Torrents.supported) return (streams: const <AddonStream>[], torrents: hits.length);
    return (streams: [for (final h in hits) knabenStream(a, h)], torrents: 0);
  }

  static Future<({List<AddonStream> streams, int torrents})?> _usenetStreams(Addon a, AddonTarget t, void Function(List<AddonStream>)? onSome) async {
    if (!usenetReady) return null;
    final got = await UsenetSearch.instance.search(a, t, onSome: onSome);
    if (got == null) return null;
    if (got.streams.isEmpty && got.failures.isNotEmpty) throw SourceSearchFailed(got.failures);
    return (streams: got.streams, torrents: 0);
  }

  static Future<({List<AddonStream> streams, int torrents})?> _pluginStreams(Addon a, AddonTarget t, void Function(List<AddonStream>)? onSome) async {
    if (!t.typeOk(a.streamTypes)) return null;
    final ask = await _pluginAsk(a.manifestUrl, t);
    if (ask == null) return null;
    List<AddonStream> streams(List<PluginHit> hits) => [
      for (final h in hits) pluginStream(a, h),
    ];
    final hits = ask.plugin != null
        ? await PluginRepos.findFor(a.manifestUrl, ask.query, only: ask.plugin)
        : await PluginRepos.find(a.manifestUrl, ask.query, onSome: onSome == null ? null : (l) => onSome(streams(l)));
    return (streams: streams(hits), torrents: 0);
  }

  static Future<({Map<String, Object?> query, String? plugin})?> _pluginAsk(String repo, AddonTarget t) async {
    final own = PluginCatalogs.unwrap(repo, t.video) ?? PluginCatalogs.unwrap(repo, t.raw);
    final shorts = t.type == 'shorts' || t.type == 'short';
    if (own != null) {
      final series = t.isSeriesType;
      return (
        query: <String, Object?>{
          'ownId': own.own,
          'type': series ? 'tv' : 'movie',
          'isTv': series,
          'isShorts': shorts,
          'season': series ? t.season : null,
          'episode': series ? t.episode : null,
          'title': t.title,
          'year': t.year,
          'tmdbId': t.tmdb,
          'imdbId': t.imdb,
        },
        plugin: own.plugin,
      );
    }
    final q = await _pluginQuery(t);
    return q == null ? null : (query: q, plugin: null);
  }

  static Future<Map<String, Object?>?> _pluginQuery(AddonTarget t) async {
    final series = t.isSeriesType;
    final shorts = t.type == 'shorts' || t.type == 'short';
    final season = t.imdbSeason ?? t.season, episode = t.imdbEpisode ?? t.episode;
    if (series && (season == null || episode == null)) return null;
    final meta = t.tmdb == null ? null : await getTmdbMetadata('${t.tmdb}', series);
    final title = meta != null && meta.title.isNotEmpty ? meta.title : t.title;
    if (title == null || title.trim().isEmpty) return null;
    return {
      'tmdbId': t.tmdb,
      'imdbId': meta?.imdbId ?? t.imdb,
      'type': series ? 'tv' : 'movie',
      'isTv': series,
      'isShorts': shorts,
      'title': title,
      'originalTitle': meta != null && meta.originalTitle.isNotEmpty ? meta.originalTitle : title,
      'titles': meta != null && meta.titles.isNotEmpty ? meta.titles : [title],
      'isAnime': meta?.isAnime ?? t.anime,
      'year': meta?.year ?? t.year,
      'season': series ? season : null,
      'episode': series ? episode : null,
    };
  }

  @visibleForTesting
  static AddonStream pluginStream(Addon a, PluginHit h, {PluginRef? ref}) {
    final s = h.stream;
    final what = [if (s.quality != 'Auto') s.quality, if (s.server != 'Server') s.server, ?s.audio].join(' · ');
    final description = [if (what.isNotEmpty) what, if (s.label case final l? when l.trim().isNotEmpty) l.trim()].join('\n');
    return AddonStream(
      addon: a,
      url: s.url,
      text: '${h.plugin.name}\n$description',
      name: h.plugin.name,
      description: description,
      headers: s.headers,
      subtitles: s.subtitles,
      qualities: s.qualities,
      thumbsVtt: s.thumbsVtt,
      hls: s.type == 'hls',
      plugin: ref ?? PluginRef.of(a.manifestUrl, h),
    );
  }

  static Future<List<AddonPick>> pluginAgain(AddonPick p, {int most = 6}) async {
    final ref = p.stream.plugin;
    if (ref == null) return const [];
    final ({Map<String, Object?> query, String? plugin})? asked;
    try {
      asked = await _pluginAsk(ref.repo, p.target);
    } catch (_) {
      return const [];
    }
    if (asked == null) return const [];
    Future<List<PluginHit>> ask({String? only, String? except}) async {
      try {
        return await PluginRepos.findFor(ref.repo, asked!.query, only: only, except: except);
      } catch (_) {
        return const [];
      }
    }

    var hits = await ask(only: ref.id);
    if (hits.isEmpty && asked.plugin == null) hits = await ask(except: ref.id);
    return [for (final h in closestHits(ref, hits).take(most)) AddonPick(pluginStream(p.stream.addon, h, ref: ref), p.target)];
  }

  static AddonStream knabenStream(Addon a, KnabenHit h) {
    final bytes = h.bytes ?? 0;
    final size = bytes <= 0 ? null : (bytes >= 1e9 ? '${(bytes / 1e9).toStringAsFixed(bytes >= 1e10 ? 0 : 1)} GB' : '${(bytes / 1e6).round()} MB');
    final description = [
      h.name,
      ['👤 ${h.seeders}', if (size != null) '💾 $size', if (h.pack) 'Season pack'].join(' · '),
    ].join('\n');
    return AddonStream(
      addon: a,
      url: '',
      text: '${a.name}\n$description',
      name: a.name,
      description: description,
      infoHash: h.infoHash,
      trackers: h.trackers,
      sizeBytes: bytes > 0 ? bytes : null,
      bingeGroup: h.pack ? 'knaben|${h.infoHash}' : null,
    );
  }

  static int byBest(AddonStream a, AddonStream b) {
    final badDiff = (ReportedBadStreams.isBad(a) ? 1 : 0) - (ReportedBadStreams.isBad(b) ? 1 : 0);
    if (badDiff != 0) return badDiff;
    for (final d in [
      b.rank - a.rank,
      (b.hdr != null ? 1 : 0) - (a.hdr != null ? 1 : 0),
      b.sourceRank - a.sourceRank,
      (b.seeders ?? 0) - (a.seeders ?? 0),
    ]) {
      if (d != 0) return d;
    }
    return 0;
  }

  static Future<List<AddonStream>> best(AddonTarget t, {Duration patience = const Duration(seconds: 8), bool Function(AddonStream)? where}) async {
    final addons = streamAddons;
    if (addons.isEmpty) return const [];
    unawaited(DecodeCheck.hardwareAv1());
    final got = List<List<AddonStream>>.filled(addons.length, const []);
    final done = Completer<void>();
    var left = addons.length, timeUp = false;
    void check() {
      if (!done.isCompleted && (left == 0 || (timeUp && got.any((l) => l.isNotEmpty)))) done.complete();
    }

    for (final (i, a) in addons.indexed) {
      unawaited(() async {
        try {
          got[i] = (await streams(a, t, onSome: (l) {
                got[i] = l;
                check();
              }))?.streams ??
              const [];
        } catch (_) {}
        left--;
        check();
      }());
    }
    final timer = Timer(patience, () {
      timeUp = true;
      check();
    });
    await done.future;
    timer.cancel();
    final hideCam = AppSettings.hideCamStreams.value;
    final noTorrents = AppSettings.disableTorrentDebrid.value;
    final all = [
      for (final l in got)
        ...l.where((s) =>
            (!noTorrents || !s.torrent) &&
            (!s.usenet || !UsenetReleases.isUnplayable(s)) &&
            (!hideCam || !s.isCam) &&
            !ReportedBadStreams.isBad(s) &&
            t.matchesStream(s)),
    ];
    return AutoplayOrder.arrange(where == null ? all : all.where(where));
  }

  static Future<List<SubtitleTrack>> subtitles(AddonTarget t, {String? filename, int? size}) async {
    final extra = [
      if (size != null && size > 0) 'videoSize=$size',
      if (filename != null && filename.isNotEmpty) 'filename=${Uri.encodeComponent(filename)}',
    ].join('&');
    final all = await Future.wait([
      for (final a in subtitleAddons)
        () async {
          final id = t.idFor(a.subtitlePrefixes);
          if (id == null || !t.typeOk(a.subtitleTypes)) return const <SubtitleTrack>[];
          try {
            final r = await netClient
                .get(Uri.parse('${a.base}/subtitles/${t.type}/$id${extra.isEmpty ? '' : '/$extra'}.json'), headers: {'User-Agent': _ua, 'Accept': 'application/json'})
                .timeout(const Duration(seconds: 15));
            if (r.statusCode != 200) return const <SubtitleTrack>[];
            final j = json.decode(utf8.decode(r.bodyBytes));
            final subs = j is Map ? (j['subtitles'] as List?) ?? const [] : const [];
            return [
              for (final (i, s) in subs.whereType<Map>().indexed)
                if ('${s['url'] ?? ''}'.startsWith('http'))
                  subtitleTrack(
                    'addon-${a.id}-$i',
                    a.name,
                    '${s['lang'] ?? 'eng'}',
                    '${s['url']}',
                    format: RegExp(r'\.(vtt|ass|ssa)(\?|$)').firstMatch('${s['url']}')?.group(1) ?? 'srt',
                  ),
            ];
          } catch (_) {
            return const <SubtitleTrack>[];
          }
        }(),
    ]);
    return [for (final l in all) ...l];
  }

  static Future<AddonPick?> follow(AddonPick p, int? season, int? episode) async {
    final t = p.target.withEpisode(season, episode);
    try {
      final all = (await streams(p.stream.addon, t))?.streams.where((s) => s.playable).toList();
      if (all == null || all.isEmpty) return null;
      final was = p.stream;
      final ok = was.usenet ? all.where((s) => !UsenetReleases.isUnplayable(s)).toList() : all;
      final l = ok.isEmpty ? all : ok;
      final same = was.bingeGroup == null ? null : l.where((s) => s.bingeGroup == was.bingeGroup).firstOrNull;
      final next = same ?? l.where((s) => s.quality == was.quality && s.cached == was.cached).firstOrNull ?? l.first;
      if (next.usenet) UsenetFallback.hand(all, next);
      return AddonPick(next, t);
    } catch (_) {
      return null;
    }
  }

  static StreamSource sourceOf(AddonPick p) {
    final s = p.stream.toSource();
    if (s.headers.isNotEmpty) {
      StreamProxy.instance.useHeaders(s.url, s.headers);
      for (final q in s.qualities) {
        StreamProxy.instance.useHeaders(q.url, s.headers);
      }
    }
    return s;
  }
}
