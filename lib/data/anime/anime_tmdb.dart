
import 'dart:async';
import 'dart:convert';

import '../catalog/tmdb_key.dart';
import 'anilist.dart';

class TmdbSpot {
  const TmdbSpot({required this.tmdbId, required this.movie, this.season, this.episode, required this.how});

  final int tmdbId;
  final bool movie;
  final int? season;
  final int? episode;

  final String how;

  @override
  String toString() => movie ? 'tmdb movie $tmdbId ($how)' : 'tmdb tv $tmdbId S${season}E$episode ($how)';
}

class TmdbSeason {
  const TmdbSeason(this.number, this.episodeCount, this.airDate);
  final int number;
  final int episodeCount;
  final DateTime? airDate;
}

class TmdbEpisode {
  const TmdbEpisode(this.number, this.airDate);
  final int number;
  final DateTime? airDate;
}

abstract final class AnimeTmdb {
  static final _found = <String, Future<TmdbSpot?>>{};

  static Future<TmdbSpot?> find(Anime a, int n) => _found['${a.id}/$n'] ??= _find(a, n).catchError((Object _) {
    _found.remove('${a.id}/$n');
    return null;
  });

  static Future<TmdbSpot?> _find(Anime a, int n) async {
    final x = await AnimeExtras.of(a.id);
    if (a.format == 'MOVIE') {
      final id = await _movieId(a, x);
      return id == null ? null : TmdbSpot(tmdbId: id, movie: true, how: 'film');
    }
    final show = await _showId(a, x);
    if (show == null) return null;
    final seasons = await _seasons(show);
    if (seasons.isEmpty) return null;
    final ep = x.episodes[n];
    final regular = seasons.where((s) => s.number > 0).toList();

    final aired = ep?.aired;
    if (aired != null) {
      final sameDay = [
        for (final e in x.episodes.values)
          if (e.aired != null && _days(e.aired!, aired) == 0) e.number,
      ]..sort();
      final index = sameDay.indexOf(n).clamp(0, 1 << 20);
      for (final s in seasonsToSearch(seasons, aired)) {
        final hit = byAirDate(await _episodes(show, s.number), aired, index: index);
        if (hit != null) return TmdbSpot(tmdbId: show, movie: false, season: s.number, episode: hit, how: 'air date');
      }
    }

    final ts = ep?.tvdbSeason, te = ep?.tvdbEpisode;
    if (ts != null && te != null && ts > 0) {
      final s = regular.where((s) => s.number == ts).firstOrNull;
      if (s != null && te <= s.episodeCount) {
        final there = nth(await _episodes(show, ts), te);
        if (aired == null || there?.airDate == null || _days(there!.airDate!, aired).abs() <= 7) {
          return TmdbSpot(tmdbId: show, movie: false, season: ts, episode: there?.number ?? te, how: 'tvdb numbers');
        }
      }
    }

    final first = x.episodes[1]?.absolute;
    final absolute = ep?.absolute ?? (first != null ? first + n - 1 : null);
    if (absolute != null) {
      final spot = walk(regular, absolute);
      if (spot != null) return TmdbSpot(tmdbId: show, movie: false, season: spot.$1, episode: await _numbered(show, spot), how: 'absolute');
    }

    if (first == null || first == 1) {
      final spot = walk(regular, n);
      if (spot != null) return TmdbSpot(tmdbId: show, movie: false, season: spot.$1, episode: await _numbered(show, spot), how: 'own number');
    }
    return null;
  }

  static Future<int> _numbered(int show, (int, int) spot) async => nth(await _episodes(show, spot.$1), spot.$2)?.number ?? spot.$2;


