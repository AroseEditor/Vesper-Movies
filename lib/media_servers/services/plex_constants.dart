import '../media/media_kind.dart';

class PlexStreamType {
  static const int video = 1;
  static const int audio = 2;
  static const int subtitle = 3;
  static const int lyrics = 4;
}

class PlexMetadataType {
  static const int movie = 1;
  static const int show = 2;
  static const int season = 3;
  static const int episode = 4;
  static const int artist = 8;
  static const int album = 9;
  static const int track = 10;

  static const String videoCsv = '1,2,3,4';

  static int? forKind(MediaKind? kind) => switch (kind) {
    MediaKind.movie => movie,
    MediaKind.show => show,
    MediaKind.season => season,
    MediaKind.episode => episode,
    MediaKind.artist => artist,
    MediaKind.album => album,
    MediaKind.track => track,
    _ => null,
  };

  static MediaKind? kindFor(int? type) => switch (type) {
    movie => MediaKind.movie,
    show => MediaKind.show,
    season => MediaKind.season,
    episode => MediaKind.episode,
    artist => MediaKind.artist,
    album => MediaKind.album,
    track => MediaKind.track,
    _ => null,
  };
}
