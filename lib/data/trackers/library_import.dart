import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../anime/anilist.dart' show AniList;
import '../app_settings.dart';
import '../catalog/tmdb.dart';
import '../playback/watch_progress.dart';
import 'anilist_tracker.dart';
import 'media_ref.dart';
import 'remote_library.dart';
import 'simkl_tracker.dart';
import 'token_store.dart';
import 'tracker.dart';
import 'trakt_tracker.dart';

class ImportPlan {
  ImportPlan(
    this.id, {
    required this.list,
    required this.history,
    required this.resume,
    required this.baseline,
    required this.found,
    this.watched = const [],
    this.cursor,
  });

  final TrackerId id;

  final List<RemoteTitle> list;

  final List<RemoteTitle> history;

  final List<RemoteTitle> resume;

  final List<RemoteTitle> watched;

  final Set<String> baseline;

  final int found;

  final String? cursor;

  bool get isEmpty => list.isEmpty && history.isEmpty && resume.isEmpty && watched.isEmpty;
}

class LibraryImport {
  static const historyCap = 100;
  static const resumeCap = 20;

  static const libraryCap = 400;

  static const _itemsCap = 1000;

  static const _followEvery = Duration(hours: 6);

  static Future<RemoteLibrary> _pull(TrackerId id, {bool watchlistOnly = false}) => switch (id) {
    TrackerId.trakt => TraktTracker.library(watchlistOnly: watchlistOnly),
    TrackerId.simkl => SimklTracker.library(),
    TrackerId.anilist => AniListTracker.library(),
  };

  static Future<ImportPlan> plan(TrackerId id) async {
    final lib = await _pull(id);
    final everything = [...lib.watchlist, ...lib.history, ...lib.resume, ...lib.listed];
    await _resolveIds(everything, lookups: _importLookups);
    final saved = MyList.saved.value, seen = <String>{};
    final list = [
      for (final t in lib.watchlist)
        if (t.key case final k? when !saved.contains(k) && seen.add(k)) t,
    ]..sort((a, b) => b.at.compareTo(a.at));

    final entries = {for (final e in WatchProgress.entries.value) e.media.key: e};
    final whole = <String, RemoteTitle>{};
    for (final t in lib.history) {
      final k = t.key;
      if (k == null || t.watched.isEmpty) continue;
      final had = whole[k];
      whole[k] = had == null ? t : _together(had, t);
    }
    final watched = whole.values.where((t) => adds(entries[t.key], t.watched)).toList()
      ..sort((a, b) => b.lastWatched.compareTo(a.lastWatched));

    final latest = <String, RemoteTitle>{};
    for (final t in [...lib.history.where((t) => t.watched.isEmpty), ...lib.resume]) {
      final k = t.key;
      if (k == null || (t.progress != null && (t.progress! < 1 || t.progress! >= 95))) continue;
      final old = latest[k];
      if (old == null || t.at.isAfter(old.at)) latest[k] = t;
    }
    final here = {for (final e in WatchProgress.entries.value) e.media.key: e.updated};
    bool newer(RemoteTitle t) => here[t.key] == null || t.at.isAfter(here[t.key]!);
    final fresh = latest.values.where(newer).toList()..sort((a, b) => b.at.compareTo(a.at));
    return ImportPlan(
      id,
      list: list,
      history: fresh.where((t) => t.progress == null).take(historyCap).toList(),
      resume: fresh.where((t) => t.progress != null).take(resumeCap).toList(),
      watched: watched.take(libraryCap).toList(),
      baseline: {for (final t in lib.watchlist) ?t.key},
      found: {for (final t in everything) ?t.key}.length,
      cursor: lib.cursor,
    );
  }

  static bool adds(WatchEntry? e, Map<String, DateTime> items) {
    if (e == null) return items.isNotEmpty;
    for (final MapEntry(key: k, value: at) in items.entries) {
      final mark = e.marks[k];
      if (mark != null && mark < 0 && -mark >= at.millisecondsSinceEpoch) continue;
      if (k == WatchProgress.film) {
        if (!e.finished && !(e.inContinue && !at.isAfter(e.updated))) return true;
      } else if (!e.seen(k)) {
        return true;
      }
    }
    return false;
  }

  static RemoteTitle _together(RemoteTitle a, RemoteTitle b) {
    final first = a.lastWatched.isAfter(b.lastWatched) ? a : b;
    final items = {...a.watched};
    b.watched.forEach((k, at) {
      if (items[k] == null || at.isAfter(items[k]!)) items[k] = at;
    });
    return RemoteTitle(
      kind: first.kind,
      at: first.at,
      tmdb: first.tmdb,
      imdb: first.imdb,
      tvdb: first.tvdb,
      anilist: first.anilist,
      mal: first.mal,
      title: first.title,
      year: first.year,
      season: first.season,
      episode: first.episode,
      runtime: first.runtime,
      episodes: {...a.episodes, ...b.episodes},
      watched: items,
      status: first.status,
    );
  }

  static Map<String, DateTime> _newest(Map<String, DateTime> items, int n) {
    if (items.length <= n) return items;
    final sorted = items.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Map.fromEntries(sorted.take(n));
  }

