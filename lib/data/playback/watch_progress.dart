import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/meta_addons.dart';
import '../catalog/tmdb.dart';

typedef EpisodeMark = ({int season, int number, String? name, int? runtime});

class WatchEntry {
  const WatchEntry({
    required this.media,
    required this.position,
    required this.duration,
    required this.updated,
    this.season,
    this.episode,
    this.episodeName,
    this.hidden = false,
    this.episodes = const {},
    this.subtitle,
    this.subDelay = 0,
    this.marks = const {},
    this.server,
  });

  final Media media;
  final int? season;
  final int? episode;
  final String? episodeName;
  final Duration position;
  final Duration duration;
  final DateTime updated;

  final bool hidden;

  final Map<String, double> episodes;

  final Map<String, dynamic>? subtitle;

  final double subDelay;

  final Map<String, int> marks;

  final String? server;

  double get fraction => duration.inMilliseconds <= 0 ? 0 : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  Duration get left => duration - position;
  bool get finished => fraction >= WatchProgress.finishedAt;

  bool get inContinue => !finished && !hidden && position > Duration.zero;
  int get episodesFinished => episodes.values.where((f) => f >= WatchProgress.finishedAt).length;

  bool get blank => position == Duration.zero && episodes.isEmpty;

  bool seen(String item) => item == WatchProgress.film ? finished : (episodes[item] ?? 0) >= WatchProgress.finishedAt;

  WatchEntry copyWith({
    Media? media,
    bool? hidden,
    Duration? position,
    Duration? duration,
    DateTime? updated,
    Map<String, double>? episodes,
    Map<String, int>? marks,
  }) => WatchEntry(
    media: media ?? this.media,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    updated: updated ?? this.updated,
    season: season,
    episode: episode,
    episodeName: episodeName,
    hidden: hidden ?? this.hidden,
    episodes: episodes ?? this.episodes,
    subtitle: subtitle,
    subDelay: subDelay,
    marks: marks ?? this.marks,
    server: server,
  );

  Map<String, dynamic> toJson() => {
    'media': {
      'id': media.id,
      'title': media.title,
      'tv': media.isTv,
      'overview': media.overview,
      'poster_path': media.posterPath,
      'backdrop_path': media.backdropPath,
      'vote_average': media.rating,
      'genre_ids': media.genreIds,
      'date': media.date.isNotEmpty ? media.date : (media.year ?? ''),
      if (media.anime) 'anime': true,
      ...media.addonFields,
    },
    if (season != null) 's': season,
    if (episode != null) 'e': episode,
    if (episodeName != null) 'n': episodeName,
    'p': position.inMilliseconds,
    'd': duration.inMilliseconds,
    'u': updated.millisecondsSinceEpoch,
    if (hidden) 'h': true,
    if (episodes.isNotEmpty) 'x': episodes,
    'sub': ?subtitle,
    if (subDelay != 0) 'sd': subDelay,
    if (marks.isNotEmpty) 'w': marks,
    'srv': ?server,
  };

