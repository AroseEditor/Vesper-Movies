import 'media_server_exceptions.dart';
import 'media_source_info.dart';
import 'media_sort.dart';
import '../services/api_cache.dart';
import '../services/playback_initialization_types.dart';
import '../../core/logs/app_logger.dart';
import '../utils/media_server_http_client.dart' show AbortController, MediaServerResponse, throwIfHttpError;
import '../utils/external_ids.dart';
import '../utils/watch_state_notifier.dart';
import 'artist_discography.dart';
import 'download_resolution.dart';
import 'ids.dart';
import 'library_filter_result.dart';
import 'library_genre.dart';
import 'library_change_event.dart';
import 'library_query.dart';
import 'live_tv_support.dart';
import 'lyrics.dart';
import 'media_backend.dart';
import 'media_file_info.dart';
import 'media_hub.dart';
import '../services/scrub_preview_source.dart';
import 'media_item.dart';
import 'media_kind.dart';
import 'media_library.dart';
import 'media_person.dart';
import 'media_playlist.dart';
import 'playback_report_metadata.dart';
import 'server_capabilities.dart';

const int defaultHubPreviewLimit = 20;

const int defaultPeopleSearchLimit = 20;

typedef CollectionMembership = ({MediaItem collection, List<String> memberIds});


enum HealthStatus { online, offline, authError, accessDenied }

abstract interface class GracefullyCloseable {
  Future<void> closeGracefully({Duration drainTimeout});
}

class HubFetchDiagnostics {
  var _failed = false;
  var _cancelled = false;

  bool get failed => _failed;

  bool get cancelled => _cancelled;

  void recordFailure(Object error) {
    if (error is MediaServerHttpException && error.isCancellation) {
      _cancelled = true;
    } else {
      _failed = true;
    }
  }
}

abstract class MediaServerClient {
  ServerId get serverId;
  String? get serverName;
  MediaBackend get backend;
  ServerCapabilities get capabilities;

  Object get authenticationSessionId;

  void close();

  LibraryEventChannel? createLibraryEventChannel() => null;

  Future<HealthStatus> checkHealth();

  Future<String?> getMachineIdentifier();

  bool get isOfflineMode;
  void setOfflineMode(bool offline);

  ApiCache get cache;

  Future<List<MediaLibrary>> fetchLibraries();

  Future<LibraryPage<MediaItem>> fetchLibraryPagedContent(
    String libraryId, {
    required LibraryQuery query,
    MediaKind? libraryKind,
    AbortController? abort,
  });

  Future<LibraryFilterResult> fetchLibraryFiltersWithValues(String libraryId, {MediaKind? libraryKind});

  Future<List<MediaSort>> fetchSortOptions(String libraryId, {String? libraryType});

  Future<List<LibraryGenre>> fetchLibraryGenres(String libraryId, {required MediaKind libraryKind});

  Future<void> refreshLibraryMetadata(String libraryId);

  Future<void> scanLibrary(String libraryId);

  Future<MediaItem?> fetchItem(String id);

  Future<({MediaItem? item, MediaItem? onDeckEpisode})> fetchItemWithOnDeck(
    String id, {
    void Function(MediaItem item)? onItemReady,
  });

  Future<List<MediaItem>> fetchChildren(String parentId);

  Future<List<MediaItem>> fetchLibraryFolders(String libraryId, {void Function(List<MediaItem> itemsSoFar)? onPage});

  Future<List<MediaItem>> fetchFolderChildren(
    MediaItem folder, {
    String? libraryId,
    String? libraryTitle,
    void Function(List<MediaItem> itemsSoFar)? onPage,
  });

  Future<LibraryPage<MediaItem>> fetchChildrenPage(String parentId, {int? start, int? size, AbortController? abort});

