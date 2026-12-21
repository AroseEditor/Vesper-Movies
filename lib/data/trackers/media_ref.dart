import '../anime/anilist.dart' show Anime;
import '../catalog/tmdb.dart' show Media;

enum MediaKind { movie, show, anime }

class MediaRef {
  const MediaRef({
    required this.kind,
    required this.key,
    required this.title,
    this.year,
    this.tmdb,
    this.imdb,
    this.anilist,
    this.mal,
    this.season,
    this.episode,
    this.film = false,
  });

  final MediaKind kind;
  final String key;
  final String title;
  final int? year;
  final int? tmdb;
  final String? imdb;
  final int? anilist;
  final int? mal;
  final int? season;
  final int? episode;
  final bool film;

  String get itemKey => '$key/${season ?? ''}/${episode ?? ''}';

  static String? _imdbOf(Media media) {
    final own = media.addonId;
    return own != null && RegExp(r'^tt\d+$').hasMatch(own) ? own : null;
  }

  static bool known(Media media) => media.anime || media.tmdbKnown || _imdbOf(media) != null;

  static MediaRef? playing(Media media, {Anime? anime, int? season, int? episode}) {
    if (anime == null && media.isAddon) {
      final own = media.addonId!;
      if (!known(media) || (media.isTv && !own.startsWith('tt') && !own.startsWith('tmdb:'))) return null;
    }
    if (anime != null || media.anime) {
      final n = episode ?? (anime?.isMovie ?? !media.isTv ? 1 : null);
      if (n == null) return null;
      return MediaRef(
        kind: MediaKind.anime,
        key: media.key,
        title: anime?.title ?? media.title,
        year: anime?.year ?? int.tryParse(media.year ?? ''),
        anilist: anime?.id ?? media.id,
        mal: anime?.idMal,
        episode: n,
        film: anime?.isMovie ?? false,
      );
    }
    if (media.isTv && (season == null || episode == null)) return null;
    return MediaRef(
      kind: media.isTv ? MediaKind.show : MediaKind.movie,
      key: media.key,
      title: media.title,
      year: int.tryParse(media.year ?? ''),
      tmdb: media.tmdbKnown ? media.id : null,
      imdb: _imdbOf(media),
      season: media.isTv ? season : null,
      episode: media.isTv ? episode : null,
    );
  }

  static MediaRef whole(Media media) => MediaRef(
    kind: media.anime ? MediaKind.anime : (media.isTv ? MediaKind.show : MediaKind.movie),
    key: media.key,
    title: media.title,
    year: int.tryParse(media.year ?? ''),
    tmdb: media.anime || !media.tmdbKnown ? null : media.id,
    imdb: media.anime ? null : _imdbOf(media),
    anilist: media.anime ? media.id : null,
  );

  Map<String, dynamic> toJson() => {
    'k': kind.name,
    'key': key,
    't': title,
    'y': ?year,
    'tmdb': ?tmdb,
    'imdb': ?imdb,
    'al': ?anilist,
    'mal': ?mal,
    's': ?season,
    'e': ?episode,
    if (film) 'f': true,
  };

  static MediaRef? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      int? i(String k) => (j[k] as num?)?.toInt();
      return MediaRef(
        kind: MediaKind.values.byName(j['k'] as String),
        key: j['key'] as String,
        title: '${j['t'] ?? ''}',
        year: i('y'),
        tmdb: i('tmdb'),
        imdb: j['imdb'] is String ? j['imdb'] as String : null,
        anilist: i('al'),
        mal: i('mal'),
        season: i('s'),
        episode: i('e'),
        film: j['f'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
