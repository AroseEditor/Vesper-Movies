import 'media_backend.dart';

enum MediaBrowserDialect {
  jellyfin,
  emby;

  String get id => switch (this) {
    MediaBrowserDialect.jellyfin => 'jellyfin',
    MediaBrowserDialect.emby => 'emby',
  };

  static MediaBrowserDialect fromId(String id) => switch (id) {
    'jellyfin' => MediaBrowserDialect.jellyfin,
    'emby' => MediaBrowserDialect.emby,
    _ => throw ArgumentError('Unknown MediaBrowserDialect id: $id'),
  };

  static MediaBrowserDialect fromIdOrJellyfin(Object? id) => switch (id) {
    'emby' => MediaBrowserDialect.emby,
    _ => MediaBrowserDialect.jellyfin,
  };

  MediaBackend get backend => switch (this) {
    MediaBrowserDialect.jellyfin => MediaBackend.jellyfin,
    MediaBrowserDialect.emby => MediaBackend.emby,
  };

  String get productName => switch (this) {
    MediaBrowserDialect.jellyfin => 'Jellyfin',
    MediaBrowserDialect.emby => 'Emby',
  };

  String get exampleBaseUrl => switch (this) {
    MediaBrowserDialect.jellyfin => 'https://jellyfin.example.com',
    MediaBrowserDialect.emby => 'https://emby.example.com',
  };

  String get lanDiscoveryMessage => switch (this) {
    MediaBrowserDialect.jellyfin => 'who is JellyfinServer?',
    MediaBrowserDialect.emby => 'who is EmbyServer?',
  };

  List<int> get httpsPortGuesses => switch (this) {
    MediaBrowserDialect.jellyfin => const [8096],
    MediaBrowserDialect.emby => const [8920, 8096],
  };

  String get tokenQueryParam => switch (this) {
    MediaBrowserDialect.jellyfin => 'ApiKey',
    MediaBrowserDialect.emby => 'api_key',
  };

  String get webSocketPath => switch (this) {
    MediaBrowserDialect.jellyfin => '/socket',
    MediaBrowserDialect.emby => '/embywebsocket',
  };

  bool get requiresSessionCapabilitiesForLibraryEvents => this == MediaBrowserDialect.emby;

  bool get supportsQuickConnect => this == MediaBrowserDialect.jellyfin;

  bool get supportsTrickplay => this == MediaBrowserDialect.jellyfin;

  bool get supportsMediaSegments => this == MediaBrowserDialect.jellyfin;

  bool get rotatesDisabledTranscodeCodecs => this == MediaBrowserDialect.jellyfin;

  bool get requiresMpegTsForLiveTv => this == MediaBrowserDialect.emby;

  bool get supportsLyrics => this == MediaBrowserDialect.jellyfin;

  bool get supportsAggregateItemFilters => this == MediaBrowserDialect.jellyfin;

  bool get supportsContinueWatchingRemoval => this == MediaBrowserDialect.emby;

  bool get metadataWritesUseNamePairLists => this == MediaBrowserDialect.emby;

  bool get supportsGlobalNextUp => this == MediaBrowserDialect.jellyfin;

  bool get supportsNextUpRewatching => this == MediaBrowserDialect.jellyfin;

  bool get resumeReturnsOnlyStartedItems => this == MediaBrowserDialect.jellyfin;

  bool get requiresPlaySessionId => this == MediaBrowserDialect.emby;

  bool get persistsTrackSelectionsViaAccountFlags => this == MediaBrowserDialect.jellyfin;

  bool get playlistsFilterByMediaType => this == MediaBrowserDialect.jellyfin;

  bool get searchesPeopleThroughItems => this == MediaBrowserDialect.emby;

  bool get searchesMovieLibrariesByMediaType => this == MediaBrowserDialect.emby;

  bool get requiresUserScopedItemRoutes => this == MediaBrowserDialect.emby;

  static MediaBrowserDialect? detectFromPublicSystemInfo(Map<String, Object?> json) {
    final productName = json['ProductName'];
    if (productName is String && productName.isNotEmpty) {
      final normalized = productName.toLowerCase();
      if (normalized.contains('jellyfin')) return MediaBrowserDialect.jellyfin;
      if (normalized.contains('emby')) return MediaBrowserDialect.emby;
    }
    if (json.containsKey('RemoteAddresses')) return MediaBrowserDialect.emby;
    return null;
  }
}