  Future<LibraryPage<MediaItem>> fetchPlayableDescendantsPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  });

  Future<List<MediaItem>> fetchPlayableDescendants(String parentId);

  Future<List<MediaItem>?> fetchClientSideEpisodeQueue(String seriesId);

  Future<List<MediaItem>> fetchArtistAlbums(MediaItem artist);

  Future<List<ArtistDiscographyGroup>> fetchArtistDiscography(MediaItem artist);

  Future<List<MediaItem>> fetchAlbumTracks(String albumId);

  Future<List<MediaItem>> fetchInstantMix(String itemId, {int limit = 100});

  Future<Lyrics?> fetchLyrics(MediaItem track);

  Future<List<MediaItem>> searchItems(
    String query, {
    int limit = 100,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  });

  Future<List<MediaPerson>> searchPeople(
    String query, {
    int limit = defaultPeopleSearchLimit,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  });

  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}});

  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  });

  Future<List<MediaHub>> fetchLibraryHubs(
    String libraryId, {
    required String libraryName,
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    MediaKind? libraryKind,
    HubFetchDiagnostics? diagnostics,
  });

  Future<List<MediaHub>> fetchRelatedHubs(String id, {int count = 10});

  Future<List<MediaItem>> fetchExtras(String id);

  Future<LibraryPage<MediaItem>> fetchPersonMediaPage(String personId, {int? start, int? size, AbortController? abort});

  Future<MediaPersonDetails> fetchPersonDetails(String personId, {AbortController? abort});

  Future<List<MediaItem>> fetchMoreHubItems(String hubId, {int? limit});

  Future<LibraryPage<MediaItem>> fetchMoreHubItemsPage(String hubId, {int? start, int? size, AbortController? abort});

  Future<void> markWatched(MediaItem item);

  Future<void> markUnwatched(MediaItem item);

  Future<void> removeFromContinueWatching(MediaItem item);

  Future<void> rate(MediaItem item, double rating);

  Future<void> setFavorite(MediaItem item, bool isFavorite);

  Future<LibraryPage<MediaPlaylist>> fetchPlaylistsPage({
    String playlistType = 'video',
    bool? smart,
    int? start,
    int? size,
    AbortController? abort,
  });

  Future<MediaPlaylist?> fetchPlaylistMetadata(String id);

  Future<LibraryPage<MediaItem>> fetchPlaylistPage(String id, {int? start, int? size, AbortController? abort});

  Future<MediaPlaylist?> createPlaylist({required String title, required List<MediaItem> items});

  Future<bool> addToPlaylist({required String playlistId, required List<MediaItem> items});

  Future<bool> deletePlaylist(MediaPlaylist playlist);

  Future<bool> movePlaylistItem({
    required String playlistId,
    required MediaItem item,
    required int newIndex,
    required MediaItem? afterItem,
  });

  Future<bool> removeFromPlaylist({required String playlistId, required MediaItem item});

  Future<LibraryPage<MediaItem>> fetchCollectionsPage(
    String libraryId, {
    int? start,
    int? size,
    AbortController? abort,
  });

  Future<LibraryPage<MediaItem>> fetchCollectionPage(
    String collectionId, {
    int? start,
    int? size,
    AbortController? abort,
    String? libraryId,
    String? libraryTitle,
  });

  Future<List<CollectionMembership>> fetchCollectionMemberships(Set<String> itemIds, {AbortController? abort});

  Future<String?> createCollection({
    required String libraryId,
    required String title,
    required List<MediaItem> items,
    MediaKind? itemKind,
  });

  Future<bool> addToCollection({required String collectionId, required List<MediaItem> items});

  Future<bool> removeFromCollection({required String collectionId, required MediaItem item});

  Future<bool> deleteCollection(MediaItem collection);

  Future<bool> deleteMediaItem(MediaItem item);

  Future<MediaFileInfo?> getFileInfo(MediaItem item);

  String thumbnailUrl(String? path, {int? width, int? height, bool cover = true});

  String externalImageUrl(String url, {int? width, int? height, bool cover = true});

  Map<String, String> get streamHeaders;

  Future<ExternalIds> fetchExternalIds(String itemId);

  Future<List<MediaItem>?> findByExternalIds(
    ExternalIds ids, {
    required MediaKind kind,
    List<String> titles = const [],
    int? year,
    String? plexGuid,
    ExternalSeasonRef? season,
  });

  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  });

  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  });

  Future<MediaSourceInfo?> fetchCachedMediaSourceInfo(
    String itemId, {
    int mediaIndex = 0,
    String? mediaSourceId,
    String? preferredVersionSignature,
  });

  Future<ScrubPreviewSource?> createScrubPreviewSource({required MediaItem item, required MediaSourceInfo mediaSource});

  double get watchedThreshold;

  bool get marksWatchedOnPlaybackStopped;

  Future<void> reportPlaybackStarted({
    required String itemId,
    required Duration position,
    Duration? duration,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  });

  Future<void> reportPlaybackProgress({
    required String itemId,
    required Duration position,
    required Duration duration,
    bool isPaused = false,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  });

  Future<void> reportPlaybackStopped({
    required String itemId,
    required Duration position,
    Duration? duration,
    String? playSessionId,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    PlaybackReportMetadata report = const PlaybackReportMetadata.live(),
  });

  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options);

  LiveTvSupport get liveTv;

  Future<DownloadResolution> resolveDownload(MediaItem item, {int mediaIndex = 0, String? mediaSourceId});

  Future<MediaItem> stampLibrary(MediaItem item);

  List<DownloadArtworkSpec> resolveDownloadArtwork(MediaItem item);

  Future<ExternalPlaybackTarget?> resolveExternalPlayback(
    MediaItem item, {
    int mediaIndex = 0,
    String? mediaSourceId,
    Duration? position,
  });
}

