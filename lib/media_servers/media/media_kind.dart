import '../support/strings.dart';

enum MediaKind {
  movie,
  show,
  season,
  episode,
  artist,
  album,
  track,
  collection,
  playlist,
  clip,
  photo,

  folder,
  unknown;

  bool get isVideo => this == movie || this == episode || this == clip;

  bool get isMusic => this == artist || this == album || this == track;

  bool get isPlayable => isVideo || this == track;

  bool get hasFileInfo => this == movie || this == episode || this == track || this == clip;

  bool get usesLeafWatchCounts => switch (this) {
    show || season || artist || album || collection || playlist || folder => true,
    movie || episode || track || clip || photo || unknown => false,
  };

  String get id => switch (this) {
    MediaKind.movie => 'movie',
    MediaKind.show => 'show',
    MediaKind.season => 'season',
    MediaKind.episode => 'episode',
    MediaKind.artist => 'artist',
    MediaKind.album => 'album',
    MediaKind.track => 'track',
    MediaKind.collection => 'collection',
    MediaKind.playlist => 'playlist',
    MediaKind.clip => 'clip',
    MediaKind.photo => 'photo',
    MediaKind.folder => 'folder',
    MediaKind.unknown => 'unknown',
  };

  String get label => switch (this) {
    MediaKind.movie => t.common.mediaKind.movie,
    MediaKind.show => t.common.mediaKind.show,
    MediaKind.season => t.common.mediaKind.season,
    MediaKind.episode => t.common.mediaKind.episode,
    MediaKind.artist => t.common.mediaKind.artist,
    MediaKind.album => t.common.mediaKind.album,
    MediaKind.track => t.common.mediaKind.track,
    MediaKind.collection => t.common.mediaKind.collection,
    MediaKind.playlist => t.common.mediaKind.playlist,
    MediaKind.clip => t.common.mediaKind.clip,
    MediaKind.photo => t.common.mediaKind.photo,
    MediaKind.folder => t.common.mediaKind.folder,
    MediaKind.unknown => t.common.unknown,
  };

  static MediaKind fromString(String? raw) {
    if (raw == null) return MediaKind.unknown;
    return switch (raw.toLowerCase()) {
      'movie' => MediaKind.movie,
      'show' || 'series' => MediaKind.show,
      'season' => MediaKind.season,
      'episode' => MediaKind.episode,
      'artist' || 'musicartist' => MediaKind.artist,
      'album' || 'musicalbum' => MediaKind.album,
      'track' || 'audio' => MediaKind.track,
      'collection' || 'boxset' => MediaKind.collection,
      'playlist' => MediaKind.playlist,
      'clip' || 'trailer' || 'video' || 'musicvideo' => MediaKind.clip,
      'photo' => MediaKind.photo,
      'folder' || 'collectionfolder' => MediaKind.folder,
      _ => MediaKind.unknown,
    };
  }
}