  static Future<int> apply(ImportPlan p, {required bool list, required bool watched}) async {
    final media = await _media([if (list) ...p.list, if (watched) ...p.history, if (watched) ...p.resume, if (watched) ...p.watched]);
    var n = 0;
    if (list) {
      final add = [
        for (final t in p.list)
          if (media[t.key] case final m?) SavedTitle(m.media, t.at),
      ];
      MyList.addAll(add);
      n += add.length;
      await _follow(p.id, p.baseline, cursor: p.cursor);
    }
    if (watched) {
      n += WatchProgress.applyWatched([
        for (final t in p.watched)
          if (media[t.key] case final m?) (media: m.media, items: _newest(t.watched, _itemsCap), runtime: t.runtime ?? m.runtime),
      ]);
      final entries = <WatchEntry>[];
      for (final t in p.history) {
        final m = media[t.key];
        if (m == null) continue;
        final d = Duration(minutes: t.runtime ?? m.runtime ?? 45);
        final episode = (t.episode ?? 0) > 0 ? t.episode : null;
        final eps = t.episodes.length > 300 ? <String>{} : {...t.episodes};
        if (t.season != null && episode != null) eps.add('S${t.season}E$episode');
        entries.add(
          WatchEntry(
            media: m.media,
            season: episode == null ? null : t.season,
            episode: episode,
            position: d,
            duration: d,
            updated: t.at,
            episodes: {for (final k in eps) k: 1.0},
          ),
        );
      }
      for (final t in p.resume) {
        final m = media[t.key];
        if (m == null) continue;
        final minutes = t.runtime ?? (t.kind == MediaKind.movie ? m.runtime : await _episodeRuntime(t));
        if (minutes == null || minutes <= 0) continue;
        final d = Duration(minutes: minutes);
        entries.add(WatchEntry(media: m.media, season: t.season, episode: t.episode, position: d * (t.progress! / 100), duration: d, updated: t.at));
      }
      WatchProgress.merge(entries);
      n += entries.length;
    }
    return n;
  }


  static String _k(TrackerId id, String what) => 'trackers.${id.name}.$what';

