import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../models/connection.dart';
import '../media/chapter_marker_classifier.dart';
import '../media/account_preferences.dart';
import '../media/artist_discography.dart';
import '../media/episode_collection.dart';
import '../media/library_filter_result.dart';
import '../media/library_genre.dart';
import '../media/library_query.dart';
import 'favorite_channels_repository.dart';
import 'live_session_tracker.dart';
import 'file_info_parser.dart';
import 'library_query_translator.dart';
import '../media/media_filter.dart';
import '../media/live_tv_support.dart';
import '../media/lyrics.dart';
import '../media/media_backend.dart';
import '../media/media_browser_dialect.dart';
import '../media/library_change_event.dart';
import 'library_events/library_event_socket.dart';
import 'library_events/media_browser_library_event_socket.dart';
import '../media/media_file_info.dart';
import '../media/media_hub.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../media/media_library.dart';
import '../media/media_playlist.dart';
import '../media/media_person.dart';
import '../media/ids.dart';
import '../media/media_server_client.dart';
import '../media/playback_report_metadata.dart';
import '../media/server_capabilities.dart';
import '../models/audio_quality_preset.dart';
import '../models/jellyfin/jellyfin_account_preferences.dart';
import '../models/jellyfin/jellyfin_display_preferences.dart';
import '../models/livetv_capture_buffer.dart';
import '../models/livetv_channel.dart';
import '../models/livetv_program.dart';
import '../models/livetv_dvr.dart';
import '../models/media_grab_operation.dart';
import '../models/media_subscription.dart';
import '../models/transcode_quality_preset.dart';
import '../media/media_source_info.dart';
import '../media/media_sort.dart';
import '../media/media_version.dart';
import '../../core/logs/app_logger.dart';
import '../utils/device_identity.dart';
import '../utils/failover_http_client.dart';
import '../utils/media_server_retry.dart';
import '../utils/future_extensions.dart';
import '../utils/media_server_timeouts.dart';
import '../utils/log_redaction_manager.dart';
import '../utils/external_ids.dart';
import '../utils/media_server_http_client.dart';
import '../utils/resolution_label.dart';
import '../utils/search_relevance.dart';
import '../utils/track_label_builder.dart';
import '../media/media_server_exceptions.dart';
import '../support/strings.dart';
import '../utils/json_utils.dart';
import '../utils/jellyfin_time.dart';
import 'jellyfin_auth_header.dart';
import 'jellyfin_endpoint_discovery.dart';
import '../media/download_resolution.dart';
import 'api_cache.dart';
import 'bif_thumbnail_service.dart';
import 'download_artwork_helpers.dart';
import 'jellyfin_api_cache.dart';
import 'jellyfin_mappers.dart';
import 'jellyfin_media_info_mapper.dart';
import 'jellyfin_playback_bundle.dart';
import 'jellyfin_playback_urls.dart';
import 'jellyfin_trickplay_service.dart';
import 'media_browser_paths.dart';
import 'playback_initialization_types.dart';
import 'scrub_preview_source.dart';
import 'settings_service.dart' show SpecialsOrdering;
import 'subtitle_preference.dart';
import 'track_selection_service.dart';
import 'video_decode_capabilities.dart';
import '../support/mpv.dart';
import '../utils/codec_utils.dart';

part 'jellyfin_client/parts/account_preferences.dart';
part 'jellyfin_client/parts/browse.dart';
part 'jellyfin_client/parts/music.dart';
part 'jellyfin_client/parts/playback.dart';
part 'jellyfin_client/parts/watch_state.dart';
part 'jellyfin_client/parts/playlists.dart';
part 'jellyfin_client/parts/collections.dart';
part 'jellyfin_client/parts/file_info.dart';
part 'jellyfin_client/parts/live_tv.dart';
part 'jellyfin_client/parts/live_tv_dvr.dart';
part 'jellyfin_client/parts/images_downloads.dart';
part 'jellyfin_client/parts/metadata_edit.dart';