  static WatchEntry fromJson(Map<String, dynamic> j) {
    final m = j['media'] as Map<String, dynamic>;
    final tv = m['tv'] as bool;
    final date = (m['date'] ?? '') as String;
    return WatchEntry(
      media: WatchProgress.sanitizeMedia(Media.fromJson({...m, tv ? 'first_air_date' : 'release_date': date}, tv: tv)),
      season: j['s'] as int?,
      episode: j['e'] as int?,
      episodeName: j['n'] as String?,
      position: Duration(milliseconds: j['p'] as int),
      duration: Duration(milliseconds: j['d'] as int),
      updated: DateTime.fromMillisecondsSinceEpoch(j['u'] as int),
      hidden: j['h'] == true,
      episodes: {for (final e in ((j['x'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toDouble()},
      subtitle: j['sub'] is Map ? Map<String, dynamic>.from(j['sub'] as Map) : null,
      subDelay: (j['sd'] as num?)?.toDouble() ?? 0,
      marks: {for (final e in ((j['w'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
      server: j['srv'] as String?,
    );
  }
}

class WatchProgress {
  static final entries = ValueNotifier<List<WatchEntry>>(const []);
  static const _key = 'watch.progress';
  static const _max = 500;

  static const finishedAt = .95;
  static SharedPreferences? _prefs;

  static Future<void> initialize() async {
    final p = _prefs = await SharedPreferences.getInstance();
    try {
      final raw = p.getString(_key);
      if (raw == null) return;
      entries.value = [for (final e in (json.decode(raw) as List).cast<Map<String, dynamic>>()) ?_tryParse(e)];
    } catch (_) {}
  }

  static Future<void> reload() async {
    entries.value = const [];
    await initialize();
  }

  static WatchEntry? _tryParse(Map<String, dynamic> j) {
    try {
      return WatchEntry.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  static bool _same(Media a, Media b) => a.key == b.key;

  static WatchEntry? find(Media m) => entries.value.where((e) => _same(e.media, m)).firstOrNull;

  static List<WatchEntry> get continueWatching => entries.value.where((e) => e.inContinue).toList();

  static double resumeSeconds(Media media, {int? season, int? episode}) {
    final s = find(media);
    if (s == null || s.season != season || s.episode != episode || s.fraction >= finishedAt) return 0;
    return s.position.inMilliseconds / 1000;
  }

  static Media sanitizeMedia(Media m) {
    final cleanPoster = MetaAddons.isPlaceholderArt(m.posterPath) ? null : m.posterPath;
    final cleanBackdrop = MetaAddons.isPlaceholderArt(m.backdropPath) ? null : m.backdropPath;
    if (cleanPoster == m.posterPath && cleanBackdrop == m.backdropPath) return m;
    return Media(
      id: m.id,
      title: m.title,
      isTv: m.isTv,
      overview: m.overview,
      posterPath: cleanPoster,
      backdropPath: cleanBackdrop,
      rating: m.rating,
      year: m.year,
      genreIds: m.genreIds,
      popularity: m.popularity,
      voteCount: m.voteCount,
      date: m.date,
      anime: m.anime,
      addonId: m.addonId,
      addonType: m.addonType,
    );
  }

  static void refreshMedia(Media updated) {
    final clean = sanitizeMedia(updated);
    var changed = false;
    final next = [
      for (final e in entries.value)
        if (_same(e.media, clean) &&
            ((clean.posterPath != null && clean.posterPath != e.media.posterPath) ||
                (clean.backdropPath != null && clean.backdropPath != e.media.backdropPath)))
          () {
            changed = true;
            return e.copyWith(
              media: Media(
                id: clean.id > 0 ? clean.id : e.media.id,
                title: clean.title.isNotEmpty ? clean.title : e.media.title,
                isTv: e.media.isTv,
                overview: clean.overview.isNotEmpty ? clean.overview : e.media.overview,
                posterPath: clean.posterPath ?? e.media.posterPath,
                backdropPath: clean.backdropPath ?? e.media.backdropPath,
                rating: clean.rating > 0 ? clean.rating : e.media.rating,
                year: clean.year ?? e.media.year,
                genreIds: e.media.genreIds.isNotEmpty ? e.media.genreIds : clean.genreIds,
                popularity: e.media.popularity,
                voteCount: e.media.voteCount,
                date: clean.date.isNotEmpty ? clean.date : e.media.date,
                anime: e.media.anime,
                addonId: e.media.addonId ?? clean.addonId,
                addonType: e.media.addonType ?? clean.addonType,
              ),
            );
          }()
        else
          e,
    ];
    if (changed) _set(next);
  }

  static void record(
    Media media, {
    required Duration position,
    required Duration duration,
    int? season,
    int? episode,
    String? episodeName,
    Map<String, dynamic>? subtitle,
    double subDelay = 0,
    String? server,
  }) {
    if (duration < const Duration(minutes: 1) || position < const Duration(seconds: 3)) return;
    final cleanMedia = sanitizeMedia(media);
    final old = find(cleanMedia);
    final f = (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    final episodes = {...?old?.episodes};
    final marks = {...?old?.marks};
    final k = itemKey(season: season, episode: episode);
    if (k != film && f > (episodes[k] ?? 0)) episodes[k] = f;
    if (f >= finishedAt && (marks[k] ?? 0) < 0) marks[k] = DateTime.now().millisecondsSinceEpoch;
    _set([
      WatchEntry(
        media: cleanMedia,
        season: season,
        episode: episode,
        episodeName: episodeName,
        position: position,
        duration: duration,
        updated: DateTime.now(),
        episodes: episodes,
        subtitle: subtitle,
        subDelay: subDelay,
        marks: marks,
        server: server ?? old?.server,
      ),
      ...entries.value.where((e) => !_same(e.media, cleanMedia)),
    ].take(_max).toList());
  }


  static const film = 'film';

  static String itemKey({int? season, int? episode}) => season == null || episode == null ? film : 'S${season}E$episode';

  static bool isSeen(Media media, {int? season, int? episode}) => find(media)?.seen(itemKey(season: season, episode: episode)) ?? false;

  static int _ms(DateTime t) => t.millisecondsSinceEpoch;

  static bool markFilm(Media media, {required bool watched, int? runtime, DateTime? at}) {
    final now = at ?? DateTime.now();
    final old = find(media);
    if ((old?.finished ?? false) == watched) return false;
    final d = old != null && old.duration > Duration.zero ? old.duration : Duration(minutes: runtime ?? 100);
    final mark = {film: watched ? _ms(now) : -_ms(now)};
    _put(
      old == null
          ? WatchEntry(media: media, position: d, duration: d, updated: now, marks: mark)
          : old.copyWith(position: watched ? d : Duration.zero, duration: d, updated: now, marks: {...old.marks, ...mark}),
    );
    return true;
  }

  static List<EpisodeMark> markEpisodes(Media media, List<EpisodeMark> list, {required bool watched, DateTime? at}) {
    final now = at ?? DateTime.now();
    final old = find(media);
    final episodes = {...?old?.episodes};
    final marks = {...?old?.marks};
    final changed = <EpisodeMark>[];
    for (final e in list) {
      final k = itemKey(season: e.season, episode: e.number);
      if (((episodes[k] ?? 0) >= finishedAt) == watched) continue;
      if (watched) {
        episodes[k] = 1;
      } else {
        episodes.remove(k);
      }
      marks[k] = watched ? _ms(now) : -_ms(now);
      changed.add(e);
    }
    if (changed.isEmpty) return changed;
    final last = changed.reduce((a, b) => b.season > a.season || (b.season == a.season && b.number > a.number) ? b : a);
    final current = old?.season == null || old?.episode == null ? null : itemKey(season: old!.season, episode: old.episode);
    final onIt = changed.any((e) => itemKey(season: e.season, episode: e.number) == current);
    if (old == null || (watched && !onIt && !old.inContinue)) {
      final d = Duration(minutes: last.runtime ?? 45);
      _put(WatchEntry(
        media: old?.media ?? media,
        season: last.season,
        episode: last.number,
        episodeName: last.name,
        position: d,
        duration: d,
        updated: now,
        hidden: old?.hidden ?? false,
        episodes: episodes,
        marks: marks,
        server: old?.server,
      ));
      return changed;
    }
    final d = old.duration > Duration.zero ? old.duration : const Duration(minutes: 45);
    var position = old.position;
    if (onIt && watched) position = d;
    if (onIt && !watched && old.finished) position = Duration.zero;
    _put(old.copyWith(position: position, duration: d, updated: now, episodes: episodes, marks: marks));
    return changed;
  }

  static void _put(WatchEntry e) {
    final rest = entries.value.where((x) => !_same(x.media, e.media)).toList();
    final i = rest.indexWhere((x) => !x.updated.isAfter(e.updated));
    rest.insert(i < 0 ? rest.length : i, e);
    _set(rest.take(_max).toList());
  }


  static int applyWatched(List<({Media media, Map<String, DateTime> items, int? runtime})> titles) {
    final list = [...entries.value];
    var n = 0;
    for (final t in titles) {
      final i = list.indexWhere((e) => _same(e.media, t.media));
      final next = withWatched(i < 0 ? null : list[i], t.media, t.items, runtime: t.runtime);
      if (next == null) continue;
      if (i < 0) {
        list.add(next);
      } else {
        list[i] = next;
      }
      n++;
    }
    if (n == 0) return 0;
    list.sort((a, b) => b.updated.compareTo(a.updated));
    _set(list.take(_max).toList());
    return n;
  }

  @visibleForTesting
  static WatchEntry? withWatched(WatchEntry? old, Media media, Map<String, DateTime> items, {int? runtime}) {
    final episodes = {...?old?.episodes};
    final marks = {...?old?.marks};
    final took = <String, DateTime>{};
    for (final MapEntry(key: k, value: at) in items.entries) {
      final m = marks[k];
      if (m != null && m < 0 && -m >= _ms(at)) continue;
      if (k == film) {
        if (old != null && (old.finished || (old.inContinue && !at.isAfter(old.updated)))) continue;
      } else {
        if ((episodes[k] ?? 0) >= finishedAt) continue;
        episodes[k] = 1;
      }
      if (m != null && m < 0) marks[k] = _ms(at);
      took[k] = at;
    }
    if (took.isEmpty) return null;
    final last = took.entries.reduce((a, b) => b.value.isAfter(a.value) ? b : a);
    final newer = old == null || last.value.isAfter(old.updated);
    final updated = newer ? last.value : old.updated;
    if (last.key == film) {
      final d = old != null && old.duration > Duration.zero ? old.duration : Duration(minutes: runtime ?? 100);
      if (old == null) return WatchEntry(media: media, position: d, duration: d, updated: updated, marks: marks);
      return old.copyWith(position: d, duration: d, updated: updated, marks: marks);
    }
    final current = old?.season == null || old?.episode == null ? null : itemKey(season: old!.season, episode: old.episode);
    if (old == null || (newer && (last.key == current || !old.inContinue))) {
      final se = RegExp(r'^S(\d+)E(\d+)$').firstMatch(last.key)!;
      final on = last.key == current ? old : null;
      final d = on != null && on.duration > Duration.zero ? on.duration : Duration(minutes: runtime ?? 45);
      return WatchEntry(
        media: old?.media ?? media,
        season: int.parse(se[1]!),
        episode: int.parse(se[2]!),
        episodeName: on?.episodeName,
        position: d,
        duration: d,
        updated: updated,
        hidden: old?.hidden ?? false,
        episodes: episodes,
        subtitle: on?.subtitle,
        subDelay: on?.subDelay ?? 0,
        marks: marks,
        server: old?.server,
      );
    }
    return old.copyWith(updated: updated, episodes: episodes, marks: marks);
  }

  @visibleForTesting
  static WatchEntry combine(WatchEntry mine, WatchEntry theirs) {
    final base = mine.updated.isAfter(theirs.updated) ? mine : theirs;
    final episodes = <String, double>{};
    final marks = <String, int>{film: ?base.marks[film]};
    final keys = {...mine.episodes.keys, ...theirs.episodes.keys, ...mine.marks.keys, ...theirs.marks.keys}..remove(film);
    for (final k in keys) {
      final a = _claim(mine, k), b = _claim(theirs, k);
      final fa = mine.episodes[k], fb = theirs.episodes[k];
      final mineWins = b == null || (a != null && _beats(a, b));
      final w = mineWins ? a : b;
      if (w == null) {
        episodes[k] = math.max(fa ?? 0, fb ?? 0);
        continue;
      }
      if (w.$1) {
        episodes[k] = math.max(fa ?? 0, fb ?? 0);
      } else {
        final part = [?fa, ?fb].where((f) => f < finishedAt);
        if (part.isNotEmpty) episodes[k] = part.reduce(math.max);
      }
      final mark = (mineWins ? mine : theirs).marks[k];
      if (mark != null) marks[k] = mark;
    }
    final current = base.season == null || base.episode == null ? null : itemKey(season: base.season, episode: base.episode);
    final unseen = current != null && base.finished && (episodes[current] ?? 0) < finishedAt;
    return WatchEntry(
      media: base.media,
      season: base.season,
      episode: base.episode,
      episodeName: base.episodeName,
      position: unseen ? Duration.zero : base.position,
      duration: base.duration,
      updated: base.updated,
      hidden: base.hidden,
      episodes: episodes,
      subtitle: base.subtitle,
      subDelay: base.subDelay,
      marks: marks,
      server: base.server,
    );
  }

  static (bool, int?)? _claim(WatchEntry e, String k) {
    final m = e.marks[k];
    if (m != null) return (m > 0, m.abs());
    if ((e.episodes[k] ?? 0) < finishedAt) return null;
    final on = e.season != null && e.episode != null && itemKey(season: e.season, episode: e.episode) == k;
    return (true, on ? _ms(e.updated) : null);
  }

  static bool _beats((bool, int?) a, (bool, int?) b) {
    final (ta, tb) = (a.$2, b.$2);
    if (ta != null && tb != null) return ta > tb || (ta == tb && a.$1);
    if (ta != null || tb != null) return ta != null;
    return a.$1;
  }

  static void dismiss(Media media) =>
      _set([for (final e in entries.value) _same(e.media, media) ? e.copyWith(hidden: true) : e]);

  static void remove(Media media) => _set(entries.value.where((e) => !_same(e.media, media)).toList());

  static void clear() => _set(const []);

  static void merge(List<WatchEntry> incoming) {
    final byKey = {for (final e in entries.value) e.media.key: e};
    for (final w in incoming) {
      final old = byKey[w.media.key];
      if (old != null && !w.updated.isAfter(old.updated)) continue;
      final episodes = {...?old?.episodes};
      final marks = {...?old?.marks};
      w.episodes.forEach((k, f) {
        if (f > (episodes[k] ?? 0)) episodes[k] = f;
        if (f >= finishedAt && (marks[k] ?? 0) < 0) marks[k] = _ms(w.updated);
      });
      byKey[w.media.key] = WatchEntry(
        media: w.media,
        season: w.season,
        episode: w.episode,
        episodeName: w.episodeName,
        position: w.position,
        duration: w.duration,
        updated: w.updated,
        episodes: episodes,
        subtitle: w.subtitle ?? (old != null && old.season == w.season && old.episode == w.episode ? old.subtitle : null),
        subDelay: w.subtitle != null ? w.subDelay : (old != null && old.season == w.season && old.episode == w.episode ? old.subDelay : 0),
        marks: marks,
        server: w.server ?? old?.server,
      );
    }
    final list = byKey.values.toList()..sort((a, b) => b.updated.compareTo(a.updated));
    _set(list.take(_max).toList());
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {for (final e in entries.value) e.media.key: e.toJson()};

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    final old = entries.value.where((e) => e.media.key == key).firstOrNull;
    final list = entries.value.where((e) => e.media.key != key).toList();
    final w = data == null ? null : _tryParse(data);
    if (w != null) {
      list.add(old == null ? w : combine(old, w));
      list.sort((a, b) => b.updated.compareTo(a.updated));
    }
    _set(list.take(_max).toList());
  }

  static Map<String, dynamic> syncMerge(Map<String, dynamic> mine, Map<String, dynamic> theirs) {
    final a = _tryParse(mine), b = _tryParse(theirs);
    if (a == null || b == null) return b == null ? mine : theirs;
    return combine(a, b).toJson();
  }

  static void _set(List<WatchEntry> list) {
    entries.value = list;
    _prefs?.setString(_key, json.encode([for (final e in list) e.toJson()]));
  }
}