  static int _days(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  static List<TmdbSeason> seasonsToSearch(List<TmdbSeason> seasons, DateTime aired) {
    final regular = seasons.where((s) => s.number > 0).toList()..sort((a, b) => a.number.compareTo(b.number));
    var at = -1;
    for (var i = 0; i < regular.length; i++) {
      final d = regular[i].airDate;
      if (d != null && _days(d, aired) >= -1) at = i;
    }
    final out = <TmdbSeason>[];
    void add(int i) {
      if (i >= 0 && i < regular.length && !out.contains(regular[i])) out.add(regular[i]);
    }

    if (at >= 0) {
      add(at);
      add(at - 1);
      add(at + 1);
    }
    for (var i = 0; i < regular.length; i++) {
      add(i);
    }
    out.addAll(seasons.where((s) => s.number == 0));
    return out;
  }

  static int? byAirDate(List<TmdbEpisode> episodes, DateTime aired, {int index = 0}) {
    final exact = [
      for (final e in episodes)
        if (e.airDate != null && _days(e.airDate!, aired) == 0) e.number,
    ]..sort();
    if (exact.isNotEmpty) return exact[index.clamp(0, exact.length - 1)];
    final near = [
      for (final e in episodes)
        if (e.airDate != null && _days(e.airDate!, aired).abs() == 1) e.number,
    ]..sort();
    if (near.isNotEmpty) return near[index.clamp(0, near.length - 1)];
    return null;
  }

  static TmdbEpisode? nth(List<TmdbEpisode> episodes, int k) {
    if (k < 1 || k > episodes.length) return null;
    return ([...episodes]..sort((a, b) => a.number.compareTo(b.number)))[k - 1];
  }

  static (int, int)? walk(List<TmdbSeason> seasons, int absolute) {
    if (absolute < 1) return null;
    var left = absolute;
    for (final s in [...seasons.where((s) => s.number > 0)]..sort((a, b) => a.number.compareTo(b.number))) {
      if (s.episodeCount <= 0) continue;
      if (left <= s.episodeCount) return (s.number, left);
      left -= s.episodeCount;
    }
    return null;
  }


  static final _seasonsOf = <int, Future<List<TmdbSeason>>>{};
  static final _episodesOf = <String, Future<List<TmdbEpisode>>>{};

  static Future<Map<String, dynamic>?> _get(String path, [Map<String, String> query = const {}]) async {
    final r = await TmdbKey.get(path, query: query, timeout: const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final j = json.decode(utf8.decode(r.bodyBytes, allowMalformed: true));
    return j is Map<String, dynamic> ? j : null;
  }

  static DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

  static Future<List<TmdbSeason>> _seasons(int show) => _seasonsOf[show] ??= () async {
    final d = await _get('/tv/$show');
    if (d == null) {
      _seasonsOf.remove(show);
      return const <TmdbSeason>[];
    }
    return [
      for (final s in (d['seasons'] as List? ?? const []).whereType<Map>())
        TmdbSeason((s['season_number'] as num?)?.toInt() ?? -1, (s['episode_count'] as num?)?.toInt() ?? 0, _date(s['air_date'])),
    ]..removeWhere((s) => s.number < 0);
  }();

  static Future<List<TmdbEpisode>> _episodes(int show, int season) => _episodesOf['$show/$season'] ??= () async {
    final d = await _get('/tv/$show/season/$season');
    if (d == null) {
      _episodesOf.remove('$show/$season');
      return const <TmdbEpisode>[];
    }
    return [
      for (final e in (d['episodes'] as List? ?? const []).whereType<Map>())
        if (e['episode_number'] is num) TmdbEpisode((e['episode_number'] as num).toInt(), _date(e['air_date'])),
    ];
  }();

  static Future<int?> _showId(Anime a, AnimeExtras x) async {
    final id = x.tmdbId;
    if (id != null && (await _seasons(id)).isNotEmpty) return id;
    for (final (ext, source) in [
      if (x.tvdbId != null) ('${x.tvdbId}', 'tvdb_id'),
      if (x.imdbId != null) (x.imdbId!, 'imdb_id'),
    ]) {
      final d = await _get('/find/$ext', {'external_source': source});
      final hit = (d?['tv_results'] as List?)?.whereType<Map>().firstOrNull?['id'];
      if (hit is num) return hit.toInt();
    }
    return _search(a, tv: true);
  }

  static Future<int?> _movieId(Anime a, AnimeExtras x) async {
    final id = x.tmdbId;
    if (id != null && await _get('/movie/$id') != null) return id;
    if (x.imdbId != null) {
      final d = await _get('/find/${x.imdbId}', {'external_source': 'imdb_id'});
      final hit = (d?['movie_results'] as List?)?.whereType<Map>().firstOrNull?['id'];
      if (hit is num) return hit.toInt();
    }
    return _search(a, tv: false);
  }

  static Future<int?> _search(Anime a, {required bool tv}) async {
    final names = {a.english, a.romaji, ...a.synonyms}.where((s) => s.trim().isNotEmpty).toList();
    for (final name in names.take(3)) {
      final d = await _get(tv ? '/search/tv' : '/search/movie', {'query': name, if (!tv && a.year != null) 'year': '${a.year}'});
      final results = (d?['results'] as List? ?? const []).whereType<Map>().where((r) {
        final genres = (r['genre_ids'] as List? ?? const []).whereType<num>().map((g) => g.toInt());
        return genres.contains(16);
      }).toList();
      final best = pickByName(results, name, tv: tv, year: a.year, country: a.country);
      if (best != null) return best;
    }
    return null;
  }

  static int? pickByName(List<Map> results, String name, {required bool tv, int? year, String? country}) {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    final want = norm(name);
    int? best;
    var bestScore = 0.0;
    for (final r in results) {
      final title = '${(tv ? r['name'] : r['title']) ?? ''}';
      final original = '${(tv ? r['original_name'] : r['original_title']) ?? ''}';
      final got = norm(title), got2 = norm(original);
      var score = got == want || got2 == want ? 1.0 : (got.contains(want) || want.contains(got) ? 0.7 : 0.0);
      if (score == 0) continue;
      final date = DateTime.tryParse('${(tv ? r['first_air_date'] : r['release_date']) ?? ''}');
      if (year != null && date != null && date.year > year + 1) score -= 0.5;
      final countries = (r['origin_country'] as List? ?? const []).map((c) => '$c');
      if (country != null && countries.isNotEmpty && !countries.contains(country)) score -= 0.2;
      if (score > bestScore && r['id'] is num) {
        bestScore = score;
        best = (r['id'] as num).toInt();
      }
    }
    return bestScore >= 0.5 ? best : null;
  }
}
