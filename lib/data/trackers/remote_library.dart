import 'media_ref.dart';

class RemoteTitle {
  RemoteTitle({
    required this.kind,
    required this.at,
    this.tmdb,
    this.imdb,
    this.tvdb,
    this.anilist,
    this.mal,
    this.title = '',
    this.year,
    this.season,
    this.episode,
    this.progress,
    this.runtime,
    this.episodes = const {},
    this.watched = const {},
    this.status,
  });

  final MediaKind kind;

  final DateTime at;
  int? tmdb;
  final String? imdb;
  final int? tvdb;
  int? anilist;
  final int? mal;
  final String title;
  final int? year;

  final int? season;
  final int? episode;

  final double? progress;

  final int? runtime;

  final Set<String> episodes;

  final Map<String, DateTime> watched;

  final String? status;

  DateTime get lastWatched => watched.isEmpty ? at : watched.values.reduce((a, b) => a.isAfter(b) ? a : b);

  String? get key => switch (kind) {
    MediaKind.anime => anilist == null ? null : 'anime/$anilist',
    MediaKind.movie => tmdb == null ? null : 'movie/$tmdb',
    MediaKind.show => tmdb == null ? null : 'tv/$tmdb',
  };
}

class RemoteLibrary {
  RemoteLibrary({this.watchlist = const [], this.history = const [], this.resume = const [], this.listed = const [], this.cursor});

  final List<RemoteTitle> watchlist;
  final List<RemoteTitle> history;
  final List<RemoteTitle> resume;

  final List<RemoteTitle> listed;

  final String? cursor;
}

int? asInt(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

DateTime? asTime(Object? v) => v is String ? DateTime.tryParse(v) : null;

(int, int)? parseEpisode(Object? v) {
  final m = RegExp(r'^S(\d+)E(\d+)$').firstMatch('${v ?? ''}');
  return m == null ? null : (int.parse(m[1]!), int.parse(m[2]!));
}

Set<String> animeEpisodes(int n) => {for (var e = 1; e <= n.clamp(0, 3000); e++) 'S0E$e'};