abstract interface class ScopedMediaServerClient {
  String get scopedServerId;
}

extension MediaServerClientScope on MediaServerClient {
  String get cacheServerId => switch (this) {
    ScopedMediaServerClient(:final scopedServerId) => scopedServerId,
    _ => serverId,
  };

  Future<void> markWatchedFromPlaybackStop(MediaItem item) async {
    final performedExplicitMark = !marksWatchedOnPlaybackStopped;
    if (performedExplicitMark) {
      await markWatched(item);
    }
    WatchStateNotifier().notifyWatched(
      item: item,
      isNowWatched: true,
      cacheServerId: cacheServerId,
      serverAcknowledged: performedExplicitMark,
    );
  }

  WatchPatchId? notifyWatchedFromPlaybackSession(MediaItem item) {
    return WatchStateNotifier().notifyWatched(
      item: item,
      isNowWatched: true,
      cacheServerId: cacheServerId,
      serverAcknowledged: false,
    );
  }
}

extension MediaServerClientLiveTv on MediaServerClient {
  LiveTvDvrSupport? get liveTvDvr => capabilities.liveTvDvr ? liveTv.dvr : null;
}

abstract interface class SeasonEpisodePagingClient {
  Future<LibraryPage<MediaItem>> fetchSeasonEpisodesPage(
    String seriesId,
    String seasonId, {
    int? start,
    int? size,
    AbortController? abort,
  });
}

abstract interface class MediaDeletionPermissionClient {
  Future<bool?> fetchDeletePermission(MediaItem item);
}

const Duration playbackMetadataCacheFreshness = Duration(minutes: 5);

mixin MediaServerCacheMixin implements MediaServerClient {
  Future<T?> fetchWithCacheFallback<T>({
    required String cacheKey,
    required Future<MediaServerResponse> Function() networkCall,
    required T? Function(dynamic cachedData) parseCache,
    required T? Function(MediaServerResponse response) parseResponse,
    bool Function(Object error)? shouldFallback,
    bool cacheResponse = true,
    ServerId? cacheScope,
  }) async {
    final scope = cacheScope ?? ServerId(cacheServerId);
    if (isOfflineMode) {
      final cached = await cache.get(scope, cacheKey);
      if (cached != null) return parseCache(cached);
      return null;
    }
    try {
      final response = await networkCall();
      throwIfHttpError(response);
      final parsed = parseResponse(response);
      if (cacheResponse) {
        await _putCacheResponse(scope, cacheKey, response.data);
      }
      return parsed;
    } catch (e) {
      if (shouldFallback != null && !shouldFallback(e)) rethrow;
      appLogger.w('Network request failed for $cacheKey, trying cache', error: e);
      final cached = await cache.get(scope, cacheKey);
      if (cached != null) return parseCache(cached);
      rethrow;
    }
  }

  Future<T?> fetchWithCacheFirst<T>({
    required ServerId cacheScope,
    required String cacheKey,
    required Future<MediaServerResponse> Function() networkCall,
    required T? Function(dynamic cachedData) parseCache,
    required T? Function(MediaServerResponse response) parseResponse,
    bool cacheResponse = true,
  }) async {
    final cached = await cache.get(cacheScope, cacheKey);
    if (cached != null) return parseCache(cached);
    if (isOfflineMode) return null;
    final response = await networkCall();
    throwIfHttpError(response);
    final parsed = parseResponse(response);
    if (cacheResponse) {
      await _putCacheResponse(cacheScope, cacheKey, response.data);
    }
    return parsed;
  }

  Future<void> _putCacheResponse(ServerId cacheScope, String cacheKey, dynamic data) async {
    try {
      if (data is Map<String, dynamic>) {
        await cache.put(cacheScope, cacheKey, data);
      } else if (data != null) {
        appLogger.w('Unexpected response type for $cacheKey: ${data.runtimeType}');
      }
    } catch (e, st) {
      appLogger.w('Cache write failed for $cacheKey', error: e, stackTrace: st);
    }
  }
}