mixin _JellyfinClientInternals on MediaServerCacheMixin {
  JellyfinConnection get connection;
  MediaBrowserDialect get dialect;
  MediaBrowserPaths get paths;
  FailoverHttpClient get _http;

  bool _rewatchingInNextUp = false;

  bool get sendNextUpRewatching => _rewatchingInNextUp && dialect.supportsNextUpRewatching;

  MediaItem? _mapItem(Map<String, dynamic> json);
  List<MediaItem> _mapItems(Iterable<Map<String, dynamic>> items);
  String? _absolutizeImagePath(String? path);

  Future<List<String>> _fetchFilterFacet(String endpoint, String? libraryId);
  Future<JellyfinPlaybackBundle?> fetchPlaybackBundle(
    String itemId, {
    int sourceIndex = 0,
    String? sourceId,
    String? preferredSignature,
  });
  String buildDirectStreamUrl(
    String itemId, {
    String? container,
    String? mediaSourceId,
    String? playSessionId,
    String? liveStreamId,
    int? audioStreamIndex,
    bool containerExtension = false,
  });
  String buildAudioDirectStreamUrl(
    String itemId, {
    String? container,
    String? mediaSourceId,
    bool containerExtension = false,
  });
  Future<Map<String, dynamic>> getPlaybackInfo(
    String itemId, {
    int? maxStreamingBitrate = 100_000_000,
    String? mediaSourceId,
    String? liveStreamId,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    bool isLiveTv,
    bool audioProfile,
    bool burnSubtitles,
  });
  String _withApiKey(String urlOrPath);

  Future<List<Map<String, dynamic>>> _safeFetchItemsArray(String path, Map<String, dynamic> queryParameters);

  static const _embyWithheldRowFields = [
    'ProductionYear',
    'OfficialRating',
    'PremiereDate',
    'DateCreated',
    'UserDataLastPlayedDate',
  ];

  static const _embyAlternateMediaSourcesField = 'AlternateMediaSources';

  String _withDialectRowFields(String fields) {
    if (dialect != MediaBrowserDialect.emby) return fields;
    final present = fields.split(',').map((field) => field.trim()).toSet();
    final missing = [
      ..._embyWithheldRowFields.where((field) => !present.contains(field)),
      if (present.contains('MediaSources') && !present.contains(_embyAlternateMediaSourcesField))
        _embyAlternateMediaSourcesField,
    ];
    return missing.isEmpty ? fields : '$fields,${missing.join(',')}';
  }

  String get _browseFields => _withDialectRowFields(_baseBrowseFields);
  String get _hubRowFields => _withDialectRowFields(_baseHubRowFields);
  String get _episodeRowFields => _withDialectRowFields(_baseEpisodeRowFields);
  String get _folderBrowseFields => _withDialectRowFields(_baseFolderBrowseFields);
  String get _folderRowFields => _withDialectRowFields(_baseFolderRowFields);
  String get _musicAlbumRowFields => _withDialectRowFields(_baseMusicAlbumRowFields);
  String get _musicTrackRowFields => _withDialectRowFields(_baseMusicTrackRowFields);
  String get _queueFields => _withDialectRowFields(_baseQueueFields);
}

