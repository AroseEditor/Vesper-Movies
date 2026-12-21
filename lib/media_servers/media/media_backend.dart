import '../../core/logs/app_logger.dart';
import 'media_browser_dialect.dart';

enum MediaBackend {
  plex,
  jellyfin,
  emby;

  String get id => switch (this) {
    MediaBackend.plex => 'plex',
    MediaBackend.jellyfin => 'jellyfin',
    MediaBackend.emby => 'emby',
  };

  static MediaBackend fromId(String id) => switch (id) {
    'plex' => MediaBackend.plex,
    'jellyfin' => MediaBackend.jellyfin,
    'emby' => MediaBackend.emby,
    _ => throw ArgumentError('Unknown MediaBackend id: $id'),
  };

  static MediaBackend fromString(String? id) {
    if (id != null && id != 'plex' && id != 'jellyfin' && id != 'emby') {
      appLogger.w('Unknown MediaBackend id "$id"; defaulting to plex');
    }
    return switch (id) {
      'jellyfin' => MediaBackend.jellyfin,
      'emby' => MediaBackend.emby,
      _ => MediaBackend.plex,
    };
  }

  bool get usesMediaBrowserApi => dialect != null;

  MediaBrowserDialect? get dialect => switch (this) {
    MediaBackend.plex => null,
    MediaBackend.jellyfin => MediaBrowserDialect.jellyfin,
    MediaBackend.emby => MediaBrowserDialect.emby,
  };
}