  static Future<void> _follow(TrackerId id, Set<String> watchlist, {String? cursor}) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_k(id, 'watchlist'), json.encode(watchlist.toList()));
    await p.setInt(_k(id, 'followed'), DateTime.now().millisecondsSinceEpoch);
    if (cursor != null) await p.setString(_k(id, 'cursor'), cursor);
  }

  static Future<void> forget(TrackerId id) async {
    final p = await SharedPreferences.getInstance();
    for (final what in const ['watchlist', 'followed', 'cursor']) {
      await p.remove(_k(id, what));
    }
  }

  static Future<void> follow() async {
    final p = await SharedPreferences.getInstance();
    for (final id in TrackerId.values) {
      final raw = p.getString(_k(id, 'watchlist'));
      final last = DateTime.fromMillisecondsSinceEpoch(p.getInt(_k(id, 'followed')) ?? 0);
      if (raw == null || DateTime.now().difference(last) < _followEvery) continue;
      if (id == TrackerId.trakt && !AppSettings.traktList.value) continue;
      if (id == TrackerId.simkl && !AppSettings.simklList.value) continue;
      if (await TokenStore.read(id) == null) continue;
      try {
        await _followOne(id, (json.decode(raw) as List).cast<String>().toSet(), p.getString(_k(id, 'cursor')));
      } catch (_) {
      }
    }
  }

  static Future<void> _followOne(TrackerId id, Set<String> before, String? cursor) async {
    final List<RemoteTitle> added;
    final Set<String> after;
    var gone = <String>{};
    String? next;
    if (id == TrackerId.simkl) {
      if (cursor == null) return;
      final c = await SimklTracker.changes(cursor);
      await _resolveIds([...c.planned, ...c.moved]);
      next = c.cursor;
      added = [
        for (final t in c.planned)
          if (t.key case final k? when !before.contains(k)) t,
      ];
      after = {
        ...before.difference({for (final t in c.moved) ?t.key}),
        for (final t in c.planned) ?t.key,
      };
    } else {
      final lib = await _pull(id, watchlistOnly: true);
      final complete = await _resolveIds([...lib.watchlist, ...lib.listed]);
      after = {for (final t in lib.watchlist) ?t.key};
      added = [
        for (final t in lib.watchlist)
          if (t.key case final k? when !before.contains(k)) t,
      ];
      final onList = id == TrackerId.trakt ? after : {for (final t in lib.listed) ?t.key};
      if (complete) gone = before.difference(onList);
    }
    if (added.isNotEmpty) {
      final media = await _media(added);
      MyList.addAll([
        for (final t in added)
          if (media[t.key] case final m?) SavedTitle(m.media, t.at),
      ]);
    }
    final started = {for (final e in WatchProgress.entries.value) e.media.key};
    final drop = gone.difference(started);
    if (drop.isNotEmpty && !(drop.length > 10 && drop.length > before.length ~/ 2)) MyList.removeAll(drop);
    await _follow(id, after, cursor: next);
  }


  static Future<bool> resolveIds(List<RemoteTitle> titles) => _resolveIds(titles);

  static Future<Map<String, ({Media media, int? runtime})>> mediaFor(List<RemoteTitle> titles) => _media(titles);

  static const _importLookups = 800;

  static const _changeLookups = 60;

  static Future<bool> _resolveIds(List<RemoteTitle> titles, {int lookups = _changeLookups}) async {
    var complete = true;
    final mal = [
      for (final t in titles)
        if (t.kind == MediaKind.anime && t.anilist == null) ?t.mal,
    ];
    if (mal.isNotEmpty) {
      final map = await AniList.idsForMal(mal);
      for (final t in titles) {
        if (t.anilist == null && t.mal != null) t.anilist = map[t.mal];
      }
    }
    final known = await _knownIds();
    final waiting = <String, List<RemoteTitle>>{};
    final todo = [
      for (final t in titles)
        if (t.kind != MediaKind.anime && t.tmdb == null && (t.imdb != null || t.tvdb != null)) t,
    ]..sort((a, b) => b.lastWatched.compareTo(a.lastWatched));
    for (final t in todo) {
      final k = t.imdb != null ? 'imdb_id/${t.imdb}/${t.kind.name}' : 'tvdb_id/${t.tvdb}/${t.kind.name}';
      if (known[k] case final id?) {
        t.tmdb = id;
      } else {
        (waiting[k] ??= []).add(t);
      }
    }
    if (waiting.length > lookups) complete = false;
    var learned = false;
    await _each(waiting.keys.take(lookups).toList(), lanes: 6, (k) async {
      final group = waiting[k]!, t = group.first;
      int? id;
      try {
        if (t.imdb != null) id = await _find(t.imdb!, 'imdb_id', t.kind);
        if (id == null && t.tvdb != null) id = await _find('${t.tvdb}', 'tvdb_id', t.kind);
      } catch (_) {
        complete = false;
        return;
      }
      if (id == null) return;
      known[k] = id;
      learned = true;
      for (final x in group) {
        x.tmdb = id;
      }
    });
    if (learned) await _keepIds(known);
    return complete;
  }

  static Future<int?> _find(String id, String source, MediaKind kind) async {
    final j = await Tmdb.get('/find/$id', {'external_source': source});
    final hits = j[kind == MediaKind.movie ? 'movie_results' : 'tv_results'];
    return hits is List && hits.isNotEmpty && hits.first is Map ? asInt((hits.first as Map)['id']) : null;
  }


  static const _idsKey = 'trackers.tmdbIds';
  static const _idsKept = 6000;
  static Map<String, int>? _ids;

  static Future<Map<String, int>> _knownIds() async {
    if (_ids case final ids?) return ids;
    final p = await SharedPreferences.getInstance();
    try {
      final j = json.decode(p.getString(_idsKey) ?? '{}') as Map<String, dynamic>;
      return _ids = {for (final e in j.entries) if (e.value is num) e.key: (e.value as num).toInt()};
    } catch (_) {
      return _ids = {};
    }
  }

  static Future<void> _keepIds(Map<String, int> ids) async {
    while (ids.length > _idsKept) {
      ids.remove(ids.keys.first);
    }
    final p = await SharedPreferences.getInstance();
    await p.setString(_idsKey, json.encode(ids));
  }

  static Future<Map<String, ({Media media, int? runtime})>> _media(List<RemoteTitle> titles) async {
    final out = <String, ({Media media, int? runtime})>{};
    final anime = {
      for (final t in titles)
        if (t.kind == MediaKind.anime) ?t.anilist,
    };
    if (anime.isNotEmpty) {
      for (final a in await AniList.byIds(anime.toList())) {
        out[a.media.key] = (media: a.media, runtime: a.duration);
      }
    }
    final keys = {
      for (final t in titles)
        if (t.kind != MediaKind.anime) ?t.key,
    }.toList();
    await _each(keys, lanes: 6, (k) async {
      try {
        final tv = k.startsWith('tv/');
        final j = await Tmdb.get('/$k');
        final genres = [for (final g in ((j['genres'] as List?) ?? const []).whereType<Map>()) ?asInt(g['id'])];
        final runtime = tv ? asInt(((j['episode_run_time'] as List?) ?? const []).firstOrNull) : asInt(j['runtime']);
        out[k] = (media: Media.fromJson({...j, 'genre_ids': genres}, tv: tv), runtime: runtime);
      } catch (_) {
      }
    });
    return out;
  }

  static Future<int?> _episodeRuntime(RemoteTitle t) async {
    if (t.tmdb == null || t.season == null || t.episode == null) return null;
    try {
      return asInt((await Tmdb.get('/tv/${t.tmdb}/season/${t.season}/episode/${t.episode}'))['runtime']);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _each<T>(List<T> items, Future<void> Function(T) run, {int lanes = 4}) async {
    var next = 0;
    Future<void> lane() async {
      while (next < items.length) {
        await run(items[next++]);
      }
    }

    await Future.wait([for (var i = 0; i < lanes; i++) lane()]);
  }
}