class JellyfinClient
    with
        MediaServerCacheMixin,
        _JellyfinClientInternals,
        _JellyfinAccountPreferencesMethods,
        _JellyfinBrowseMethods,
        _JellyfinMusicMethods,
        _JellyfinPlaybackMethods,
        _JellyfinWatchStateMethods,
        _JellyfinPlaylistMethods,
        _JellyfinCollectionMethods,
        _JellyfinFileInfoMethods,
        _JellyfinLiveTvMethods,
        _JellyfinImageDownloadMethods,
        _JellyfinMetadataEditMethods
    implements
        MediaServerClient,
        SeasonEpisodePagingClient,
        MediaDeletionPermissionClient,
        ScopedMediaServerClient,
        GracefullyCloseable {
  JellyfinClient._({
    required JellyfinConnection connection,
    required FailoverHttpClient http,
    FavoriteChannelsRepository? favoritesRepository,
  }) : _connection = connection,
       _http = http,
       _favoritesRepository = favoritesRepository ?? const SharedPreferencesFavoriteChannelsRepository(),
       _paths = MediaBrowserPaths(dialect: connection.dialect, userId: connection.userId);

  static Future<JellyfinClient> create(
    JellyfinConnection connection, {
    FavoriteChannelsRepository? favoritesRepository,
    void Function()? onAllEndpointsExhausted,
  }) async {
    _registerConnectionDiagnostics(connection);
    final endpointDiscovery = JellyfinEndpointDiscovery(dialect: connection.dialect);
    String version = '1.0';
    try {
      final pkg = await PackageInfo.fromPlatform();
      if (pkg.version.isNotEmpty) version = pkg.version;
    } catch (_) {
    }
    final identity = await DeviceIdentityService.resolve();
    final authHeader = buildJellyfinAuthHeader(
      clientName: jellyfinClientName(identity),
      clientVersion: version,
      deviceName: jellyfinDeviceName(identity),
      deviceId: connection.deviceId,
      accessToken: connection.accessToken,
    );
    final headers = {
      'Authorization': authHeader,
      'X-Emby-Token': connection.accessToken,
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
    late JellyfinClient client;
    final http = FailoverHttpClient(
      baseUrl: connection.baseUrl,
      defaultHeaders: headers,
      logLabel: 'Jellyfin',
      prioritizedEndpoints: connection.baseUrls,
      onEndpointSwitch: (newBaseUrl, {required persist}) => client._handleEndpointSwitch(newBaseUrl, persist: persist),
      onAllEndpointsExhausted: onAllEndpointsExhausted,
      validateCandidate: (candidateBaseUrl, abort) async =>
          (await endpointDiscovery.probe(candidateBaseUrl, abort: abort)).machineId == connection.serverMachineId,
    );
    client = JellyfinClient._(connection: connection, http: http, favoritesRepository: favoritesRepository);
    return client;
  }

  @visibleForTesting
  static JellyfinClient forTesting({
    required JellyfinConnection connection,
    required http.Client httpClient,
    http.Client Function()? endpointProbeHttpClientFactory,
    FavoriteChannelsRepository? favoritesRepository,
    void Function()? onAllEndpointsExhausted,
  }) {
    _registerConnectionDiagnostics(connection);
    final endpointDiscovery = JellyfinEndpointDiscovery(
      dialect: connection.dialect,
      testHttpClientFactory: endpointProbeHttpClientFactory,
    );
    late JellyfinClient client;
    final mediaHttp = FailoverHttpClient(
      baseUrl: connection.baseUrl,
      defaultHeaders: {'X-Emby-Token': connection.accessToken, 'Accept': 'application/json'},
      logLabel: 'Jellyfin',
      prioritizedEndpoints: connection.baseUrls,
      onEndpointSwitch: (newBaseUrl, {required persist}) => client._handleEndpointSwitch(newBaseUrl, persist: persist),
      onAllEndpointsExhausted: onAllEndpointsExhausted,
      validateCandidate: (candidateBaseUrl, abort) async =>
          (await endpointDiscovery.probe(candidateBaseUrl, abort: abort)).machineId == connection.serverMachineId,
      client: httpClient,
    );
    client = JellyfinClient._(connection: connection, http: mediaHttp, favoritesRepository: favoritesRepository);
    return client;
  }

  JellyfinConnection _connection;
  @override
  JellyfinConnection get connection => _connection;

  @override
  MediaBrowserDialect get dialect => _connection.dialect;

  @override
  MediaBrowserPaths get paths => _paths;
  final MediaBrowserPaths _paths;

  @override
  final FailoverHttpClient _http;
  final FavoriteChannelsRepository _favoritesRepository;
  bool _offlineMode = false;

  FutureOr<void> Function(JellyfinConnection connection)? onConnectionUpdated;

  static void _registerConnectionDiagnostics(JellyfinConnection connection) {
    LogRedactionManager.registerToken(connection.accessToken);
    for (final baseUrl in connection.baseUrls) {
      LogRedactionManager.registerServerUrl(baseUrl);
    }
  }

  Future<void> _handleEndpointSwitch(String newBaseUrl, {required bool persist}) async {
    LogRedactionManager.registerServerUrl(newBaseUrl);
    final changed = connection.baseUrl != newBaseUrl;
    if (changed) {
      appLogger.i('Applying Jellyfin endpoint switch');
      _http.baseUrl = newBaseUrl;
      _connection = _connection.copyWith(baseUrl: newBaseUrl);
    }

    if (persist) {
      await onConnectionUpdated?.call(_connection);
    }
  }

  @visibleForTesting
  Map<String, String> get defaultHeadersForTesting => Map.unmodifiable(_http.defaultHeaders);

  JellyfinImageAbsolutizer get _absolutizer =>
      JellyfinImageAbsolutizer(baseUrl: connection.baseUrl, accessToken: connection.accessToken);

  @override
  String? _absolutizeImagePath(String? path) => _absolutizer.absolutize(path);

  @override
  MediaItem? _mapItem(Map<String, dynamic> json) => JellyfinMappers.mediaItem(
    json,
    serverId: serverId,
    serverName: serverName,
    absolutizer: _absolutizer,
    dialect: dialect,
  );

  @override
  List<MediaItem> _mapItems(Iterable<Map<String, dynamic>> items) =>
      items.map(_mapItem).whereType<MediaItem>().toList();

  @override
  ServerId get serverId => ServerId(connection.serverMachineId);

  @override
  String get scopedServerId => connection.id;

  @override
  final Object authenticationSessionId = Object();

  @override
  String? get serverName => connection.serverName;

  @override
  MediaBackend get backend => dialect.backend;

  @override
  ServerCapabilities get capabilities => switch (dialect) {
    MediaBrowserDialect.jellyfin => ServerCapabilities.jellyfin,
    MediaBrowserDialect.emby => ServerCapabilities.emby,
  };

  @override
  LibraryEventChannel? createLibraryEventChannel() {
    final authorization = _http.defaultHeaders['Authorization'];
    return MediaBrowserLibraryEventSocket(
      serverId: serverId,
      dialect: dialect,
      baseUrl: () => _http.baseUrl,
      accessToken: connection.accessToken,
      deviceId: connection.deviceId,
      channelFactory: authorization == null
          ? null
          : libraryEventChannelFactory(headers: {'Authorization': authorization}),
      registerCapabilities: dialect.requiresSessionCapabilitiesForLibraryEvents
          ? _registerSessionCapabilitiesForEvents
          : null,
    );
  }

  Future<void> _registerSessionCapabilitiesForEvents() async {
    final response = await _http.post(
      '/Sessions/Capabilities/Full',
      body: {
        'PlayableMediaTypes': ['Video', 'Audio'],
        'SupportedCommands': <String>[],
        'SupportsMediaControl': false,
        'SupportsSync': false,
      },
    );
    throwIfHttpError(response);
  }

  @override
  double get watchedThreshold => 0.9;

  @override
  bool get marksWatchedOnPlaybackStopped => true;

  @override
  void close() => _http.close();

  @override
  Future<void> closeGracefully({Duration drainTimeout = const Duration(seconds: 2)}) =>
      _http.closeGracefully(drainTimeout: drainTimeout);

  @override
  Future<HealthStatus> checkHealth() async {
    try {
      final response = await _http.get(
        paths.currentUser,
        timeout: MediaServerTimeouts.jellyfinProbe,
        retryTimeoutInPlace: true,
      );
      final ok = response.statusCode >= 200 && response.statusCode < 300;
      if (ok) {
        final data = response.data;
        if (data is Map<String, dynamic>) {
          final policy = data['Policy'];
          final freshIsAdministrator = policy is Map<String, dynamic> ? policy['IsAdministrator'] as bool? : null;
          final freshPrimaryImageTag = JellyfinConnection.readPrimaryImageTag(data);
          final isAdministratorChanged =
              freshIsAdministrator != null && freshIsAdministrator != _connection.isAdministrator;
          final primaryImageTagChanged = freshPrimaryImageTag != _connection.primaryImageTag;

          if (isAdministratorChanged || primaryImageTagChanged) {
            _connection = _connection.copyWith(
              isAdministrator: freshIsAdministrator,
              primaryImageTag: freshPrimaryImageTag,
              clearPrimaryImageTag: primaryImageTagChanged && freshPrimaryImageTag == null,
            );
            final listener = onConnectionUpdated;
            if (listener != null) {
              try {
                await Future.sync(() => listener(_connection));
              } catch (e, st) {
                appLogger.w('Failed to handle Jellyfin connection update', error: e, stackTrace: st);
              }
            }
          }
        }
        return HealthStatus.online;
      }
      return _refusalHealth(response.statusCode) ?? HealthStatus.offline;
    } on MediaServerHttpException catch (e) {
      return _refusalHealth(e.statusCode) ?? HealthStatus.offline;
    } catch (_) {
      return HealthStatus.offline;
    }
  }

  static HealthStatus? _refusalHealth(int? statusCode) => switch (statusCode) {
    401 => HealthStatus.authError,
    403 => HealthStatus.accessDenied,
    _ => null,
  };

  @override
  Future<String?> getMachineIdentifier() async {
    try {
      final response = await _http.get('/System/Info/Public');
      throwIfHttpError(response);
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return data['Id'] as String?;
      }
      return connection.serverMachineId;
    } catch (e) {
      appLogger.w('JellyfinClient: getMachineIdentifier failed: $e');
      return connection.serverMachineId;
    }
  }

  @override
  bool get isOfflineMode => _offlineMode;

  @override
  void setOfflineMode(bool offline) {
    _offlineMode = offline;
  }

  @override
  ApiCache get cache => JellyfinApiCache.instance;
}
