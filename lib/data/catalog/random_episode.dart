import 'dart:math' as math;

import 'tmdb.dart';

Future<(Season, T)?> randomEpisode<T>(
  List<Season> seasons,
  Future<List<T>> Function(int season) episodes,
  bool Function(T episode) out, {
  math.Random? random,
}) async {
  final rng = random ?? math.Random();
  final left = [for (final s in seasons) if (s.episodes > 0) s];
  final lists = <int, List<T>>{};
  for (var tries = 0; tries < 24 && left.isNotEmpty; tries++) {
    final total = left.fold<int>(0, (n, s) => n + s.episodes);
    var at = rng.nextInt(total);
    var season = left.last;
    for (final s in left) {
      if (at < s.episodes) {
        season = s;
        break;
      }
      at -= s.episodes;
    }
    final l = lists[season.number] ??= await episodes(season.number);
    if (!l.any(out)) {
      left.remove(season);
      continue;
    }
    final e = l[rng.nextInt(l.length)];
    if (out(e)) return (season, e);
  }
  for (final s in left..shuffle(rng)) {
    final aired = [for (final e in lists[s.number] ??= await episodes(s.number)) if (out(e)) e];
    if (aired.isNotEmpty) return (s, aired[rng.nextInt(aired.length)]);
  }
  return null;
}
