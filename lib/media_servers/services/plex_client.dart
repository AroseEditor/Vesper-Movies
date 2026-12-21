import 'dart:async';
import '../utils/isolate_helper.dart';
import '../utils/json_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../media/chapter_marker_classifier.dart';
import '../media/artist_discography.dart';
import '../media/download_resolution.dart';
import '../media/episode_collection.dart';
import '../media/library_filter_result.dart';
import '../media/library_genre.dart';
import '../media/library_first_character.dart';
import '../media/library_query.dart';
import '../media/live_tv_support.dart';
import '../media/lyrics.dart';
import '../media/media_backend.dart';
import '../media/media_hub.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../media/media_library.dart';
import '../media/media_person.dart';
import '../media/media_playlist.dart';
import '../media/ids.dart';
import '../media/media_server_client.dart';
import '../media/playback_report_metadata.dart';
import '../media/server_capabilities.dart';
import '../media/library_change_event.dart';
import 'library_events/plex_library_event_socket.dart';
import '../utils/external_ids.dart';
import 'bif_thumbnail_service.dart';
import 'file_info_parser.dart';
import 'download_artwork_helpers.dart';
import 'settings_service.dart';
import 'library_query_translator.dart';
import 'scrub_preview_source.dart';
import '../utils/media_server_http_client.dart';
import '../utils/url_utils.dart';
import '../media/media_server_exceptions.dart';
import '../models/livetv_capture_buffer.dart';
import '../models/livetv_channel.dart';
import '../models/livetv_dvr.dart';
import '../models/livetv_hub_result.dart';
import '../models/livetv_program.dart';
import '../models/media_grab_operation.dart';
import '../models/media_subscription.dart';
import '../models/plex/plex_activity.dart';
import '../models/plex/plex_config.dart';
import '../models/plex/plex_metadata_preferences.dart';
import '../models/plex/play_queue_response.dart';
import '../media/media_file_info.dart';
import '../media/media_filter.dart';
import '../media/media_source_info.dart';
import '../media/media_version.dart';
import '../models/plex/plex_subtitle_search_result.dart';
import '../models/plex/plex_match_result.dart';
import '../utils/codec_utils.dart';
import '../utils/content_utils.dart';
import '../media/media_sort.dart';
import '../models/audio_quality_preset.dart';
import '../models/plex/plex_video_playback_data.dart';
import '../models/transcode_quality_preset.dart';
import '../utils/device_identity.dart';
import '../utils/failover_http_client.dart';
import '../../core/logs/app_logger.dart';
import '../utils/media_server_retry.dart';
import '../utils/future_extensions.dart';
import '../utils/media_server_timeouts.dart';
import '../utils/active_client_scope.dart';
import '../utils/log_redaction_manager.dart';
import '../utils/plex_cache_parser.dart';
import '../utils/plex_library_section_utils.dart';
import '../utils/plex_url_helper.dart';
import '../utils/session_identifier.dart' as session_id;
import '../support/strings.dart';
import '../support/mpv.dart';
import 'api_cache.dart';
import 'plex_api_cache.dart';
import 'plex_constants.dart';
import 'plex_lyrics_parser.dart';
import 'plex_mappers.dart';
import 'plex_playback_mapper.dart';
import 'playback_initialization_types.dart';
import 'subtitle_preference.dart';
import 'track_selection_service.dart';
import 'video_decode_capabilities.dart';

part 'plex_client/parts/live_tv.dart';
part 'plex_client/parts/playlists.dart';
part 'plex_client/parts/collections.dart';
part 'plex_client/parts/play_queues.dart';
part 'plex_client/parts/metadata_edit.dart';

const _plexVideoTranscodeBaseEndpoint = '/video/:/transcode/universal';
const _plexVideoHlsStartEndpoint = '$_plexVideoTranscodeBaseEndpoint/start.m3u8';
const _plexVideoHlsProtocol = 'hls';

String _plexHlsVodVideoTranscodeTarget() =>
    'add-transcode-target(type=videoProfile&context=streaming'
    '&protocol=hls&container=mp4'
    '&videoCodec=${VideoDecodeCapabilities.transcodeVideoCodecs.map((codec) => codec.id).join('%2C')}'
    '&audioCodec=aac%2Cac3%2Ceac3%2Cmp3)';

const _plexHlsVodTsVideoTranscodeTarget =
    'add-transcode-target(type=videoProfile&context=streaming'
    '&protocol=hls&container=mpegts&videoCodec=h264'
    '&audioCodec=aac%2Cac3%2Ceac3%2Cmp3)';

String _plexHlsLiveVideoTranscodeTarget() =>
    'add-transcode-target(type=videoProfile&context=streaming'
    '&protocol=hls&container=mpegts'
    '&videoCodec=h264${VideoDecodeCapabilities.accepts(RankedVideoCodec.hevc) ? '%2Chevc' : ''}%2Cmpeg2video'
    '&audioCodec=aac%2Cac3%2Ceac3%2Cmp3)';

const _plexHlsSubtitleTranscodeTarget =
    'add-transcode-target(type=subtitleProfile&context=streaming'
    '&protocol=hls&container=webvtt&subtitleCodec=webvtt)';

const _plexHlsVodContainer = 'mp4';
const _plexHlsVodTsContainer = 'mpegts';

String _buildPlexHlsClientProfileExtra({required String videoTranscodeTarget, int? maxVideoBitrateKbps}) {
  final clauses = <String>['add-settings(DirectPlayStreamSelection=true)'];
  if (maxVideoBitrateKbps != null) {
    clauses.add(
      'add-limitation(scope=videoCodec&scopeName=*&type=upperBound'
      '&name=video.bitrate&value=$maxVideoBitrateKbps&replace=true)',
    );
  }
  clauses
    ..add(videoTranscodeTarget)
    ..add(_plexHlsSubtitleTranscodeTarget);
  return clauses.join('+');
}

class _LibraryContentResult {
  final List<PlexMetadataDto> items;
  final int totalSize;
  const _LibraryContentResult({required this.items, required this.totalSize});
}

List<PlexHubDto> _processHubResponse(
  Map<String, dynamic> decoded,
  ServerId serverId,
  String? serverName, {
  int? librarySectionID,
  String? librarySectionTitle,
  bool Function(PlexMetadataDto)? filter,
}) {
  final container = decoded['MediaContainer'] as Map<String, dynamic>?;
  if (container == null || container['Hub'] == null) return [];

  final containerSectionID = _librarySectionIdFromJson(container) ?? librarySectionID;
  final containerSectionTitle = _librarySectionTitleFromJson(container) ?? librarySectionTitle;
  final itemFilter = filter ?? (PlexMetadataDto item) => ContentTypes.videoTypes.contains(item.type?.toLowerCase());
  final hubs = <PlexHubDto>[];
  for (final hubJson in container['Hub'] as List) {
    try {
      final hubMap = hubJson as Map<String, dynamic>;
      final hubSectionID = _librarySectionIdFromJson(hubMap) ?? containerSectionID;
      final hubSectionTitle = _librarySectionTitleFromJson(hubMap) ?? containerSectionTitle;
      final hub = _plexHubWithLibrarySection(
        PlexHubDto.fromJson(hubMap, serverId: ServerId(serverId), serverName: serverName),
        librarySectionID: hubSectionID,
        librarySectionTitle: hubSectionTitle,
      );
      if (hub.items.isEmpty) continue;

      final filteredItems = hub.items.where(itemFilter).toList();

      if (filteredItems.isNotEmpty) {
        hubs.add(
          PlexHubDto(
            hubKey: hub.hubKey,
            title: hub.title,
            type: hub.type,
            hubIdentifier: hub.hubIdentifier,
            size: hub.size,
            more: hub.more,
            items: filteredItems,
            serverId: serverId,
            serverName: serverName,
          ),
        );
      }
    } catch (_) {
    }
  }
  return hubs;
}

bool _videoOrMusicHubItem(PlexMetadataDto item) {
  final type = item.type?.toLowerCase();
  return ContentTypes.videoTypes.contains(type) || ContentTypes.musicTypes.contains(type);
}

bool _videoOrCollectionHubItem(PlexMetadataDto item) {
  final type = item.type?.toLowerCase();
  return ContentTypes.videoTypes.contains(type) || type == ContentTypes.collection;
}

int? _librarySectionIdFromJson(Map<String, dynamic>? json) => plexLibrarySectionIdFromJson(json);

int? _librarySectionIdFromString(String? sectionId) => plexLibrarySectionIdFromString(sectionId);

String? _librarySectionTitleFromJson(Map<String, dynamic>? json) => plexLibrarySectionTitleFromJson(json);

PlexMetadataDto _plexMetadataWithLibrarySection(
  PlexMetadataDto metadata, {
  int? librarySectionID,
  String? librarySectionTitle,
}) {
  final nextSectionID = metadata.librarySectionID ?? librarySectionID;
  final nextSectionTitle = metadata.librarySectionTitle ?? librarySectionTitle;
  if (nextSectionID == metadata.librarySectionID && nextSectionTitle == metadata.librarySectionTitle) {
    return metadata;
  }
  return metadata.copyWith(librarySectionID: nextSectionID, librarySectionTitle: nextSectionTitle);
}

PlexHubDto _plexHubWithLibrarySection(PlexHubDto hub, {int? librarySectionID, String? librarySectionTitle}) {
  if (librarySectionID == null && librarySectionTitle == null) return hub;
  return PlexHubDto(
    hubKey: hub.hubKey,
    title: hub.title,
    type: hub.type,
    hubIdentifier: hub.hubIdentifier,
    size: hub.size,
    more: hub.more,
    items: hub.items
        .map(
          (item) => _plexMetadataWithLibrarySection(
            item,
            librarySectionID: librarySectionID,
            librarySectionTitle: librarySectionTitle,
          ),
        )
        .toList(),
    serverId: hub.serverId,
    serverName: hub.serverName,
  );
}


class ConnectionTestResult {
  final bool success;
  final int latencyMs;
  final String? error;

  final bool? transcoderVideo;

  ConnectionTestResult({required this.success, required this.latencyMs, this.error, this.transcoderVideo});
}

bool? _parsePlexTranscoderVideoCapability(Object? value) {
  return switch (value) {
    final bool b => b,
    final int n when n == 1 => true,
    final int n when n == 0 => false,
    final String s when s.trim().toLowerCase() == 'true' || s.trim() == '1' => true,
    final String s when s.trim().toLowerCase() == 'false' || s.trim() == '0' => false,
    _ => null,
  };
}

bool _shouldFallbackPlexItemLookup(Object error) => error is MediaServerHttpException && error.isTransient;

typedef PlexEpgProvider = ({String identifier, String gridEndpoint, String? id});

class _PlexMediaProviderState {
  const _PlexMediaProviderState({
    required this.libraries,
    required this.epg,
    this.homeHubKey,
    this.promotedHubKey,
    this.continueWatchingHubKey,
  });

  static const empty = _PlexMediaProviderState(libraries: [], epg: []);

  final List<PlexLibraryDto> libraries;
  final List<PlexEpgProvider> epg;
  final String? homeHubKey;
  final String? promotedHubKey;
  final String? continueWatchingHubKey;
}

mixin _PlexClientInternals on MediaServerCacheMixin {
  FailoverHttpClient get _http;

  Future<MediaServerResponse> _getWithFailover(
    String path, {
    Map<String, dynamic>? queryParameters,
    // ignore: unused_element_parameter
    Map<String, String>? headers,
    // ignore: unused_element_parameter
    Duration? timeout,
    AbortController? abort,
    bool allowEndpointFailover = true,
  });

  Future<MediaServerResponse> _postWithFailover(String path, {Map<String, dynamic>? queryParameters});

  Map<String, dynamic>? _getMediaContainer(MediaServerResponse response);

  Map<String, dynamic> _buildPaginationParams(int? start, int? size);

  PlexMetadataDto _createTaggedMetadataWithLibrary(
    Map<String, dynamic> json, {
    int? librarySectionID,
    String? librarySectionTitle,
  });

  Future<_LibraryContentResult> _fetchPaginatedList(
    String path, {
    int? start,
    int? size,
    AbortController? abort,
    int? librarySectionID,
    String? librarySectionTitle,
  });

  Future<bool> _wrapBoolApiCall(Future<MediaServerResponse> Function() apiCall, String errorMessage);

  Future<List<T>> _wrapListApiCall<T>(
    Future<MediaServerResponse> Function() apiCall,
    List<T> Function(MediaServerResponse response) parseResponse,
    String errorMessage,
  );

  Future<String> buildMetadataUri(String ratingKey);
}

class PlexClient
    with
        MediaServerCacheMixin,
        _PlexClientInternals,
        _PlexLiveTvClientMethods,
        _PlexPlaylistMethods,
        _PlexCollectionMethods,
        _PlexPlayQueueMethods,
        _PlexMetadataEditMethods
    implements MediaServerClient, ScopedMediaServerClient, GracefullyCloseable {
  @override
  PlexConfig config;

  @override
  late final FailoverHttpClient _http;
  final Future<void> Function(String newBaseUrl)? _onEndpointChanged;
  final VoidCallback? _onAllEndpointsExhausted;

  final http.Client Function()? _endpointProbeHttpClientFactory;

  @override
  final ServerId serverId;
  PlexProfileScopeId profileScopeId;

  @override
  String? plexAccountId;

  @override
  String? plexAccountToken;

  Object _authenticationSessionId = Object();

  @override
  Object get authenticationSessionId => _authenticationSessionId;

  @override
  String get scopedServerId => profileScopeId;

  @override
  final String? serverName;

  @override
  final PlexApiCache _cache = PlexApiCache.instance;

  @override
  ApiCache get cache => _cache;

  ({ServerId cacheScope, Map<String, String> headers}) _captureCacheFirstRequestContext() {
    final requestConfig = config;
    return (cacheScope: profileScopeId.cacheServerId, headers: Map<String, String>.unmodifiable(requestConfig.headers));
  }

  bool _offlineMode = false;

  bool? _serverTranscoderCached;

  Future<bool>? _serverTranscoderPending;

  List<PlexLibraryDto> _providerLibraries = const [];

  String? _providerHomeHubKey;

  String? _providerPromotedHubKey;

  String? _providerContinueWatchingHubKey;

  @override
  List<PlexEpgProvider> _providerEpg = const [];
  int _profileUpdateGeneration = 0;

  Map<String, dynamic> _serverPrefs = {};

  Map<String, dynamic> get serverPrefs => Map.unmodifiable(_serverPrefs);

  int get watchedThresholdPercent {
    final value = _serverPrefs['LibraryVideoPlayedThreshold'];
    if (value is int) return value;
    if (value is String) return int.tryParse(value) ?? 90;
    return 90;
  }

  @override
  void setOfflineMode(bool offline) {
    _offlineMode = offline;
  }

  @override
  bool get isOfflineMode => _offlineMode;

  static Future<PlexClient> create(
    PlexConfig config, {
    required ServerId serverId,
    required PlexProfileScopeId profileScopeId,
    String? serverName,
    List<String>? prioritizedEndpoints,
    Future<void> Function(String newBaseUrl)? onEndpointChanged,
    VoidCallback? onAllEndpointsExhausted,
    bool? seedTranscoderVideoSupport,
    http.Client? httpClient,
  }) async {
    final client = PlexClient._(
      config,
      serverId: ServerId(serverId),
      profileScopeId: profileScopeId,
      serverName: serverName,
      prioritizedEndpoints: prioritizedEndpoints,
      onEndpointChanged: onEndpointChanged,
      onAllEndpointsExhausted: onAllEndpointsExhausted,
      httpClient: httpClient,
    );
    if (seedTranscoderVideoSupport != null) {
      client._serverTranscoderCached = seedTranscoderVideoSupport;
    }
    await client._initMediaProviders();
    if (seedTranscoderVideoSupport == null) {
      unawaited(client.serverSupportsVideoTranscoding());
    }
    return client;
  }

  PlexClient._(
    this.config, {
    required this.serverId,
    required this.profileScopeId,
    this.serverName,
    List<String>? prioritizedEndpoints,
    Future<void> Function(String newBaseUrl)? onEndpointChanged,
    VoidCallback? onAllEndpointsExhausted,
    http.Client? httpClient,
    http.Client Function()? endpointProbeHttpClientFactory,
  }) : _onEndpointChanged = onEndpointChanged,
       _onAllEndpointsExhausted = onAllEndpointsExhausted,
       _endpointProbeHttpClientFactory = endpointProbeHttpClientFactory {
    LogRedactionManager.registerServer(config.baseUrl, config.token);

    _http = FailoverHttpClient(
      baseUrl: config.baseUrl,
      defaultHeaders: config.headers,
      connectTimeout: MediaServerTimeouts.connect,
      receiveTimeout: MediaServerTimeouts.receive,
      client: httpClient,
      logLabel: 'Plex',
      prioritizedEndpoints: prioritizedEndpoints ?? const [],
      onEndpointSwitch: (newBaseUrl, {required persist}) => _handleEndpointSwitch(newBaseUrl, persist: persist),
      onAllEndpointsExhausted: _onAllEndpointsExhausted,
      validateCandidate: _validateFailoverCandidate,
    );
  }

  @visibleForTesting
  static PlexClient forTesting({
    required PlexConfig config,
    required ServerId serverId,
    required PlexProfileScopeId profileScopeId,
    String? serverName,
    required http.Client httpClient,
    List<String>? prioritizedEndpoints,
    http.Client Function()? endpointProbeHttpClientFactory,
    VoidCallback? onAllEndpointsExhausted,
    List<PlexEpgProvider> epgProviders = const [],
    String? homeHubKey,
    String? promotedHubKey,
    String? continueWatchingHubKey,
  }) {
    final client = PlexClient._(
      config,
      serverId: ServerId(serverId),
      profileScopeId: profileScopeId,
      serverName: serverName,
      httpClient: httpClient,
      prioritizedEndpoints: prioritizedEndpoints,
      endpointProbeHttpClientFactory: endpointProbeHttpClientFactory,
      onAllEndpointsExhausted: onAllEndpointsExhausted,
    );
    client._providerLibraries = const [];
    client._providerEpg = epgProviders;
    client._providerHomeHubKey = homeHubKey;
    client._providerPromotedHubKey = promotedHubKey;
    client._providerContinueWatchingHubKey = continueWatchingHubKey;
    return client;
  }

  @override
  void close() {
    _http.close();
  }

  @override
  Future<void> closeGracefully({Duration drainTimeout = const Duration(seconds: 2)}) {
    return _http.closeGracefully(drainTimeout: drainTimeout);
  }

  @override
  Future<MediaServerResponse> _getWithFailover(
    String path, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Duration? timeout,
    AbortController? abort,
    bool allowEndpointFailover = true,
  }) async {
    final response = await _http.get(
      path,
      queryParameters: queryParameters,
      headers: headers,
      timeout: timeout,
      abort: abort,
      allowEndpointFailover: allowEndpointFailover,
    );
    throwIfHttpError(response);
    return response;
  }

  @override
  Future<MediaServerResponse> _postWithFailover(String path, {Map<String, dynamic>? queryParameters}) async {
    final response = await _http.post(path, queryParameters: queryParameters, allowEndpointFailover: true);
    throwIfHttpError(response);
    return response;
  }

  Future<_PlexMediaProviderState> _fetchMediaProviders({Map<String, String>? headers}) async {
    final response = await _getWithFailover('/media/providers', headers: headers);
    final container = _getMediaContainer(response);
    if (container == null) return _PlexMediaProviderState.empty;

    final providers = container['MediaProvider'] as List?;
    if (providers == null) return _PlexMediaProviderState.empty;

    final libraries = <PlexLibraryDto>[];
    final epg = <PlexEpgProvider>[];
    String? homeHubKey;
    String? promotedHubKey;
    String? continueWatchingHubKey;

    for (final provider in providers) {
      if (provider is! Map) continue;
      final identifier = provider['identifier'] as String?;
      if (identifier == null) continue;

      final features = provider['Feature'] as List?;
      if (features == null) continue;

      if (identifier == 'com.plexapp.plugins.library') {
        for (final feature in features) {
          if (feature is! Map) continue;

          if (feature['type'] == 'promoted') {
            promotedHubKey ??= feature['key'] as String?;
          }

          if (feature['type'] == 'continuewatching') {
            continueWatchingHubKey ??= feature['key'] as String?;
          }

          if (feature['type'] != 'content') continue;

          final directories = feature['Directory'] as List?;
          if (directories == null) continue;

          for (final dir in directories) {
            try {
              if (dir is! Map<String, dynamic>) continue;

              final id = dir['id']?.toString();
              if (id == null) {
                homeHubKey ??= dir['hubKey'] as String?;
                continue;
              }
              if (dir['type'] == 'playlist') continue;

              final isNumericId = int.tryParse(id) != null;
              final isSharedLibrary = !isNumericId && dir['key']?.toString().startsWith('/library/shared') == true;

              if (!isNumericId && !isSharedLibrary) continue;

              final json = Map<String, dynamic>.from(dir);
              json['key'] = id;

              libraries.add(
                PlexLibraryDto.fromJson(
                  json,
                ).copyWith(serverId: serverId, serverName: serverName, isShared: isSharedLibrary),
              );
            } catch (e) {
              appLogger.w('Failed to parse media provider directory entry', error: e);
            }
          }
        }
      }

      final protocols = provider['protocols'] as String?;
      if (protocols != null && protocols.contains('livetv')) {
        for (final feature in features) {
          if (feature is! Map) continue;
          if (feature['type'] == 'grid') {
            final gridEndpoint = feature['key'] as String?;
            if (gridEndpoint != null) {
              final providerId = provider['id']?.toString();
              epg.add((identifier: identifier, gridEndpoint: gridEndpoint, id: providerId));
              appLogger.d('Discovered EPG provider: $identifier (id: $providerId, grid: $gridEndpoint)');
            }
          }
        }
      }
    }

    return _PlexMediaProviderState(
      libraries: libraries,
      epg: epg,
      homeHubKey: homeHubKey,
      promotedHubKey: promotedHubKey,
      continueWatchingHubKey: continueWatchingHubKey,
    );
  }

  void _commitMediaProviders(_PlexMediaProviderState providers) {
    _providerLibraries = providers.libraries;
    _providerEpg = providers.epg;
    _providerHomeHubKey = providers.homeHubKey;
    _providerPromotedHubKey = providers.promotedHubKey;
    _providerContinueWatchingHubKey = providers.continueWatchingHubKey;
    appLogger.d('Media providers: ${providers.libraries.length} libraries, ${providers.epg.length} EPG provider(s)');
  }

  Future<void> _initMediaProviders() async {
    try {
      _commitMediaProviders(await _fetchMediaProviders());
    } catch (e) {
      appLogger.w('Failed to fetch /media/providers, will fall back to /library/sections', error: e);
      _commitMediaProviders(_PlexMediaProviderState.empty);
    }
  }

  Future<void> updateEndpointPreferences(List<String> prioritizedEndpoints, {bool switchToFirst = false}) async {
    if (_http.endpoints.isEmpty || prioritizedEndpoints.isEmpty) {
      return;
    }

    final targetBaseUrl = switchToFirst ? prioritizedEndpoints.first : config.baseUrl;
    _http.resetEndpoints(prioritizedEndpoints, currentBaseUrl: targetBaseUrl);

    if (switchToFirst && targetBaseUrl != config.baseUrl) {
      await _handleEndpointSwitch(targetBaseUrl);
    }
  }

  static Future<ConnectionTestResult> testConnectionWithLatency(
    String baseUrl,
    String token, {
    Duration timeout = const Duration(seconds: 5),
    String? clientIdentifier,
  }) async {
    final identity = await DeviceIdentityService.resolve();
    final stopwatch = Stopwatch()..start();
    MediaServerHttpClient? client;

    try {
      client = MediaServerHttpClient(baseUrl: baseUrl, connectTimeout: timeout);

      final headers = <String, String>{'X-Plex-Token': token};
      if (clientIdentifier != null) {
        headers['X-Plex-Client-Identifier'] = clientIdentifier;
        headers['X-Plex-Product'] = 'Vesper Movies';
        headers['X-Plex-Device-Name'] = sanitizeHeaderValue(identity.deviceName) ?? 'Vesper Movies';
      }

      final response = await client.get('/', headers: headers, timeout: timeout);

      stopwatch.stop();
      final success = response.statusCode == 200;

      bool? transcoderVideo;
      if (success && response.data is Map && response.data['MediaContainer'] is Map) {
        transcoderVideo = _parsePlexTranscoderVideoCapability(
          (response.data['MediaContainer'] as Map)['transcoderVideo'],
        );
      }

      return ConnectionTestResult(
        success: success,
        latencyMs: stopwatch.elapsedMilliseconds,
        error: success ? null : 'HTTP ${response.statusCode}',
        transcoderVideo: transcoderVideo,
      );
    } on MediaServerHttpException catch (e) {
      stopwatch.stop();
      final label = switch (e.type) {
        MediaServerHttpErrorType.connectionTimeout => 'Connection timeout',
        MediaServerHttpErrorType.receiveTimeout => 'Receive timeout',
        MediaServerHttpErrorType.connectionError => 'Connection error',
        _ => e.type.name,
      };
      final message = e.message.trim();
      var error = message.isEmpty ? label : '$label: $message';
      if (e.statusCode != null) {
        error += ' (HTTP ${e.statusCode})';
      }
      return ConnectionTestResult(success: false, latencyMs: stopwatch.elapsedMilliseconds, error: error);
    } catch (e) {
      stopwatch.stop();
      return ConnectionTestResult(success: false, latencyMs: stopwatch.elapsedMilliseconds, error: e.toString());
    } finally {
      client?.close();
    }
  }

  static Future<ConnectionTestResult> testConnectionWithAverageLatency(
    String baseUrl,
    String token, {
    int attempts = 3,
    Duration timeout = const Duration(seconds: 5),
    String? clientIdentifier,
  }) async {
    final results = <ConnectionTestResult>[];

    for (int i = 0; i < attempts; i++) {
      final result = await testConnectionWithLatency(
        baseUrl,
        token,
        timeout: timeout,
        clientIdentifier: clientIdentifier,
      );

      if (!result.success) {
        return ConnectionTestResult(success: false, latencyMs: result.latencyMs);
      }

      results.add(result);
    }

    final avgLatency = results.fold<int>(0, (sum, result) => sum + result.latencyMs) ~/ results.length;

    return ConnectionTestResult(success: true, latencyMs: avgLatency);
  }

  @override
  Map<String, dynamic>? _getMediaContainer(MediaServerResponse response) {
    if (response.data is Map && response.data.containsKey('MediaContainer')) {
      return response.data['MediaContainer'];
    }
    return null;
  }

  PlexMetadataDto _tagMetadata(PlexMetadataDto metadata) =>
      metadata.copyWith(serverId: serverId, serverName: serverName);

  PlexMetadataDto _tagMetadataWithLibrary(
    PlexMetadataDto metadata, {
    int? librarySectionID,
    String? librarySectionTitle,
  }) {
    return _plexMetadataWithLibrarySection(
      _tagMetadata(metadata),
      librarySectionID: librarySectionID,
      librarySectionTitle: librarySectionTitle,
    );
  }

  @override
  PlexMetadataDto _createTaggedMetadata(Map<String, dynamic> json) => _tagMetadata(PlexMetadataDto.fromJson(json));

  @override
  PlexMetadataDto _createTaggedMetadataWithLibrary(
    Map<String, dynamic> json, {
    int? librarySectionID,
    String? librarySectionTitle,
  }) {
    return _tagMetadataWithLibrary(
      PlexMetadataDto.fromJson(json),
      librarySectionID: _librarySectionIdFromJson(json) ?? librarySectionID,
      librarySectionTitle: _librarySectionTitleFromJson(json) ?? librarySectionTitle,
    );
  }

  List<PlexMetadataDto> _extractMetadataList(MediaServerResponse response) => _extractMetadataListWithLibrary(response);

  List<PlexMetadataDto> _extractMetadataListWithLibrary(
    MediaServerResponse response, {
    int? librarySectionID,
    String? librarySectionTitle,
  }) {
    final container = _getMediaContainer(response);
    if (container != null && container['Metadata'] != null) {
      final containerSectionID = _librarySectionIdFromJson(container) ?? librarySectionID;
      final containerSectionTitle = _librarySectionTitleFromJson(container) ?? librarySectionTitle;
      return (container['Metadata'] as List)
          .map(
            (json) => _createTaggedMetadataWithLibrary(
              json as Map<String, dynamic>,
              librarySectionID: containerSectionID,
              librarySectionTitle: containerSectionTitle,
            ),
          )
          .toList();
    }
    return [];
  }

  Map<String, dynamic>? _getFirstMetadataJson(MediaServerResponse response) {
    final container = _getMediaContainer(response);
    if (container != null && container['Metadata'] != null && (container['Metadata'] as List).isNotEmpty) {
      return container['Metadata'][0] as Map<String, dynamic>;
    }
    return null;
  }

  List<Map<String, dynamic>> _getMetadataJsonList(MediaServerResponse response) {
    final metadata = _getMediaContainer(response)?['Metadata'];
    if (metadata is! List) return const [];
    return metadata.whereType<Map<String, dynamic>>().toList();
  }

  List<T> _extractDirectoryList<T>(MediaServerResponse response, T Function(Map<String, dynamic>) fromJson) {
    final container = _getMediaContainer(response);
    if (container != null && container['Directory'] != null) {
      return (container['Directory'] as List).map((json) => fromJson(json as Map<String, dynamic>)).toList();
    }
    return [];
  }

  List<PlexLibraryDto> _extractLibraryList(MediaServerResponse response) {
    final container = _getMediaContainer(response);
    if (container != null && container['Directory'] != null) {
      return (container['Directory'] as List)
          .map(
            (json) => PlexLibraryDto.fromJson(
              json as Map<String, dynamic>,
            ).copyWith(serverId: serverId, serverName: serverName),
          )
          .toList();
    }
    return [];
  }

  List<PlexPlaylistDto> _extractPlaylistList(MediaServerResponse response) {
    final container = _getMediaContainer(response);
    if (container != null && container['Metadata'] != null) {
      return (container['Metadata'] as List)
          .map(
            (json) => PlexPlaylistDto.fromJson(
              json as Map<String, dynamic>,
            ).copyWith(serverId: serverId, serverName: serverName),
          )
          .toList();
    }
    return [];
  }

  int? _responseHeaderInt(MediaServerResponse response, String name) {
    final lowerName = name.toLowerCase();
    for (final entry in response.headers.entries) {
      if (entry.key.toLowerCase() == lowerName) return flexibleInt(entry.value);
    }
    return null;
  }

  int _responseTotalSize(MediaServerResponse response, {required int itemCount, int? start, int? requestedSize}) {
    final headerTotal = _responseHeaderInt(response, 'X-Plex-Container-Total-Size');
    if (headerTotal != null) return headerTotal;

    final container = _getMediaContainer(response);
    final bodyTotal = flexibleInt(container?['totalSize']);
    if (bodyTotal != null) return bodyTotal;

    final offset = start ?? flexibleInt(container?['offset']) ?? 0;
    if (start == null && requestedSize == null) {
      return flexibleInt(container?['size']) ?? itemCount;
    }

    return fallbackPageTotal(offset: offset, itemCount: itemCount, requestedSize: requestedSize);
  }

  @override
  ({List<PlexPlaylistDto> items, int totalSize}) _extractPlaylistListResult(
    MediaServerResponse response, {
    int? start,
    int? size,
  }) {
    final items = _extractPlaylistList(response);
    return (
      items: items,
      totalSize: _responseTotalSize(response, itemCount: items.length, start: start, requestedSize: size),
    );
  }

  @visibleForTesting
  Future<Map<String, dynamic>> getServerIdentity() async {
    final response = await _getWithFailover('/identity');
    return response.data;
  }

  @override
  Future<HealthStatus> checkHealth() async {
    try {
      final response = await _http.get('/', timeout: MediaServerTimeouts.plexProbe, retryTimeoutInPlace: true);
      throwIfHttpError(response);
      return response.statusCode == 200 ? HealthStatus.online : HealthStatus.offline;
    } on MediaServerHttpException catch (e) {
      return switch (e.statusCode) {
        401 => HealthStatus.authError,
        403 => HealthStatus.accessDenied,
        _ => HealthStatus.offline,
      };
    } catch (_) {
      return HealthStatus.offline;
    }
  }

  Future<List<PlexActivity>> getActivities({AbortController? abort}) async {
    try {
      final response = await _getWithFailover('/activities', abort: abort);
      final container = _getMediaContainer(response);
      if (container == null) return [];
      final activityList = container['Activity'] as List?;
      if (activityList == null) return [];
      final activities = <PlexActivity>[];
      for (final json in activityList) {
        if (json is! Map<String, dynamic>) continue;
        try {
          final activity = PlexActivity.fromJson(json);
          if (activity.uuid.isNotEmpty) activities.add(activity);
        } catch (e) {
          appLogger.d('Skipping malformed Plex activity', error: e);
        }
      }
      return activities;
    } on MediaServerHttpException catch (e) {
      if (e.isCancellation) rethrow;
      appLogger.e('Failed to get activities', error: e);
      return [];
    } catch (e) {
      appLogger.e('Failed to get activities', error: e);
      return [];
    }
  }

  Future<void> cancelActivity(String uuid) async {
    final response = await _http.delete('/activities/$uuid');
    throwIfHttpError(response);
  }

  Future<List<PlexLibraryDto>> _getLibraries() async {
    if (_providerLibraries.isNotEmpty) return _providerLibraries;
    final response = await _getWithFailover('/library/sections');
    return _extractLibraryList(response);
  }

  Future<_LibraryContentResult> _getLibraryContent(
    String sectionId, {
    int? start,
    int? size,
    Map<String, dynamic>? filters,
    AbortController? abort,
  }) async {
    final queryParams = _buildPaginationParams(start, size);
    if (filters != null) queryParams.addAll(filters);
    final endpoint = sectionId == 'shared' ? '/library/shared/all' : '/library/sections/$sectionId/all';
    final response = await _getWithFailover(endpoint, queryParameters: queryParams, abort: abort);
    return _extractLibraryContentResult(
      response,
      librarySectionID: _librarySectionIdFromString(sectionId),
      start: start,
      requestedSize: size,
    );
  }

  @override
  Map<String, dynamic> _buildPaginationParams(int? start, int? size) {
    final params = <String, dynamic>{};
    if (start != null) params['X-Plex-Container-Start'] = start;
    if (size != null) params['X-Plex-Container-Size'] = size;
    return params;
  }

  @override
  _LibraryContentResult _extractLibraryContentResult(
    MediaServerResponse response, {
    int? librarySectionID,
    String? librarySectionTitle,
    int? start,
    int? requestedSize,
  }) {
    final items = _extractMetadataListWithLibrary(
      response,
      librarySectionID: librarySectionID,
      librarySectionTitle: librarySectionTitle,
    );
    final totalSize = _responseTotalSize(response, itemCount: items.length, start: start, requestedSize: requestedSize);
    return _LibraryContentResult(items: items, totalSize: totalSize);
  }

  @override
  Future<_LibraryContentResult> _fetchPaginatedList(
    String path, {
    int? start,
    int? size,
    AbortController? abort,
    int? librarySectionID,
    String? librarySectionTitle,
    Map<String, dynamic>? queryParameters,
  }) async {
    final response = await _getWithFailover(
      path,
      queryParameters: {...?queryParameters, ..._buildPaginationParams(start, size)},
      abort: abort,
    );
    return _extractLibraryContentResult(
      response,
      librarySectionID: librarySectionID,
      librarySectionTitle: librarySectionTitle,
      start: start,
      requestedSize: size,
    );
  }

  List<PlexMetadataDto> _parseMetadataListFromCachedResponse(Map<String, dynamic> cached) {
    final container = cached['MediaContainer'] is Map<String, dynamic>
        ? cached['MediaContainer'] as Map<String, dynamic>
        : null;
    final containerSectionID = _librarySectionIdFromJson(container);
    final containerSectionTitle = _librarySectionTitleFromJson(container);
    final metadataList = PlexCacheParser.extractMetadataList(cached);
    if (metadataList != null) {
      return metadataList
          .map(
            (json) => _createTaggedMetadataWithLibrary(
              json as Map<String, dynamic>,
              librarySectionID: containerSectionID,
              librarySectionTitle: containerSectionTitle,
            ),
          )
          .toList();
    }
    return [];
  }

  @override
  Future<String?> getMachineIdentifier() async {
    try {
      final response = await _getWithFailover('/');
      final container = _getMediaContainer(response);
      if (container == null) return null;
      return container['machineIdentifier'] as String?;
    } catch (e) {
      appLogger.e('Failed to get machine identifier', error: e);
      return null;
    }
  }

  @override
  Future<String> buildMetadataUri(String ratingKey) async {
    final machineId = config.machineIdentifier ?? await getMachineIdentifier();
    if (machineId == null) {
      throw Exception('Could not get server machine identifier');
    }
    return 'server://$machineId/com.plexapp.plugins.library/library/metadata/$ratingKey';
  }

  Future<String> buildFolderUri(String folderKey) async {
    final machineId = config.machineIdentifier ?? await getMachineIdentifier();
    if (machineId == null) {
      throw Exception('Could not get server machine identifier');
    }
    return 'server://$machineId/com.plexapp.plugins.library$folderKey';
  }

  Future<({PlexMetadataDto? metadata, PlexMetadataDto? onDeckEpisode})> _getMetadataWithImages(
    String ratingKey, {
    bool includeOnDeck = false,
    bool Function(Object error)? shouldFallback,
  }) async {
    final cacheKey = '/library/metadata/$ratingKey';

    return await fetchWithCacheFallback<({PlexMetadataDto? metadata, PlexMetadataDto? onDeckEpisode})>(
          cacheKey: cacheKey,
          shouldFallback: shouldFallback,
          networkCall: () => _http.get(
            '/library/metadata/$ratingKey',
            queryParameters: {
              'includeChapters': 1,
              'includeMarkers': 1,
              if (includeOnDeck) 'includeOnDeck': 1,
              'checkFiles': 1,
              'includeStreams': 1,
            },
          ),
          parseCache: (cachedData) =>
              (metadata: _parseMetadataWithImagesFromCachedResponse(cachedData), onDeckEpisode: null),
          parseResponse: (response) {
            final container = _getMediaContainer(response);
            final containerSectionID = _librarySectionIdFromJson(container);
            final containerSectionTitle = _librarySectionTitleFromJson(container);
            final metadataJson = _getFirstMetadataJson(response);
            if (metadataJson == null) return (metadata: null, onDeckEpisode: null);

            final metadata = _tagMetadataWithLibrary(
              PlexMetadataDto.fromJsonWithImages(metadataJson),
              librarySectionID: _librarySectionIdFromJson(metadataJson) ?? containerSectionID,
              librarySectionTitle: _librarySectionTitleFromJson(metadataJson) ?? containerSectionTitle,
            );

            PlexMetadataDto? onDeckEpisode;
            final onDeckData = includeOnDeck ? metadataJson['OnDeck'] : null;
            if (onDeckData is Map && onDeckData['Metadata'] != null) {
              onDeckEpisode = _createTaggedMetadataWithLibrary(
                onDeckData['Metadata'] as Map<String, dynamic>,
                librarySectionID: metadata.librarySectionID ?? containerSectionID,
                librarySectionTitle: metadata.librarySectionTitle ?? containerSectionTitle,
              );
            }

            return (metadata: metadata, onDeckEpisode: onDeckEpisode);
          },
        ) ??
        (metadata: null, onDeckEpisode: null);
  }

  PlexMetadataDto? _parseMetadataWithImagesFromCachedResponse(Map<String, dynamic> cached) {
    final container = cached['MediaContainer'] is Map<String, dynamic>
        ? cached['MediaContainer'] as Map<String, dynamic>
        : null;
    final firstMetadata = PlexCacheParser.extractFirstMetadata(cached);
    if (firstMetadata != null) {
      return _tagMetadataWithLibrary(
        PlexMetadataDto.fromJsonWithImages(firstMetadata),
        librarySectionID: _librarySectionIdFromJson(firstMetadata) ?? _librarySectionIdFromJson(container),
        librarySectionTitle: _librarySectionTitleFromJson(firstMetadata) ?? _librarySectionTitleFromJson(container),
      );
    }
    return null;
  }

  Map<String, dynamic>? _getFirstMetadataJsonFromData(Map<String, dynamic>? data) =>
      PlexCacheParser.extractFirstMetadata(data);

  @override
  Future<bool> _wrapBoolApiCall(Future<MediaServerResponse> Function() apiCall, String errorMessage) async {
    try {
      final response = await apiCall();
      throwIfHttpError(response);
      return response.statusCode == 200;
    } catch (e, st) {
      appLogger.e(errorMessage, error: e, stackTrace: st);
      rethrow;
    }
  }

  @override
  Future<List<T>> _wrapListApiCall<T>(
    Future<MediaServerResponse> Function() apiCall,
    List<T> Function(MediaServerResponse response) parseResponse,
    String errorMessage,
  ) async {
    try {
      final response = await apiCall();
      throwIfHttpError(response);
      return parseResponse(response);
    } catch (e, st) {
      appLogger.e(errorMessage, error: e, stackTrace: st);
      rethrow;
    }
  }

  static const int _fetchAllPageSize = 200;

  Future<List<PlexMetadataDto>> _fetchAllPages(
    Future<_LibraryContentResult> Function(int start, int size, AbortController? abort) fetchPage, {
    // ignore: unused_element_parameter
    AbortController? abort,
    int pageSize = _fetchAllPageSize,
  }) {
    return drainPages<PlexMetadataDto>((start, size) async {
      final page = await fetchPage(start, size, abort);
      return LibraryPage(items: page.items, totalCount: page.totalSize, offset: start);
    }, pageSize: pageSize);
  }

  Future<MediaServerResponse> _getAllPagesResponse(
    String path, {
    Map<String, dynamic>? queryParameters,
    AbortController? abort,
  }) async {
    MediaServerResponse? firstResponse;
    Map<String, dynamic>? firstContainer;
    final allMetadata = <dynamic>[];
    var start = 0;
    while (true) {
      final response = await _getWithFailover(
        path,
        queryParameters: {...?queryParameters, ..._buildPaginationParams(start, _fetchAllPageSize)},
        abort: abort,
      );
      final container = _getMediaContainer(response);
      final metadata = container?['Metadata'];
      final pageItems = metadata is List ? metadata : const [];
      firstResponse ??= response;
      firstContainer ??= container;
      allMetadata.addAll(pageItems);
      final total = _responseTotalSize(
        response,
        itemCount: pageItems.length,
        start: start,
        requestedSize: _fetchAllPageSize,
      );
      start += pageItems.length;
      if (pageItems.isEmpty || start >= total) break;
    }
    return MediaServerResponse(
      statusCode: firstResponse.statusCode,
      data: {
        'MediaContainer': {
          ...?firstContainer,
          'Metadata': allMetadata,
          'size': allMetadata.length,
          'totalSize': allMetadata.length,
        },
      },
      headers: firstResponse.headers,
      requestUri: firstResponse.requestUri,
    );
  }

  Future<bool> selectStreams(int partId, {int? audioStreamID, int? subtitleStreamID}) async {
    final queryParams = <String, dynamic>{};
    if (audioStreamID != null) {
      queryParams['audioStreamID'] = audioStreamID;
    }
    if (subtitleStreamID != null) {
      queryParams['subtitleStreamID'] = subtitleStreamID;
    }
    if (queryParams.isEmpty) {
      return true;
    }
    queryParams['allParts'] = 1;
    return _wrapBoolApiCall(
      () => _http.put('/library/parts/$partId', queryParameters: queryParams),
      'Failed to select streams',
    );
  }

  Future<List<PlexSubtitleSearchResult>> searchSubtitles(
    String ratingKey, {
    required String language,
    String? title,
    int hearingImpaired = 0,
    int forced = 0,
  }) async {
    return _wrapListApiCall<PlexSubtitleSearchResult>(
      () => _http.get(
        '/library/metadata/$ratingKey/subtitles',
        queryParameters: {
          'language': language,
          if (title != null && title.isNotEmpty) 'title': title,
          'hearingImpaired': hearingImpaired,
          'forced': forced,
        },
      ),
      (response) {
        final container = _getMediaContainer(response);
        final streams = container?['Stream'] as List? ?? [];
        return streams.map((s) => PlexSubtitleSearchResult.fromJson(s as Map<String, dynamic>)).toList();
      },
      'Failed to search subtitles',
    );
  }

  Future<bool> downloadSubtitle(
    String ratingKey, {
    required String key,
    required String codec,
    required String language,
    required bool hearingImpaired,
    required bool forced,
    required String providerTitle,
  }) async {
    return _wrapBoolApiCall(
      () => _http.put(
        '/library/metadata/$ratingKey/subtitles',
        queryParameters: {
          'key': key,
          'codec': codec,
          'language': language,
          'hearingImpaired': hearingImpaired ? 1 : 0,
          'forced': forced ? 1 : 0,
          'providerTitle': providerTitle,
        },
      ),
      'Failed to download subtitle',
    );
  }

  Future<List<PlexMetadataDto>> _search(String query, {int limit = 100, AbortController? abort}) async {
    const allSearchTypes = 'movies,tv,music,otherVideos';
    final primary = await _searchByTypes(query, searchTypes: allSearchTypes, limit: limit, abort: abort);
    final results = primary.items;
    if (limit <= 0 || primary.rawCount < limit) return results;

    var hasMovie = false;
    var hasPersonalMedia = false;
    final presentTypes = <String?>{};
    for (final item in results) {
      presentTypes.add(item.type);
      if (_isPersonalMediaGuid(item.guid)) {
        hasPersonalMedia = true;
      } else if (item.type == 'movie') {
        hasMovie = true;
      }
    }
    final missingSearchTypes = <String>[
      if (!hasMovie) 'movies',
      if (!presentTypes.contains('show')) 'tv',
      if (!presentTypes.any(const {'artist', 'album', 'track'}.contains)) 'music',
      if (!hasPersonalMedia) 'otherVideos',
    ];
    if (missingSearchTypes.isEmpty) return results;

    appLogger.i(
      'Plex search response saturated; fetching omitted media categories '
      '(${missingSearchTypes.join(',')}; ${results.length} usable results)',
    );
    final supplemental = await Future.wait([
      for (final searchTypes in missingSearchTypes)
        _searchSupplementalByTypes(query, searchTypes: searchTypes, limit: limit, abort: abort),
    ]);
    abort?.throwIfAborted();

    final deduplicated = <String, PlexMetadataDto>{};
    for (final item in [...results, ...supplemental.expand((items) => items)]) {
      final identity = item.ratingKey.isNotEmpty
          ? item.ratingKey
          : '${item.type ?? ''}:${item.guid ?? ''}:${item.title ?? ''}';
      deduplicated.putIfAbsent(identity, () => item);
    }
    return deduplicated.values.toList();
  }

  static bool _isPersonalMediaGuid(String? guid) => guid != null && guid.contains('.agents.none://');

  Future<List<PlexMetadataDto>> _searchSupplementalByTypes(
    String query, {
    required String searchTypes,
    required int limit,
    AbortController? abort,
  }) async {
    try {
      final result = await _searchByTypes(query, searchTypes: searchTypes, limit: limit, abort: abort);
      return result.items;
    } catch (e, st) {
      abort?.throwIfAborted();
      if (e is MediaServerHttpException && e.isCancellation) rethrow;
      appLogger.w('Plex supplemental $searchTypes search failed; keeping primary results', error: e, stackTrace: st);
      return const [];
    }
  }

  Future<({List<PlexMetadataDto> items, int rawCount})> _searchByTypes(
    String query, {
    required String searchTypes,
    required int limit,
    AbortController? abort,
  }) async {
    final response = await _getWithFailover(
      '/library/search',
      queryParameters: {
        'query': query,
        'limit': limit,
        'searchTypes': searchTypes,
        'includeCollections': 1,
        'includeExternalMedia': 1,
        'X-Plex-Container-Size': limit,
      },
      abort: abort,
    );

    final results = <PlexMetadataDto>[];
    final container = _getMediaContainer(response);
    if (container == null) return (items: results, rawCount: 0);

    final searchResults = container['SearchResult'] as List?;
    if (searchResults == null) return (items: results, rawCount: 0);

    for (final result in searchResults) {
      try {
        if (result is! Map) continue;
        final metadata = result['Metadata'];
        if (metadata is! Map<String, dynamic>) continue;

        final type = metadata['type'] as String?;
        const allowedTypes = {'movie', 'show', 'artist', 'album', 'track'};
        if (!allowedTypes.contains(type)) continue;

        results.add(_createTaggedMetadataWithLibrary(metadata));
      } catch (e) {
        appLogger.w('Failed to parse search result', error: e);
      }
    }

    return (items: results, rawCount: searchResults.length);
  }

  Future<List<PlexMetadataDto>> _getContinueWatching({int? count = 20}) async {
    final continueWatchingHubKey = _providerContinueWatchingHubKey;
    final queryParameters = <String, dynamic>{'count': ?count, 'includeGuids': 1};
    if (continueWatchingHubKey == null) {
      queryParameters['identifier'] = 'home.continue,home.ondeck';
    }

    final response = await retryTransientMediaServerCall(
      operation: 'Plex continue watching hubs',
      deadline: MediaServerTimeouts.homeHubDeadline,
      call: (timeout, abort) => _getWithFailover(
        continueWatchingHubKey ?? '/hubs',
        queryParameters: queryParameters,
        timeout: timeout,
        abort: abort,
        allowEndpointFailover: false,
      ),
    );
    final sid = serverId;
    final sname = serverName;
    final data = response.data as Map<String, dynamic>;
    final hubs = await tryIsolateRun(() => _processHubResponse(data, sid, sname));
    final items = hubs.expand((hub) => hub.items).toList();
    final result = <PlexMetadataDto>[];
    for (final item in items) {
      final isEpisode = item.type?.toLowerCase() == 'episode';
      final gpKey = item.grandparentRatingKey;
      if (isEpisode && gpKey != null) {
        final idx = result.indexWhere((e) => e.type?.toLowerCase() == 'episode' && e.grandparentRatingKey == gpKey);
        if (idx != -1) {
          if (result[idx].viewOffset == null && item.viewOffset != null) {
            result[idx] = item;
          }
          continue;
        }
      }
      result.add(item);
    }
    return _backfillMissingLogos(result);
  }

  Future<List<PlexMetadataDto>> _backfillMissingLogos(List<PlexMetadataDto> items) async {
    final missingByOwner = <String, List<int>>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.clearLogo != null && item.clearLogo!.isNotEmpty) continue;
      final ownerKey = switch (item.type?.toLowerCase()) {
        'episode' => item.grandparentRatingKey,
        'season' => item.parentRatingKey,
        _ => null,
      };
      if (ownerKey == null || ownerKey.isEmpty) continue;
      missingByOwner.putIfAbsent(ownerKey, () => []).add(i);
    }
    if (missingByOwner.isEmpty) return items;

    try {
      final response = await _getWithFailover(
        '/library/metadata/${missingByOwner.keys.join(',')}',
        allowEndpointFailover: false,
      );
      final metadata = _getMediaContainer(response)?['Metadata'] as List? ?? const [];
      final logosByKey = <String, String>{};
      for (final entry in metadata) {
        final json = entry as Map<String, dynamic>;
        final ratingKey = json['ratingKey']?.toString();
        final logo = PlexMetadataDto.fromJsonWithImages(json).clearLogo;
        if (ratingKey == null || ratingKey.isEmpty || logo == null || logo.isEmpty) continue;
        logosByKey[ratingKey] = logo;
      }
      for (final entry in missingByOwner.entries) {
        final logo = logosByKey[entry.key];
        if (logo == null) continue;
        for (final index in entry.value) {
          items[index] = items[index].copyWith(clearLogo: logo);
        }
      }
    } catch (e, st) {
      appLogger.d('Failed to backfill continue-watching logos', error: e, stackTrace: st);
    }
    return items;
  }

  Future<List<PlexMetadataDto>> _getChildren(String ratingKey) async {
    final endpoint = '/library/metadata/$ratingKey/children';

    return await fetchWithCacheFallback<List<PlexMetadataDto>>(
          cacheKey: endpoint,
          networkCall: () => _getAllPagesResponse(endpoint, queryParameters: {'includeStreams': 1}),
          parseCache: (cachedData) => _parseMetadataListFromCachedResponse(cachedData),
          parseResponse: (response) => _extractMetadataList(response),
        ) ??
        [];
  }

  Future<_LibraryContentResult> _getChildrenPage(String ratingKey, {int? start, int? size, AbortController? abort}) =>
      _fetchPaginatedList(
        '/library/metadata/$ratingKey/children',
        start: start,
        size: size,
        abort: abort,
        queryParameters: {'includeStreams': 1},
      );

  Future<_LibraryContentResult> _getGrandchildrenPage(
    String ratingKey, {
    int? start,
    int? size,
    AbortController? abort,
  }) => _fetchPaginatedList(
    '/library/metadata/$ratingKey/grandchildren',
    start: start,
    size: size,
    abort: abort,
    queryParameters: {'includeStreams': 1},
  );

  Future<List<PlexMetadataDto>> _getExtras(String ratingKey) async {
    final endpoint = '/library/metadata/$ratingKey/extras';

    return await fetchWithCacheFallback<List<PlexMetadataDto>>(
          cacheKey: endpoint,
          networkCall: () => _http.get(endpoint),
          parseCache: (cachedData) => _parseMetadataListFromCachedResponse(cachedData),
          parseResponse: (response) => _extractMetadataList(response),
        ) ??
        [];
  }

  String getThumbnailUrl(String? thumbPath) {
    if (thumbPath == null || thumbPath.isEmpty) return '';
    return _http.buildUri(thumbPath).toString().withPlexToken(config.token);
  }

  Future<Uint8List?> downloadBifFile(int partId, {required int maxBytes}) async {
    final bytes = await _http.getBytes(
      '${_http.baseUrl}/library/parts/$partId/indexes/sd',
      timeout: const Duration(seconds: 30),
      maxBytes: maxBytes,
    );
    return bytes.isEmpty ? null : bytes;
  }

  Future<PlaybackExtras> getPlaybackExtras(
    String ratingKey, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async {
    try {
      final requestContext = _captureCacheFirstRequestContext();
      final cacheKey = '/library/metadata/$ratingKey';
      Future<MediaServerResponse> networkCall() => _http.get(
        cacheKey,
        queryParameters: {'includeChapters': 1, 'includeMarkers': 1},
        headers: requestContext.headers,
      );
      Map<String, dynamic>? parseCache(dynamic cached) => cached as Map<String, dynamic>?;
      Map<String, dynamic>? parseResponse(MediaServerResponse response) => response.data as Map<String, dynamic>?;
      final data = forceRefresh
          ? await fetchWithCacheFallback<Map<String, dynamic>>(
              cacheKey: cacheKey,
              networkCall: networkCall,
              parseCache: parseCache,
              parseResponse: parseResponse,
            )
          : await fetchWithCacheFirst<Map<String, dynamic>>(
              cacheScope: requestContext.cacheScope,
              cacheKey: cacheKey,
              networkCall: networkCall,
              parseCache: parseCache,
              parseResponse: parseResponse,
            );
      final metadataJson = _getFirstMetadataJsonFromData(data);
      final extras = await _parsePlaybackExtrasFromMetadataJson(
        metadataJson,
        introPattern: introPattern,
        creditsPattern: creditsPattern,
        forceChapterFallback: forceChapterFallback,
      );
      return await plexApplyCreditsDetectionPreference(
        extras,
        metadataJson,
        loadMetadataJson: (ratingKey) => _fetchSharedMetadataRow(ratingKey, requestContext: requestContext),
      );
    } catch (e) {
      appLogger.w('Failed to get playback extras', error: e);
      return PlaybackExtras(chapters: [], markers: []);
    }
  }

  Future<Map<String, dynamic>?> _fetchSharedMetadataRow(
    String ratingKey, {
    required ({ServerId cacheScope, Map<String, String> headers}) requestContext,
  }) async {
    final cacheKey = '/library/metadata/$ratingKey';
    final data = await fetchWithCacheFirst<Map<String, dynamic>>(
      cacheScope: requestContext.cacheScope,
      cacheKey: cacheKey,
      networkCall: () => _http.get(
        cacheKey,
        queryParameters: {'includeChapters': 1, 'includeMarkers': 1, 'checkFiles': 1, 'includeStreams': 1},
        headers: requestContext.headers,
      ),
      parseCache: (cached) => cached as Map<String, dynamic>?,
      parseResponse: (response) => response.data as Map<String, dynamic>?,
    );
    return _getFirstMetadataJsonFromData(data);
  }

  Future<PlaybackExtras> _parsePlaybackExtrasFromMetadataJson(
    Map<String, dynamic>? metadataJson, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async => plexPlaybackExtrasFromCacheJson(
    metadataJson,
    classifier: await ChapterMarkerClassifier.bundled,
    introPattern: introPattern,
    creditsPattern: creditsPattern,
    forceChapterFallback: forceChapterFallback,
  );

  PlexVideoPlaybackData parseVideoPlaybackDataFromJson(
    Map<String, dynamic>? metadataJson, {
    int mediaIndex = 0,
    String? selectedMediaSourceId,
    String? preferredVersionSignature,
    Duration? position,
  }) {
    return parsePlexVideoPlaybackDataFromJson(
      metadataJson,
      baseUrl: config.baseUrl,
      token: config.token,
      mediaIndex: mediaIndex,
      selectedMediaSourceId: selectedMediaSourceId,
      preferredVersionSignature: preferredVersionSignature,
      position: position,
      onVersionFallback: (requested, fallback) {
        appLogger.w('Version $requested inaccessible/missing — falling back to version $fallback');
      },
    );
  }

  static const _invalidPlaybackMetadataMessage = 'Malformed Plex playback metadata';

  Map<String, dynamic>? _validatedPlaybackMetadataJson(Map<String, dynamic>? data) {
    if (data == null) return null;
    final container = data['MediaContainer'];
    if (container is! Map<String, dynamic>) {
      throw const FormatException(_invalidPlaybackMetadataMessage);
    }

    final metadata = _playbackMapCollection(container['Metadata'], allowSingleton: false);
    if (metadata.isEmpty) return null;
    final selectedMetadata = metadata.first;
    final media = _playbackMapCollection(selectedMetadata['Media']);
    for (final mediaEntry in media) {
      _playbackMapCollection(mediaEntry['Part']);
    }
    return selectedMetadata;
  }

  List<Map<String, dynamic>> _playbackMapCollection(Object? value, {bool allowSingleton = true}) {
    if (value == null) return const [];
    if (allowSingleton && value is Map<String, dynamic>) return [value];
    if (value is List) {
      if (value.isEmpty) return const [];
      final maps = value.whereType<Map<String, dynamic>>().toList(growable: false);
      if (maps.isNotEmpty) return maps;
    }
    throw const FormatException(_invalidPlaybackMetadataMessage);
  }

  Future<PlexVideoPlaybackData> getVideoPlaybackData(
    String ratingKey, {
    int mediaIndex = 0,
    String? selectedMediaSourceId,
    String? preferredVersionSignature,
    Duration? position,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final freshRow = await cache.getIfFresh(
        ServerId(cacheServerId),
        '/library/metadata/$ratingKey',
        maxAge: playbackMetadataCacheFreshness,
      );
      if (freshRow != null) {
        try {
          final cachedMetadataJson = _validatedPlaybackMetadataJson(freshRow);
          if (cachedMetadataJson != null && _plexMetadataHasStreamDetail(cachedMetadataJson)) {
            return parseVideoPlaybackDataFromJson(
              cachedMetadataJson,
              mediaIndex: mediaIndex,
              selectedMediaSourceId: selectedMediaSourceId,
              preferredVersionSignature: preferredVersionSignature,
              position: position,
            );
          }
        } on FormatException {
        }
      }
    }
    final data = await fetchWithCacheFallback<Map<String, dynamic>>(
      cacheKey: '/library/metadata/$ratingKey',
      networkCall: () => _http.get(
        '/library/metadata/$ratingKey',
        queryParameters: {'includeMarkers': 1, 'includeChapters': 1, 'checkFiles': 1, 'includeStreams': 1},
      ),
      parseCache: (cached) => cached as Map<String, dynamic>?,
      parseResponse: (response) => response.data as Map<String, dynamic>?,
    );
    final metadataJson = _validatedPlaybackMetadataJson(data);
    return parseVideoPlaybackDataFromJson(
      metadataJson,
      mediaIndex: mediaIndex,
      selectedMediaSourceId: selectedMediaSourceId,
      preferredVersionSignature: preferredVersionSignature,
      position: position,
    );
  }

  @override
  Future<MediaFileInfo?> getFileInfo(MediaItem item) => _fetchFileInfo(item.id);

  Future<MediaFileInfo?> _fetchFileInfo(String ratingKey) async {
    try {
      final requestContext = _captureCacheFirstRequestContext();
      var metadataJson = await _fetchRawMetadataJsonCacheFirst(ratingKey, requestContext);
      if (!_plexMetadataHasStreamDetail(metadataJson) && !isOfflineMode) {
        metadataJson = await _refetchRawMetadataJson(ratingKey, requestContext) ?? metadataJson;
      }
      return parsePlexFileInfoFromJson(metadataJson);
    } catch (e) {
      appLogger.e('Failed to get file info: $e');
      return null;
    }
  }

  static bool _plexMetadataHasStreamDetail(Map<String, dynamic>? metadataJson) {
    for (final media in flexibleMapList(metadataJson?['Media'])) {
      for (final part in flexibleMapList(media['Part'])) {
        if (!part.containsKey('Stream') || !part.containsKey('exists') || !part.containsKey('accessible')) {
          return false;
        }
      }
    }
    return true;
  }

  Future<Map<String, dynamic>?> _refetchRawMetadataJson(
    String ratingKey,
    ({ServerId cacheScope, Map<String, String> headers}) requestContext,
  ) async {
    final data = await fetchWithCacheFallback<Map<String, dynamic>>(
      cacheScope: requestContext.cacheScope,
      cacheKey: '/library/metadata/$ratingKey',
      networkCall: () => _http.get(
        '/library/metadata/$ratingKey',
        queryParameters: {'includeChapters': 1, 'includeMarkers': 1, 'checkFiles': 1, 'includeStreams': 1},
        headers: requestContext.headers,
      ),
      parseCache: (cached) => cached as Map<String, dynamic>?,
      parseResponse: (response) => response.data as Map<String, dynamic>?,
    );
    return _getFirstMetadataJsonFromData(data);
  }

  Future<Map<String, dynamic>?> _fetchRawMetadataJsonCacheFirst(
    String ratingKey, [
    ({ServerId cacheScope, Map<String, String> headers})? context,
  ]) async {
    final requestContext = context ?? _captureCacheFirstRequestContext();
    final data = await fetchWithCacheFirst<Map<String, dynamic>>(
      cacheScope: requestContext.cacheScope,
      cacheKey: '/library/metadata/$ratingKey',
      networkCall: () => _http.get(
        '/library/metadata/$ratingKey',
        queryParameters: {'includeChapters': 1, 'includeMarkers': 1, 'checkFiles': 1, 'includeStreams': 1},
        headers: requestContext.headers,
      ),
      parseCache: (cached) => cached as Map<String, dynamic>?,
      parseResponse: (response) => response.data as Map<String, dynamic>?,
    );
    return _getFirstMetadataJsonFromData(data);
  }

  Future<void> markAsWatched(String ratingKey) async {
    await _getWithFailover(
      '/:/scrobble',
      queryParameters: {'key': ratingKey, 'identifier': 'com.plexapp.plugins.library'},
    );
  }

  Future<void> markAsUnwatched(String ratingKey) async {
    await _getWithFailover(
      '/:/unscrobble',
      queryParameters: {'key': ratingKey, 'identifier': 'com.plexapp.plugins.library'},
    );
  }

  Future<void> updateProgress(
    String ratingKey, {
    required int time,
    required String state,
    int? duration,
    String? sessionIdentifier,
    PlaybackReportMetadata report = const PlaybackReportMetadata.live(),
  }) async {
    final response = await _http.post(
      '/:/timeline',
      queryParameters: {
        'ratingKey': ratingKey,
        'key': '/library/metadata/$ratingKey',
        'time': time,
        'state': state,
        'duration': ?duration,
        if (report.isOfflineReplay) 'offline': 1,
        if (report.recordedAt != null) 'updated': report.recordedAt!.millisecondsSinceEpoch ~/ 1000,
        if (report.willContinue != null) 'continuing': report.willContinue! ? 1 : 0,
      },
      headers: {'X-Plex-Session-Identifier': ?sessionIdentifier},
    );
    throwIfHttpError(response);
    if (state != 'stopped') {
      final container = _getMediaContainer(response);
      final terminationCode = flexibleInt(container?['terminationCode']);
      if (terminationCode != null) {
        final terminationText = container?['terminationText']?.toString();
        appLogger.w('Plex terminated playback session for $ratingKey (code $terminationCode): $terminationText');
        throw PlaybackSessionTerminatedException(code: terminationCode, reason: terminationText);
      }
    }
  }

  Future<void> pingTranscodeSession(String transcodeSessionId) async {
    try {
      await _http.get('/video/:/transcode/universal/ping', queryParameters: {'session': transcodeSessionId});
    } catch (e) {
      appLogger.d('Transcode keepalive ping failed', error: e);
    }
  }

  Future<void> removeFromOnDeck(String ratingKey) async {
    final response = await _http.put('/actions/removeFromContinueWatching', queryParameters: {'ratingKey': ratingKey});
    throwIfHttpError(response);
  }

  @override
  Future<bool> deleteMediaItem(MediaItem item) {
    return _wrapBoolApiCall(() => _http.delete('/library/metadata/${item.id}'), 'Failed to delete media item');
  }

  Map<String, dynamic> _parseSettingsMap(dynamic response) {
    final container = _getMediaContainer(response);
    if (container == null) return {};
    final settings = container['Setting'];
    if (settings == null) return {};
    final list = settings is List ? settings : [settings];
    return {for (final s in list) s['id'] as String: s['value']};
  }

  Future<void> fetchServerPrefs() async {
    try {
      final response = await _getWithFailover('/:/prefs');
      _serverPrefs = _parseSettingsMap(response);
      final settings = SettingsService.instanceOrNull;
      if (settings != null) {
        final pref = SettingsService.watchedThresholdPref(ServerId(serverId));
        if (settings.read(pref) != watchedThresholdPercent) {
          unawaited(settings.write(pref, watchedThresholdPercent));
        }
      }
    } catch (e) {
      appLogger.d('Failed to fetch server prefs: $e');
    }
  }

  Future<Map<String, dynamic>> getLibrarySectionPrefs(String sectionId) async {
    final response = await _getWithFailover('/library/sections/$sectionId/prefs');
    return _parseSettingsMap(response);
  }

  Future<List<MediaFilter>> getLibraryFilters(String sectionId) async {
    if (sectionId == 'shared') return [];
    final response = await _getWithFailover('/library/sections/$sectionId/filters');
    return _extractDirectoryList(response, MediaFilter.fromJson);
  }

  Future<List<LibraryFirstCharacter>> getFirstCharacters(
    String sectionId, {
    int? type,
    Map<String, dynamic>? filters,
  }) async {
    final queryParams = <String, dynamic>{};
    if (type != null) queryParams['type'] = type;
    if (filters != null) queryParams.addAll(filters);

    final response = await _getWithFailover(
      '/library/sections/$sectionId/firstCharacter',
      queryParameters: queryParams,
    );
    return _extractDirectoryList(response, (json) {
      return LibraryFirstCharacter(
        key: (json['key'] as String?) ?? '',
        title: (json['title'] as String?) ?? '',
        size: int.tryParse((json['size'] ?? '').toString()) ?? 0,
      );
    });
  }

  Future<List<MediaFilterValue>> getFilterValues(String filterKey) async {
    final response = await _getWithFailover(filterKey);
    return _extractDirectoryList(response, MediaFilterValue.fromJson);
  }

  @override
  Future<List<MediaSort>> fetchSortOptions(String sectionId, {String? libraryType}) async {
    if (sectionId == 'shared') {
      return [
        MediaSort(
          key: 'titleSort',
          descKey: 'titleSort:desc',
          title: t.libraries.sortLabels.title,
          defaultDirection: 'asc',
        ),
        MediaSort(
          key: 'taggingCreatedAt',
          descKey: 'taggingCreatedAt:desc',
          title: t.libraries.sortLabels.dateShared,
          defaultDirection: 'desc',
        ),
      ];
    }
    try {
      final musicType = switch (libraryType?.toLowerCase()) {
        'album' => PlexMetadataType.album,
        'track' => PlexMetadataType.track,
        _ => null,
      };
      final response = await _getWithFailover(
        '/library/sections/$sectionId/sorts',
        queryParameters: musicType == null ? null : {'type': musicType},
      );
      final sorts = _extractDirectoryList(response, MediaSort.fromJson);

      final base = sorts.isNotEmpty ? sorts : _getFallbackSorts(libraryType);
      return _withExtraSorts(base, libraryType);
    } catch (e) {
      appLogger.e('Failed to get library sorts: $e');
      return _withExtraSorts(_getFallbackSorts(libraryType), libraryType);
    }
  }

  List<MediaSort> _withExtraSorts(List<MediaSort> base, String? libraryType) {
    const typesWithExtraSorts = {'movie', 'show', 'clip'};
    if (!typesWithExtraSorts.contains(libraryType?.toLowerCase())) return base;

    final keys = base.map((s) => s.key).toSet();
    final extras = [
      _dateAddedSort(),
      MediaSort(
        key: 'viewCount',
        descKey: 'viewCount:desc',
        title: t.libraries.sortLabels.playCount,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'userRating',
        descKey: 'userRating:desc',
        title: t.libraries.sortLabels.userRating,
        defaultDirection: 'desc',
      ),
    ].where((s) => !keys.contains(s.key));

    return [...base, ...extras];
  }

  MediaSort _dateAddedSort() {
    return MediaSort(
      key: 'addedAt',
      descKey: 'addedAt:desc',
      title: t.libraries.sortLabels.dateAdded,
      defaultDirection: 'desc',
    );
  }

  List<MediaSort> _getFallbackSorts(String? libraryType) {
    final fallbackSorts = <MediaSort>[
      MediaSort(key: 'titleSort', title: t.libraries.sortLabels.title, defaultDirection: 'asc'),
      _dateAddedSort(),
    ];

    if (libraryType?.toLowerCase() == 'show') {
      fallbackSorts.add(
        MediaSort(
          key: 'episode.originallyAvailableAt',
          descKey: 'episode.originallyAvailableAt:desc',
          title: t.libraries.sortLabels.latestEpisodeAirDate,
          defaultDirection: 'desc',
        ),
      );
    }

    fallbackSorts.addAll([
      MediaSort(
        key: 'originallyAvailableAt',
        descKey: 'originallyAvailableAt:desc',
        title: t.libraries.sortLabels.releaseDate,
        defaultDirection: 'desc',
      ),
      MediaSort(key: 'rating', descKey: 'rating:desc', title: t.libraries.sortLabels.rating, defaultDirection: 'desc'),
    ]);

    return fallbackSorts;
  }

  Future<List<PlexHubDto>> _fetchHubs({
    required String path,
    required Map<String, dynamic> queryParameters,
    required String operation,
    required Duration deadline,
    required String failureLabel,
    int? librarySectionID,
    String? librarySectionTitle,
    bool Function(PlexMetadataDto)? filter,
    HubFetchDiagnostics? diagnostics,
  }) async {
    try {
      final response = await retryTransientMediaServerCall(
        operation: operation,
        deadline: deadline,
        call: (timeout, abort) => _getWithFailover(
          path,
          queryParameters: queryParameters,
          timeout: timeout,
          abort: abort,
          allowEndpointFailover: false,
        ),
      );
      final sid = serverId;
      final sname = serverName;
      final data = response.data as Map<String, dynamic>;
      return await tryIsolateRun(
        () => _processHubResponse(
          data,
          sid,
          sname,
          librarySectionID: librarySectionID,
          librarySectionTitle: librarySectionTitle,
          filter: filter,
        ),
      );
    } catch (e) {
      diagnostics?.recordFailure(e);
      appLogger.e('Failed to get $failureLabel: $e');
    }
    return [];
  }

  Future<List<PlexHubDto>> _getLibraryHubs(
    String sectionId, {
    int limit = defaultHubPreviewLimit,
    String? libraryName,
    HubFetchDiagnostics? diagnostics,
  }) => _fetchHubs(
    path: '/hubs/sections/$sectionId',
    queryParameters: {'count': limit, 'includeGuids': 1},
    operation: 'Plex library hubs',
    deadline: MediaServerTimeouts.libraryHubDeadline,
    failureLabel: 'library hubs',
    librarySectionID: _librarySectionIdFromString(sectionId),
    librarySectionTitle: libraryName,
    diagnostics: diagnostics,
    filter: _videoOrMusicHubItem,
  );

  Future<List<PlexHubDto>> _getGlobalHubs({int limit = defaultHubPreviewLimit, HubFetchDiagnostics? diagnostics}) =>
      _fetchHubs(
        path: _providerPromotedHubKey ?? _providerHomeHubKey ?? '/hubs',
        queryParameters: {'count': limit, 'includeGuids': 1},
        operation: 'Plex global hubs',
        deadline: MediaServerTimeouts.homeHubDeadline,
        failureLabel: 'global hubs',
        diagnostics: diagnostics,
      );

  Future<List<PlexHubDto>> _getRelatedHubs(String ratingKey, {int count = 10}) => _fetchHubs(
    path: '/hubs/metadata/$ratingKey/related',
    queryParameters: {'count': count},
    operation: 'Plex related hubs',
    deadline: MediaServerTimeouts.libraryHubDeadline,
    failureLabel: 'related hubs',
    filter: _videoOrCollectionHubItem,
  );

  static final RegExp _collectionChildrenPath = RegExp(r'^/library/collections/[^/]+/children/?$');

  int _hubRequestPageSize(String hubKey) {
    final path = Uri.tryParse(hubKey)?.path ?? hubKey;
    return _collectionChildrenPath.hasMatch(path)
        ? _PlexCollectionMethods._collectionChildrenMaxPageSize
        : _fetchAllPageSize;
  }

  Future<List<PlexMetadataDto>> _getHubContent(String hubKey) async {
    try {
      final hubSectionID = _librarySectionIdFromString(hubKey);
      final items = await _fetchAllPages(
        (start, size, abort) =>
            _fetchPaginatedList(hubKey, start: start, size: size, abort: abort, librarySectionID: hubSectionID),
        pageSize: _hubRequestPageSize(hubKey),
      );
      return items.where(_videoOrMusicHubItem).toList();
    } catch (e, st) {
      appLogger.e('Failed to get hub content', error: e, stackTrace: st);
      return [];
    }
  }

  Future<_LibraryContentResult> _getHubContentPage(
    String hubKey, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final filteredOffset = start ?? 0;
    final pageSize = size ?? _fetchAllPageSize;
    final maxRawPageSize = _hubRequestPageSize(hubKey);
    final rawPageSize = maxRawPageSize < _fetchAllPageSize
        ? maxRawPageSize
        : (pageSize > _fetchAllPageSize ? pageSize : _fetchAllPageSize);
    final hubSectionID = _librarySectionIdFromString(hubKey);
    final pageItems = <PlexMetadataDto>[];
    var rawOffset = 0;
    var filteredSeen = 0;
    var rawTotal = 0;
    var rawFinished = false;

    while (pageItems.length < pageSize && !rawFinished) {
      final result = await _fetchPaginatedList(
        hubKey,
        start: rawOffset,
        size: rawPageSize,
        abort: abort,
        librarySectionID: hubSectionID,
      );
      rawTotal = result.totalSize;
      final rawItems = result.items;
      rawOffset += rawItems.length;

      for (final item in rawItems) {
        if (!_videoOrMusicHubItem(item)) continue;
        if (filteredSeen >= filteredOffset && pageItems.length < pageSize) {
          pageItems.add(item);
        }
        filteredSeen++;
      }

      rawFinished = rawItems.isEmpty || rawOffset >= rawTotal;
    }

    final totalSize = rawFinished ? filteredSeen : filteredOffset + pageItems.length + 1;
    return _LibraryContentResult(items: pageItems, totalSize: totalSize);
  }

  List<PlexMetadataDto> _extractMetadataAndDirectories(
    MediaServerResponse response, {
    int? librarySectionID,
    String? librarySectionTitle,
  }) {
    final List<PlexMetadataDto> items = [];
    final container = _getMediaContainer(response);

    if (container != null) {
      final containerSectionID = _librarySectionIdFromJson(container) ?? librarySectionID;
      final containerSectionTitle = _librarySectionTitleFromJson(container) ?? librarySectionTitle;
      if (container['Metadata'] != null) {
        for (final json in container['Metadata'] as List) {
          try {
            items.add(
              _createTaggedMetadataWithLibrary(
                json as Map<String, dynamic>,
                librarySectionID: containerSectionID,
                librarySectionTitle: containerSectionTitle,
              ),
            );
          } catch (e) {
            appLogger.d('Using minimal parsing for metadata item: $e');
            try {
              items.add(
                PlexMetadataDto(
                  ratingKey: json['key'] ?? json['ratingKey'] ?? '',
                  key: json['key'] ?? '',
                  type: json['type'] ?? 'folder',
                  title: json['title'] ?? 'Untitled',
                  thumb: json['thumb'],
                  art: json['art'],
                  year: json['year'],
                  librarySectionID: _librarySectionIdFromJson(json) ?? containerSectionID,
                  librarySectionTitle: _librarySectionTitleFromJson(json) ?? containerSectionTitle,
                  serverId: serverId,
                  serverName: serverName,
                ),
              );
            } catch (e2) {
              appLogger.e('Failed to parse metadata item: $e2');
            }
          }
        }
      }

      if (container['Directory'] != null) {
        for (final json in container['Directory'] as List) {
          try {
            items.add(
              _createTaggedMetadataWithLibrary(
                json as Map<String, dynamic>,
                librarySectionID: containerSectionID,
                librarySectionTitle: containerSectionTitle,
              ),
            );
          } catch (e) {
            try {
              items.add(
                PlexMetadataDto(
                  ratingKey: json['key'] ?? json['ratingKey'] ?? '',
                  key: json['key'] ?? '',
                  type: json['type'] ?? 'folder',
                  title: json['title'] ?? 'Untitled',
                  thumb: json['thumb'],
                  art: json['art'],
                  librarySectionID: _librarySectionIdFromJson(json) ?? containerSectionID,
                  librarySectionTitle: _librarySectionTitleFromJson(json) ?? containerSectionTitle,
                  serverId: serverId,
                  serverName: serverName,
                ),
              );
            } catch (e2) {
              appLogger.e('Failed to parse directory item: $e2');
            }
          }
        }
      }
    }

    return items;
  }

  Future<List<PlexMetadataDto>> _getLibraryFolders(String sectionId) async {
    final response = await _getWithFailover(
      '/library/sections/$sectionId/folder',
      queryParameters: {'includeCollections': 0},
    );
    return _extractMetadataAndDirectories(response, librarySectionID: _librarySectionIdFromString(sectionId));
  }

  Future<List<PlexMetadataDto>> _getFolderChildren(
    String folderKey, {
    String? librarySectionID,
    String? librarySectionTitle,
  }) async {
    final response = await _getWithFailover(folderKey);
    return _extractMetadataAndDirectories(
      response,
      librarySectionID: _librarySectionIdFromString(folderKey) ?? _librarySectionIdFromString(librarySectionID),
      librarySectionTitle: librarySectionTitle,
    );
  }

  @override
  Future<void> scanLibrary(String sectionId) async {
    await _getWithFailover('/library/sections/$sectionId/refresh');
  }

  @override
  Future<void> refreshLibraryMetadata(String sectionId) async {
    await _getWithFailover('/library/sections/$sectionId/refresh?force=1');
  }

  Future<void> emptyLibraryTrash(String sectionId) async {
    final response = await _http.put('/library/sections/$sectionId/emptyTrash');
    throwIfHttpError(response);
  }

  Future<void> analyzeLibrary(String sectionId) async {
    await _getWithFailover('/library/sections/$sectionId/analyze');
  }

  static String generateSessionIdentifier() => session_id.generateSessionIdentifier();

  static void _coerceNumericFields(Map<String, dynamic> json) {
    const numericKeys = [
      'duration',
      'year',
      'addedAt',
      'updatedAt',
      'lastViewedAt',
      'parentIndex',
      'index',
      'viewOffset',
      'viewCount',
      'leafCount',
      'viewedLeafCount',
      'childCount',
      'rating',
      'audienceRating',
      'userRating',
      'ratingCount',
      'skipCount',
      'lastRatedAt',
    ];
    for (final key in numericKeys) {
      final val = json[key];
      if (val is String) {
        json[key] = num.tryParse(val);
      }
    }
  }

  Future<bool> serverSupportsVideoTranscoding() {
    final cached = _serverTranscoderCached;
    if (cached != null) return Future.value(cached);
    return _serverTranscoderPending ??= _fetchTranscoderCapability();
  }

  bool get serverSupportsVideoTranscodingCached => _serverTranscoderCached ?? true;

  Future<bool> _fetchTranscoderCapability() async {
    try {
      final response = await _http.get('/', timeout: const Duration(seconds: 5));
      final container = _getMediaContainer(response);
      final value = container?['transcoderVideo'];
      final supported = _parsePlexTranscoderVideoCapability(value) ?? true;
      _serverTranscoderCached = supported;
      return supported;
    } catch (e) {
      appLogger.w('Failed to query server transcoder capability', error: e);
      _serverTranscoderCached = true;
      return true;
    }
  }

  Future<({String? startPath, TranscodeDecisionOutcome outcome})> buildTranscodeStartPath({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required TranscodeQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
    int? audioStreamId,
    MediaSubtitleTrack? selectedSubtitleTrack,
    int? partId,
    bool withholdDirectPlay = false,
  }) async {
    try {
      await selectSubtitleStreamForBurn(partId: partId, track: selectedSubtitleTrack);
      Map<String, String> paramsFor({required bool useTsFallbackTarget}) => _buildTranscodeParams(
        ratingKey: ratingKey,
        mediaIndex: mediaIndex,
        partIndex: partIndex,
        preset: preset,
        sessionIdentifier: sessionIdentifier,
        transcodeSessionId: transcodeSessionId,
        audioStreamId: audioStreamId,
        selectedSubtitleTrack: selectedSubtitleTrack,
        useTsFallbackTarget: useTsFallbackTarget,
        withholdDirectPlay: withholdDirectPlay,
      );

      final primary = await _runTranscodeDecision(
        startEndpoint: _plexVideoHlsStartEndpoint,
        allParams: paramsFor(useTsFallbackTarget: false),
        isOriginal: preset.isOriginal,
        requiredContainer: _plexHlsVodContainer,
      );
      if (primary.containerHonored) {
        return (startPath: primary.startPath, outcome: primary.outcome);
      }

      appLogger.i('Retrying transcode decision with the TS fallback profile');
      final fallback = await _runTranscodeDecision(
        startEndpoint: _plexVideoHlsStartEndpoint,
        allParams: paramsFor(useTsFallbackTarget: true),
        isOriginal: preset.isOriginal,
        requiredContainer: _plexHlsVodTsContainer,
      );
      if (fallback.containerHonored) {
        return (startPath: fallback.startPath, outcome: fallback.outcome);
      }
      appLogger.w('Transcode decision honoured neither requested container; falling back to direct play');
      return (startPath: null, outcome: TranscodeDecisionOutcome.failed);
    } catch (e, st) {
      appLogger.e('Failed to build transcode start path', error: e, stackTrace: st);
      return (startPath: null, outcome: TranscodeDecisionOutcome.failed);
    }
  }

  @visibleForTesting
  Future<void> selectSubtitleStreamForBurn({required int? partId, required MediaSubtitleTrack? track}) async {
    final burnTarget = _selectedInternalSubtitleForHls(track);
    if (burnTarget == null) return;
    if (partId == null) {
      throw StateError('Cannot burn subtitle stream ${burnTarget.id}: no part id to select it on');
    }
    if (!await selectStreams(partId, subtitleStreamID: burnTarget.id)) {
      throw StateError('Server refused to select subtitle stream ${burnTarget.id} on part $partId for burn-in');
    }
  }

  Future<({String? startPath, TranscodeDecisionOutcome outcome})> buildMusicTranscodeStartPath({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required AudioQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
  }) async {
    try {
      final allParams = _buildMusicTranscodeParams(
        ratingKey: ratingKey,
        mediaIndex: mediaIndex,
        partIndex: partIndex,
        preset: preset,
        sessionIdentifier: sessionIdentifier,
        transcodeSessionId: transcodeSessionId,
      );
      final result = await _runTranscodeDecision(
        startEndpoint: _musicTranscodeStartEndpoint,
        allParams: allParams,
        isOriginal: preset.isOriginal,
      );
      return (startPath: result.startPath, outcome: result.outcome);
    } catch (e, st) {
      appLogger.e('Failed to build music transcode start path', error: e, stackTrace: st);
      return (startPath: null, outcome: TranscodeDecisionOutcome.failed);
    }
  }

  static const String _musicTranscodeStartEndpoint = '/music/:/transcode/universal/start.mp3';

  Future<({String? startPath, TranscodeDecisionOutcome outcome, bool containerHonored})> _runTranscodeDecision({
    required String startEndpoint,
    required Map<String, String> allParams,
    required bool isOriginal,
    String? requiredContainer,
  }) async {
    final decisionEndpoint = '${startEndpoint.substring(0, startEndpoint.lastIndexOf('/'))}/decision';

    final decisionResponse = await _http.get(
      decisionEndpoint,
      queryParameters: allParams,
      headers: const {'Accept-Language': 'en', 'Accept': 'application/json'},
    );

    final decisionBody = decisionResponse.data?.toString() ?? '<empty>';
    appLogger.i(
      'Transcode decision [${decisionResponse.statusCode}] body: '
      '${decisionBody.length > 2000 ? '${decisionBody.substring(0, 2000)}…' : decisionBody}',
    );

    if (decisionResponse.statusCode != 200) {
      appLogger.w('Transcode decision returned ${decisionResponse.statusCode}');
      return (startPath: null, outcome: TranscodeDecisionOutcome.failed, containerHonored: true);
    }

    final outcome = _parseTranscodeDecisionOutcome(decisionResponse.data, isOriginal: isOriginal);
    if (outcome == TranscodeDecisionOutcome.failed) {
      return (startPath: null, outcome: outcome, containerHonored: true);
    }

    var containerHonored = true;
    if (requiredContainer != null && outcome == TranscodeDecisionOutcome.transcodeOk) {
      final selected = _decisionSelectedContainer(decisionResponse.data);
      containerHonored = selected == requiredContainer;
      if (!containerHonored) {
        appLogger.w('Transcode decision did not honour container=$requiredContainer (got ${selected ?? 'none'})');
      }
    }

    return (
      startPath: _buildTranscodeStartPathFromParams(allParams, endpoint: startEndpoint),
      outcome: outcome,
      containerHonored: containerHonored,
    );
  }

  static String? _decisionSelectedContainer(dynamic data) {
    if (data is! Map) return null;
    final container = data['MediaContainer'];
    final metadata = container is Map ? container['Metadata'] : null;
    final media = metadata is List && metadata.isNotEmpty && metadata.first is Map
        ? (metadata.first as Map)['Media']
        : null;
    final selected = media is List && media.isNotEmpty && media.first is Map ? media.first as Map : null;
    return selected?['container']?.toString();
  }

  String _buildTranscodeStartPathFromParams(
    Map<String, String> params, {
    String endpoint = _plexVideoHlsStartEndpoint,
  }) {
    final startParams = Map<String, String>.from(params)..remove('X-Plex-Token');
    final startQuery = startParams.entries.map((e) => '${_plexEncode(e.key)}=${_plexEncode(e.value)}').join('&');
    return '$endpoint?$startQuery';
  }

  @visibleForTesting
  String buildTranscodeStartPathFromParamsForTesting(
    Map<String, String> params, {
    String endpoint = _plexVideoHlsStartEndpoint,
  }) {
    return _buildTranscodeStartPathFromParams(params, endpoint: endpoint);
  }

  Map<String, String> _buildTranscodeParams({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required TranscodeQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
    int? audioStreamId,
    MediaSubtitleTrack? selectedSubtitleTrack,
    bool useTsFallbackTarget = false,
    bool withholdDirectPlay = false,
  }) {
    final isOriginal = preset.isOriginal;
    final selectedInternalSubtitle = _selectedInternalSubtitleForHls(selectedSubtitleTrack);
    final clientProfileExtra = _buildPlexHlsClientProfileExtra(
      videoTranscodeTarget: useTsFallbackTarget ? _plexHlsVodTsVideoTranscodeTarget : _plexHlsVodVideoTranscodeTarget(),
      maxVideoBitrateKbps: !isOriginal ? preset.videoBitrateKbps : null,
    );

    return <String, String>{
      'hasMDE': '1',
      'path': '/library/metadata/$ratingKey',
      'mediaIndex': mediaIndex.toString(),
      'partIndex': partIndex.toString(),
      'protocol': _plexVideoHlsProtocol,
      'fastSeek': '1',
      'directPlay': selectedInternalSubtitle == null && isOriginal && !withholdDirectPlay ? '1' : '0',
      'directStream': isOriginal ? '1' : '0',
      'subtitleSize': '100',
      'audioBoost': '100',
      'location': 'lan',
      'addDebugOverlay': '0',
      'autoAdjustQuality': '0',
      if (preset.videoResolution != null) 'videoResolution': preset.videoResolution!,
      if (preset.videoQuality != null) 'videoQuality': preset.videoQuality!.toString(),
      'directStreamAudio': '1',
      'mediaBufferSize': '102400',
      'session': transcodeSessionId,
      'subtitles': selectedInternalSubtitle != null ? 'burn' : 'none',
      if (audioStreamId != null) 'audioStreamID': audioStreamId.toString(),
      'Accept-Language': 'en',
      'X-Plex-Session-Identifier': sessionIdentifier,
      'X-Plex-Client-Profile-Extra': clientProfileExtra,
      'X-Plex-Incomplete-Segments': '1',
      'X-Plex-Features': 'external-media,indirect-media',
      'X-Plex-Model': 'standalone',
      'X-Plex-Language': 'en',
      'X-Plex-Client-Profile-Name': 'Generic',
      ..._transcodeClientParams(),
    };
  }

  @visibleForTesting
  Map<String, String> buildTranscodeParamsForTesting({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required TranscodeQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
    int? audioStreamId,
    MediaSubtitleTrack? selectedSubtitleTrack,
    bool useTsFallbackTarget = false,
  }) {
    return _buildTranscodeParams(
      ratingKey: ratingKey,
      mediaIndex: mediaIndex,
      partIndex: partIndex,
      preset: preset,
      sessionIdentifier: sessionIdentifier,
      transcodeSessionId: transcodeSessionId,
      audioStreamId: audioStreamId,
      selectedSubtitleTrack: selectedSubtitleTrack,
      useTsFallbackTarget: useTsFallbackTarget,
    );
  }

  Map<String, String> _buildMusicTranscodeParams({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required AudioQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
  }) {
    const clientProfileExtra =
        'add-transcode-target(type=musicProfile&context=streaming'
        '&protocol=http&container=mp3&audioCodec=mp3)';

    return <String, String>{
      'hasMDE': '1',
      'path': '/library/metadata/$ratingKey',
      'mediaIndex': mediaIndex.toString(),
      'partIndex': partIndex.toString(),
      'protocol': 'http',
      'directPlay': '0',
      'directStream': '0',
      if (preset.bitrateKbps != null) 'musicBitrate': preset.bitrateKbps.toString(),
      'session': transcodeSessionId,
      'X-Plex-Session-Identifier': sessionIdentifier,
      'X-Plex-Client-Profile-Extra': clientProfileExtra,
      ..._transcodeClientParams(),
    };
  }

  Map<String, String> _transcodeClientParams() => <String, String>{
    'X-Plex-Product': config.product,
    'X-Plex-Version': config.version,
    'X-Plex-Client-Identifier': config.clientIdentifier,
    'X-Plex-Platform': _transcodePlatformName(),
    if (config.device != null) 'X-Plex-Device': config.device!,
    if (config.deviceName != null) 'X-Plex-Device-Name': config.deviceName!,
    if (config.token != null) 'X-Plex-Token': config.token!,
  };

  @visibleForTesting
  Map<String, String> buildMusicTranscodeParamsForTesting({
    required String ratingKey,
    required int mediaIndex,
    int partIndex = 0,
    required AudioQualityPreset preset,
    required String sessionIdentifier,
    required String transcodeSessionId,
  }) {
    return _buildMusicTranscodeParams(
      ratingKey: ratingKey,
      mediaIndex: mediaIndex,
      partIndex: partIndex,
      preset: preset,
      sessionIdentifier: sessionIdentifier,
      transcodeSessionId: transcodeSessionId,
    );
  }

  static String _transcodePlatformName() => 'Generic';

  static String _plexEncode(String value) {
    return Uri.encodeComponent(value)
        .replaceAll('(', '%28')
        .replaceAll(')', '%29')
        .replaceAll('*', '%2A')
        .replaceAll("'", '%27')
        .replaceAll('!', '%21');
  }

  TranscodeDecisionOutcome _parseTranscodeDecisionOutcome(dynamic data, {required bool isOriginal}) {
    try {
      Map<String, dynamic>? container;
      if (data is Map && data['MediaContainer'] is Map) {
        container = Map<String, dynamic>.from(data['MediaContainer'] as Map);
      } else if (data is Map<String, dynamic>) {
        container = data;
      }
      if (container == null) return TranscodeDecisionOutcome.failed;

      final general = flexibleInt(container['generalDecisionCode']);
      final transcode = flexibleInt(container['transcodeDecisionCode']);
      final mde = flexibleInt(container['mdeDecisionCode']);

      bool isError(int? code) => code != null && code >= 2000;
      if (isError(general) || isError(transcode) || isError(mde)) {
        appLogger.w('Transcode decision error codes: general=$general transcode=$transcode mde=$mde');
        return TranscodeDecisionOutcome.failed;
      }

      if (isOriginal) return TranscodeDecisionOutcome.transcodeOk;

      if (transcode == 1000) return TranscodeDecisionOutcome.directPlayOnly;
      if (transcode == 1001) return TranscodeDecisionOutcome.transcodeOk;
      if (general == 1001) return TranscodeDecisionOutcome.transcodeOk;
      if (general == 1000) return TranscodeDecisionOutcome.directPlayOnly;

      return TranscodeDecisionOutcome.transcodeOk;
    } catch (e) {
      appLogger.w('Failed to parse transcode decision', error: e);
      return TranscodeDecisionOutcome.failed;
    }
  }

  Future<void> _handleEndpointSwitch(String newBaseUrl, {bool persist = true}) async {
    LogRedactionManager.registerServerUrl(newBaseUrl);
    if (config.baseUrl != newBaseUrl) {
      appLogger.i('Applying Plex endpoint switch');
      _http.baseUrl = newBaseUrl;
      config = config.copyWith(baseUrl: newBaseUrl);
    }

    if (persist && _onEndpointChanged != null) {
      await _onEndpointChanged(newBaseUrl);
    }
  }

  Future<bool> _validateFailoverCandidate(String candidateBaseUrl, AbortController? abort) async {
    LogRedactionManager.registerServerUrl(candidateBaseUrl);
    final probe = MediaServerHttpClient(
      client: _endpointProbeHttpClientFactory?.call(),
      baseUrl: candidateBaseUrl,
      defaultHeaders: const {'Accept': 'application/json'},
      connectTimeout: MediaServerTimeouts.connectionRace,
    );
    try {
      final response = await probe.get('/identity', timeout: MediaServerTimeouts.connectionRace, abort: abort);
      if (response.statusCode != 200) return false;
      return _getMediaContainer(response)?['machineIdentifier']?.toString() == serverId;
    } finally {
      probe.close();
    }
  }

  Future<bool> applyProfileUpdate({required String newToken, required PlexProfileScopeId newProfileScopeId}) async {
    final generation = ++_profileUpdateGeneration;
    final candidateHeaders = Map<String, String>.unmodifiable(config.copyWith(token: newToken).headers);
    try {
      final identityResponse = await _getWithFailover(
        '/',
        headers: candidateHeaders,
        timeout: MediaServerTimeouts.plexProbe,
      );
      final machineIdentifier = _getMediaContainer(identityResponse)?['machineIdentifier']?.toString();
      if (machineIdentifier != serverId) {
        throw MediaServerUrlException(
          'Plex profile token resolved to an unexpected server identity',
          display: t.profiles.tokenIdentityMismatch,
        );
      }
      if (generation != _profileUpdateGeneration) return false;

      var providers = _PlexMediaProviderState.empty;
      try {
        providers = await _fetchMediaProviders(headers: candidateHeaders);
      } catch (e) {
        appLogger.w('Profile provider discovery failed; clearing profile-scoped provider state', error: e);
      }
      if (generation != _profileUpdateGeneration) return false;

      final authenticationChanged = config.token != newToken || profileScopeId != newProfileScopeId;
      config = config.copyWith(token: newToken);
      profileScopeId = newProfileScopeId;
      _http.defaultHeaders = Map.of(config.headers);
      LogRedactionManager.registerToken(newToken);
      _commitMediaProviders(providers);
      if (authenticationChanged) _authenticationSessionId = Object();
      return true;
    } catch (_) {
      if (generation != _profileUpdateGeneration) return false;
      rethrow;
    }
  }

  void applyLanguageUpdate(String languageCode) {
    if (config.languageCode == languageCode) return;
    config = config.copyWith(languageCode: languageCode);
    _http.defaultHeaders = Map.of(config.headers);
  }


  @override
  MediaBackend get backend => MediaBackend.plex;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex.copyWith(
    videoTranscoding: serverSupportsVideoTranscodingCached,
  );

  @override
  LibraryEventChannel? createLibraryEventChannel() {
    return PlexLibraryEventSocket(serverId: serverId, baseUrl: () => _http.baseUrl, token: () => config.token);
  }

  @override
  Future<List<MediaLibrary>> fetchLibraries() async {
    final libraries = await _getLibraries();
    return libraries.map((l) => PlexMappers.mediaLibrary(l)).toList();
  }

  @override
  Future<MediaItem?> fetchItem(String id) async {
    try {
      final (:metadata, onDeckEpisode: _) = await _getMetadataWithImages(
        id,
        shouldFallback: _shouldFallbackPlexItemLookup,
      );
      return metadata == null ? null : PlexMappers.mediaItem(metadata);
    } on MediaServerHttpException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<MediaItem?> fetchEditableItem(String id) async {
    final MediaServerResponse response;
    try {
      response = await _getWithFailover('/library/metadata/$id');
    } on MediaServerHttpException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
    final metadataJson = _getFirstMetadataJson(response);
    if (metadataJson == null) return null;
    final container = _getMediaContainer(response);
    final metadata = _tagMetadataWithLibrary(
      PlexMetadataDto.fromJsonWithImages(metadataJson),
      librarySectionID: _librarySectionIdFromJson(metadataJson) ?? _librarySectionIdFromJson(container),
      librarySectionTitle: _librarySectionTitleFromJson(metadataJson) ?? _librarySectionTitleFromJson(container),
    );
    return PlexMappers.mediaItem(metadata);
  }

  @override
  Future<List<MediaItem>> fetchChildren(String parentId) async {
    final children = await _getChildren(parentId);
    return children.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  @override
  Future<LibraryPage<MediaItem>> fetchChildrenPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final result = await _getChildrenPage(parentId, start: start, size: size, abort: abort);
    return LibraryPage<MediaItem>(
      items: result.items.map((m) => PlexMappers.mediaItem(m)).toList(),
      totalCount: result.totalSize,
      offset: start ?? 0,
    );
  }

  @override
  Future<List<MediaItem>> fetchPlayableDescendants(String parentId) async {
    if (await _fetchItemKind(parentId) == MediaKind.album) {
      return fetchChildren(parentId);
    }
    final leaves = await _fetchAllPages(
      (start, size, abort) => _getGrandchildrenPage(parentId, start: start, size: size, abort: abort),
    );
    return leaves.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  Future<MediaKind> _fetchItemKind(String ratingKey) async {
    try {
      final metadataJson = await _fetchRawMetadataJsonCacheFirst(ratingKey);
      return MediaKind.fromString(metadataJson?['type'] as String?);
    } catch (e) {
      appLogger.w('Failed to resolve item kind for $ratingKey', error: e);
      return MediaKind.unknown;
    }
  }

  @override
  Future<LibraryPage<MediaItem>> fetchPlayableDescendantsPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final result = await _getGrandchildrenPage(parentId, start: start, size: size, abort: abort);
    return LibraryPage<MediaItem>(
      items: result.items.map((m) => PlexMappers.mediaItem(m)).toList(),
      totalCount: result.totalSize,
      offset: start ?? 0,
    );
  }

  @override
  Future<List<MediaItem>?> fetchClientSideEpisodeQueue(String seriesId) async {
    final episodes = await fetchPlayableDescendants(seriesId);
    sortEpisodesByWatchOrder(episodes);
    return episodes;
  }

  @override
  Future<List<MediaItem>> fetchArtistAlbums(MediaItem artist) async {
    final embeddedSectionId = artist.libraryId;
    final sectionId = embeddedSectionId != null && embeddedSectionId.isNotEmpty
        ? embeddedSectionId
        : (await _getMetadataWithImages(artist.id)).metadata?.librarySectionID?.toString();
    if (sectionId == null || sectionId.isEmpty) {
      throw StateError('Plex artist ${artist.id} is missing a library section ID');
    }

    final cacheKey = '/library/metadata/${artist.id}/children';
    final metadata = await fetchWithCacheFallback<List<PlexMetadataDto>>(
      cacheKey: cacheKey,
      networkCall: () => _getAllPagesResponse(
        '/library/sections/$sectionId/all',
        queryParameters: {'type': PlexMetadataType.album, 'artist.id': artist.id, 'sort': 'album.year:desc'},
      ),
      parseCache: (cachedData) => _parseMetadataListFromCachedResponse(cachedData),
      parseResponse: (response) => _extractMetadataList(response),
    );
    return (metadata ?? const <PlexMetadataDto>[]).map((item) => PlexMappers.mediaItem(item)).toList();
  }

  @override
  Future<List<ArtistDiscographyGroup>> fetchArtistDiscography(MediaItem artist) async {
    final albums = await fetchArtistAlbums(artist);
    if (albums.length <= 1) {
      return [if (albums.isNotEmpty) ArtistDiscographyGroup(kind: DiscographyGroupKind.albums, items: albums)];
    }

    final Map<String, DiscographyGroupKind> kinds;
    try {
      kinds = await _fetchDiscographyKinds(artist.id, [for (final album in albums) album.id]);
    } catch (e) {
      appLogger.w('Discography tag fetch failed for artist ${artist.id}, degrading to a flat albums list', error: e);
      return [ArtistDiscographyGroup(kind: DiscographyGroupKind.albums, items: albums)];
    }
    return buildArtistDiscographyGroups(albums, (album) => kinds[album.id] ?? DiscographyGroupKind.albums);
  }

  static const _discographyTagChunkSize = 100;

  Future<Map<String, DiscographyGroupKind>> _fetchDiscographyKinds(String artistId, List<String> albumIds) async {
    final chunks = [
      for (var i = 0; i < albumIds.length; i += _discographyTagChunkSize)
        albumIds.sublist(
          i,
          i + _discographyTagChunkSize > albumIds.length ? albumIds.length : i + _discographyTagChunkSize,
        ),
    ];
    final results = await Future.wait([
      for (final (index, chunk) in chunks.indexed)
        fetchWithCacheFallback<List<PlexMetadataDto>>(
          cacheKey: '/library/metadata/$artistId/discography-tags/$index',
          networkCall: () => _http.get(
            '/library/metadata/${chunk.join(',')}',
            queryParameters: {'X-Plex-Container-Start': 0, 'X-Plex-Container-Size': chunk.length},
          ),
          parseCache: (cachedData) => _parseMetadataListFromCachedResponse(cachedData),
          parseResponse: (response) => _extractMetadataList(response),
        ),
    ]);
    return {
      for (final metadata in results)
        for (final dto in metadata ?? const <PlexMetadataDto>[]) dto.ratingKey: PlexMappers.discographyKind(dto),
    };
  }

  @override
  Future<List<MediaItem>> fetchAlbumTracks(String albumId) => fetchChildren(albumId);

  @override
  Future<List<MediaItem>> fetchInstantMix(String itemId, {int limit = 100}) async {
    final stationUri = '${await buildMetadataUri(itemId)}/station/${const Uuid().v4()}?type=${PlexMetadataType.track}';
    final queue = await createPlayQueue(uri: stationUri, type: 'audio');
    final tracks = queue.items ?? const <MediaItem>[];
    return tracks.length > limit ? tracks.sublist(0, limit) : tracks;
  }

  @override
  Future<Lyrics?> fetchLyrics(MediaItem track) async {
    try {
      var metadataJson = await _fetchRawMetadataJsonCacheFirst(track.id);
      var streamKey = _findLyricStreamKey(metadataJson);
      if (streamKey == null && !_hasStreamMetadata(metadataJson) && !isOfflineMode) {
        final response = await _getWithFailover(
          '/library/metadata/${track.id}',
          queryParameters: {'checkFiles': 1, 'includeStreams': 1},
        );
        metadataJson = _getFirstMetadataJson(response);
        streamKey = _findLyricStreamKey(metadataJson);
      }
      if (streamKey == null) return null;
      final response = await _getWithFailover(
        streamKey,
        queryParameters: {'format': 'xml'},
        headers: const {'Accept': 'application/xml'},
      );
      return parsePlexLyricsResponse(response.data);
    } catch (e, stackTrace) {
      appLogger.w('Failed to fetch lyrics for ${track.id}', error: e, stackTrace: stackTrace);
      return null;
    }
  }

  String? _findLyricStreamKey(Map<String, dynamic>? metadataJson) {
    String? fallbackKey;
    for (final media in flexibleList(metadataJson?['Media']) ?? const <dynamic>[]) {
      if (media is! Map) continue;
      for (final part in flexibleList(media['Part']) ?? const <dynamic>[]) {
        if (part is! Map) continue;
        for (final stream in flexibleList(part['Stream']) ?? const <dynamic>[]) {
          if (stream is! Map) continue;
          if (flexibleInt(stream['streamType']) != PlexStreamType.lyrics) {
            continue;
          }
          final key = stream['key']?.toString();
          if (key == null || key.isEmpty) continue;
          final format = (stream['format'] ?? stream['codec'])?.toString().toLowerCase();
          if (format == 'lrc') return key;
          fallbackKey ??= key;
        }
      }
    }
    return fallbackKey;
  }

  bool _hasStreamMetadata(Map<String, dynamic>? metadataJson) {
    for (final media in flexibleList(metadataJson?['Media']) ?? const <dynamic>[]) {
      if (media is! Map) continue;
      for (final part in flexibleList(media['Part']) ?? const <dynamic>[]) {
        if (part is Map && part.containsKey('Stream')) return true;
      }
    }
    return false;
  }

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async {
    try {
      final data = await getVideoPlaybackData(
        options.metadata.id,
        mediaIndex: options.selectedMediaIndex,
        selectedMediaSourceId: options.selectedMediaSourceId,
        preferredVersionSignature: options.preferredVersionSignature,
        position: options.startPosition,
      );

      if (!data.hasValidVideoUrl) {
        throw PlaybackException(t.messages.fileInfoNotAvailable, reason: PlaybackFailureReason.noPlayableSource);
      }
      final carriedAudioTrack = options.selectedAudioStreamId == null ? options.preferredAudioTrack : null;
      final carriedAudioStreamId = carriedAudioTrack == null || data.mediaInfo == null
          ? null
          : findSourceAudioTrackForIntent(carriedAudioTrack, data.mediaInfo!.audioTracks)?.id;

      final isTrack = options.metadata.kind == MediaKind.track;
      final audioPreset = options.audioQualityPreset ?? AudioQualityPreset.original;
      final sourceCodecRefused = !isTrack && _sourceCodecRefused(data);
      final wantTranscode = isTrack
          ? !audioPreset.isOriginal
          : sourceCodecRefused || options.forceTranscode || _presetNeedsTranscode(options.qualityPreset, data);
      if (wantTranscode && options.sessionIdentifier != null && options.transcodeSessionId != null) {
        if (isTrack) {
          final result = await buildMusicTranscodeStartPath(
            ratingKey: options.metadata.id,
            mediaIndex: data.selectedMediaIndex,
            partIndex: data.selectedPartIndex,
            preset: audioPreset,
            sessionIdentifier: options.sessionIdentifier!,
            transcodeSessionId: options.transcodeSessionId!,
          );

          if (result.outcome == TranscodeDecisionOutcome.transcodeOk && result.startPath != null) {
            final transcodeUrl = '${config.baseUrl}${result.startPath}'.withPlexToken(config.token);
            return PlaybackInitializationResult(
              availableVersions: data.availableVersions,
              videoUrl: transcodeUrl,
              mediaInfo: data.mediaInfo,
              isOffline: false,
              isTranscoding: true,
              playMethod: 'Transcode',
              playSessionId: options.sessionIdentifier,
              selectedMediaIndex: data.selectedMediaIndex,
            );
          }

          return _transcodeFallbackResult(data, result.outcome, options);
        }

        final resolvedAudioId = carriedAudioTrack == null
            ? _resolveAudioStreamId(options.selectedAudioStreamId, data.mediaInfo)
            : carriedAudioStreamId;
        final requestedSubtitleTrack = _resolveTranscodeSubtitleTrack(data.mediaInfo, options.preferredSubtitleTrack);
        final result = await buildTranscodeStartPath(
          ratingKey: options.metadata.id,
          mediaIndex: data.selectedMediaIndex,
          partIndex: data.selectedPartIndex,
          preset: options.qualityPreset,
          sessionIdentifier: options.sessionIdentifier!,
          transcodeSessionId: options.transcodeSessionId!,
          audioStreamId: resolvedAudioId,
          selectedSubtitleTrack: requestedSubtitleTrack,
          partId: data.mediaInfo?.partId,
          withholdDirectPlay: sourceCodecRefused || options.forceTranscode,
        );

        final burnUndeliverable =
            _requestsSubtitleBurn(requestedSubtitleTrack) &&
            _selectedInternalSubtitleForHls(requestedSubtitleTrack) == null;
        if (!burnUndeliverable && result.outcome == TranscodeDecisionOutcome.transcodeOk && result.startPath != null) {
          final transcodeUrl = '${config.baseUrl}${result.startPath}'.withPlexToken(config.token);
          final subtitleSidecars = _buildTranscodeSidecarSubtitles(data.mediaInfo);
          return PlaybackInitializationResult(
            availableVersions: data.availableVersions,
            videoUrl: transcodeUrl,
            mediaInfo: data.mediaInfo,
            subtitleSidecars: subtitleSidecars,
            isOffline: false,
            isTranscoding: true,
            activeAudioStreamId: resolvedAudioId,
            playMethod: 'Transcode',
            playSessionId: options.sessionIdentifier,
            selectedMediaIndex: data.selectedMediaIndex,
          );
        }

        if (options.forceTranscode) throw _forcedTranscodeUnavailable(result.outcome);
        return _transcodeFallbackResult(data, result.outcome, options, activeAudioStreamId: carriedAudioStreamId);
      }
      if (options.forceTranscode && !isTrack) throw _forcedTranscodeUnavailable(null);

      return PlaybackInitializationResult(
        availableVersions: data.availableVersions,
        videoUrl: _trackStreamUrl(data.videoUrl, options),
        mediaInfo: data.mediaInfo,
        subtitleSidecars: _buildExternalSubtitles(data.mediaInfo),
        isOffline: false,
        activeAudioStreamId: carriedAudioStreamId,
        playMethod: 'DirectPlay',
        playSessionId: options.sessionIdentifier,
        selectedMediaIndex: data.selectedMediaIndex,
      );
    } catch (error, stackTrace) {
      if (error is PlaybackException) rethrow;
      Error.throwWithStackTrace(classifyPlaybackFailure(error), stackTrace);
    }
  }

  bool _presetNeedsTranscode(TranscodeQualityPreset preset, PlexVideoPlaybackData data) {
    if (preset.isOriginal) return false;
    final settings = SettingsService.instanceOrNull;
    if (settings != null && !settings.read(SettingsService.directPlayCoveredQuality)) return true;
    final version = _selectedVersion(data);
    if (!preset.coversSource(bitrateKbps: version?.bitrate, heightPx: version?.resolutionHeight)) return true;
    appLogger.i(
      'Preset ${preset.name} covers the source (${version?.bitrate} kbps, '
      '${version?.resolutionHeight}p); playing the file directly',
    );
    return false;
  }

  bool _sourceCodecRefused(PlexVideoPlaybackData data) {
    final codec = RankedVideoCodec.fromServerCodec(_selectedVersion(data)?.videoCodec);
    if (codec == null || !VideoDecodeCapabilities.isRefusedByUser(codec)) return false;
    appLogger.i('Source codec ${codec.id} is refused in settings; transcoding');
    return true;
  }

  MediaVersion? _selectedVersion(PlexVideoPlaybackData data) =>
      data.selectedMediaIndex < data.availableVersions.length ? data.availableVersions[data.selectedMediaIndex] : null;

  PlaybackException _forcedTranscodeUnavailable(TranscodeDecisionOutcome? outcome) {
    appLogger.w(
      'Forced transcode unavailable (${outcome?.name ?? 'no transcode session'}); not falling back to the file',
    );
    return PlaybackException(t.messages.serverLimitBody, reason: PlaybackFailureReason.noPlayableSource);
  }

  PlaybackInitializationResult _transcodeFallbackResult(
    PlexVideoPlaybackData data,
    TranscodeDecisionOutcome outcome,
    PlaybackInitializationOptions options, {
    int? activeAudioStreamId,
  }) {
    final fallbackReason = outcome == TranscodeDecisionOutcome.directPlayOnly
        ? TranscodeFallbackReason.directPlayOnly
        : TranscodeFallbackReason.decisionFailed;
    appLogger.w('Transcode decision fell back to direct play: ${fallbackReason.name}');
    return PlaybackInitializationResult(
      availableVersions: data.availableVersions,
      videoUrl: _trackStreamUrl(data.videoUrl, options),
      mediaInfo: data.mediaInfo,
      subtitleSidecars: _buildExternalSubtitles(data.mediaInfo),
      isOffline: false,
      isTranscoding: false,
      fallbackReason: fallbackReason,
      activeAudioStreamId: activeAudioStreamId,
      playMethod: 'DirectPlay',
      playSessionId: options.sessionIdentifier,
      selectedMediaIndex: data.selectedMediaIndex,
    );
  }

  String? _trackStreamUrl(String? url, PlaybackInitializationOptions options) {
    final sessionIdentifier = options.sessionIdentifier;
    if (url == null || sessionIdentifier == null || options.metadata.kind != MediaKind.track) return url;
    final separator = url.contains('?') ? '&' : '?';
    return '$url${separator}X-Plex-Session-Identifier=${Uri.encodeQueryComponent(sessionIdentifier)}';
  }

  int? _resolveAudioStreamId(int? explicit, MediaSourceInfo? info) {
    if (explicit != null) return explicit;
    if (info == null) return null;
    final tracks = info.audioTracks;
    if (tracks.isEmpty) return null;
    for (final track in tracks) {
      if (track.selected) return track.id;
    }
    return tracks.first.id;
  }

  MediaSubtitleTrack? _selectedSubtitleTrack(MediaSourceInfo? info) {
    if (info == null) return null;
    for (final track in info.subtitleTracks) {
      if (track.selected) return track;
    }
    return null;
  }

  MediaSubtitleTrack? _resolveTranscodeSubtitleTrack(MediaSourceInfo? info, SubtitlePreference? preferred) {
    if (info == null) return null;
    switch (preferred) {
      case null:
        return _selectedSubtitleTrack(info);
      case SubtitleOffPreference():
        return null;
      case SubtitleIntentPreference(:final intent):
        return findSourceTrackForIntent(intent, info.subtitleTracks) ?? _selectedSubtitleTrack(info);
      case SubtitleTrackPreference(:final track):
        const sourcePrefix = 'source:';
        MediaSubtitleTrack? matched;
        if (track.id.startsWith(sourcePrefix)) {
          final sourceId = int.tryParse(track.id.substring(sourcePrefix.length));
          if (sourceId != null) {
            for (final row in info.subtitleTracks) {
              if (row.id == sourceId) {
                matched = row;
                break;
              }
            }
          }
        }
        matched ??= findPlexTrackForMpvSubtitle(track, info.subtitleTracks);
        return matched ?? _selectedSubtitleTrack(info);
    }
  }

  @visibleForTesting
  MediaSubtitleTrack? resolveTranscodeSubtitleTrackForTesting(MediaSourceInfo? info, SubtitlePreference? preferred) {
    return _resolveTranscodeSubtitleTrack(info, preferred);
  }

  MediaSubtitleTrack? _selectedInternalSubtitleForHls(MediaSubtitleTrack? track) {
    if (track == null) return null;
    if (track.key != null && track.key!.isNotEmpty) return null;
    return CodecUtils.isTranscodableSubtitleCodec(track.codec) ? track : null;
  }

  bool _requestsSubtitleBurn(MediaSubtitleTrack? track) => track != null && (track.key == null || track.key!.isEmpty);

  String? buildExternalSubtitleUrl(MediaSubtitleTrack track) {
    if (!track.isExternal || track.key == null || track.key!.isEmpty) {
      return null;
    }
    final token = config.token;
    if (token == null) return null;
    final ext = CodecUtils.getSubtitleExtension(track.codec);
    return '${config.baseUrl}${track.key}.$ext?encoding=utf-8&X-Plex-Token=$token';
  }

  String? _buildSidecarSubtitleUrl(MediaSubtitleTrack track) {
    if (track.key == null || track.key!.isEmpty) return null;
    final ext = CodecUtils.getSubtitleExtension(track.codec);
    final url = '${config.baseUrl}${track.key}.$ext?encoding=utf-8';
    final token = config.token;
    return token == null ? url : '$url&X-Plex-Token=$token';
  }

  SubtitleTrack _subtitleTrackFromMediaTrack(MediaSubtitleTrack track, String url) {
    return SubtitleTrack(
      id: 'external:$url',
      title: track.displayTitle ?? track.title ?? track.language ?? t.videoControls.subtitleTrack(n: track.id),
      language: track.languageCode,
      codec: track.codec,
      isDefault: track.selected,
      isForced: track.forced,
      isExternal: true,
      uri: url,
    );
  }

  List<PlaybackSubtitleSidecar> _buildTranscodeSidecarSubtitles(MediaSourceInfo? mediaInfo) {
    if (mediaInfo == null) return const [];

    final tracks = <PlaybackSubtitleSidecar>[];
    for (final sub in mediaInfo.subtitleTracks) {
      try {
        final directUrl = _buildSidecarSubtitleUrl(sub);
        if (directUrl == null) continue;
        tracks.add(
          PlaybackSubtitleSidecar(
            sourceStreamId: sub.id,
            track: _subtitleTrackFromMediaTrack(sub, directUrl),
            preload: true,
          ),
        );
      } catch (e) {
        appLogger.w('Failed to build sidecar subtitle for stream ${sub.id}', error: e);
      }
    }
    return tracks;
  }

  @visibleForTesting
  List<PlaybackSubtitleSidecar> buildTranscodeSidecarSubtitlesForTesting(MediaSourceInfo? mediaInfo) {
    return _buildTranscodeSidecarSubtitles(mediaInfo);
  }

  List<PlaybackSubtitleSidecar> _buildExternalSubtitles(MediaSourceInfo? mediaInfo) {
    final externalSubtitles = <PlaybackSubtitleSidecar>[];

    if (mediaInfo == null) {
      return externalSubtitles;
    }

    final externalTracks = mediaInfo.subtitleTracks.where((MediaSubtitleTrack track) => track.isExternal).toList();

    if (externalTracks.isNotEmpty) {
      appLogger.d('Found ${externalTracks.length} external subtitle track(s)');
    }

    for (final plexTrack in externalTracks) {
      try {
        final url = buildExternalSubtitleUrl(plexTrack);
        if (url == null) {
          appLogger.w('Could not build URL for external subtitle ${plexTrack.id}');
          continue;
        }

        externalSubtitles.add(
          PlaybackSubtitleSidecar(
            sourceStreamId: plexTrack.id,
            preload: true,
            track: SubtitleTrack.uri(
              url,
              title:
                  plexTrack.displayTitle ??
                  plexTrack.title ??
                  plexTrack.language ??
                  t.videoControls.subtitleTrack(n: plexTrack.id),
              language: plexTrack.languageCode,
              codec: plexTrack.codec,
              isDefault: plexTrack.selected,
              isForced: plexTrack.forced,
            ),
          ),
        );
      } catch (e) {
        appLogger.w('Failed to add external subtitle track ${plexTrack.id}', error: e);
      }
    }

    return externalSubtitles;
  }

  @override
  Future<LibraryFilterResult> fetchLibraryFiltersWithValues(String libraryId, {MediaKind? libraryKind}) async {
    if (libraryId == 'shared') return LibraryFilterResult.empty;
    final typeId = PlexMetadataType.forKind(libraryKind);
    try {
      final response = await _getWithFailover(
        '/library/sections/$libraryId/all',
        queryParameters: {'includeMeta': 1, ..._buildPaginationParams(0, 0), 'type': ?typeId},
      );
      final filters = _parseFilterMetadata(response, libraryId: libraryId, typeId: typeId);
      if (filters.isNotEmpty) return LibraryFilterResult(filters: filters, cachedValues: const {});
      appLogger.d('Plex section $libraryId returned no filter metadata; falling back to /filters');
    } on MediaServerHttpException catch (e, stackTrace) {
      if (e.isCancellation) rethrow;
      appLogger.w('Plex filter metadata unavailable for section $libraryId', error: e, stackTrace: stackTrace);
    }
    final legacy = await getLibraryFilters(libraryId);
    return LibraryFilterResult(filters: legacy, cachedValues: const {});
  }

  @override
  Future<List<LibraryGenre>> fetchLibraryGenres(String libraryId, {required MediaKind libraryKind}) async {
    final response = await _getWithFailover('/library/sections/$libraryId/categories');
    final directories = _getMediaContainer(response)?['Directory'];
    if (directories is! List) return const [];
    final genres = <LibraryGenre>[];
    for (final entry in directories.whereType<Map<String, dynamic>>()) {
      final title = entry['title'];
      final key = entry['key'];
      if (title is! String || title.isEmpty || key is! String) continue;
      final value = Uri.tryParse(key)?.queryParameters[MediaFilterField.genre];
      if (value == null || value.isEmpty) continue;
      final (:artPath, :accentRgb) = _splitCategoryThumb(entry['thumb']);
      genres.add(LibraryGenre(title: title, filterValue: value, artPath: artPath, accentRgb: accentRgb));
    }
    return genres;
  }

  static ({String? artPath, int? accentRgb}) _splitCategoryThumb(Object? thumb) {
    if (thumb is! String || thumb.isEmpty) return (artPath: null, accentRgb: null);
    final query = Uri.tryParse(thumb)?.queryParameters ?? const <String, String>{};
    final art = query['url'];
    final blend = query['blendColor'];
    return (
      artPath: art != null && art.isNotEmpty ? art : thumb,
      accentRgb: blend == null ? null : int.tryParse(blend, radix: 16),
    );
  }

  List<MediaFilter> _parseFilterMetadata(MediaServerResponse response, {required String libraryId, int? typeId}) {
    final meta = _getMediaContainer(response)?['Meta'];
    if (meta is! Map<String, dynamic>) return const [];

    final operatorsByFieldType = <String, List<LibraryFilterOperator>>{};
    final fieldTypes = meta['FieldType'];
    if (fieldTypes is List) {
      for (final entry in fieldTypes.whereType<Map<String, dynamic>>()) {
        final fieldType = entry['type'];
        final operators = entry['Operator'];
        if (fieldType is! String || operators is! List) continue;
        final parsed = operators
            .whereType<Map<String, dynamic>>()
            .map((op) => _plexOperatorFor(op['key']))
            .whereType<LibraryFilterOperator>()
            .toList();
        if (parsed.isNotEmpty) operatorsByFieldType[fieldType] = parsed;
      }
    }

    final types = meta['Type'];
    if (types is! List) return const [];
    Map<String, dynamic>? browsedType;
    for (final entry in types.whereType<Map<String, dynamic>>()) {
      final fields = entry['Field'];
      if (fields is! List || fields.isEmpty) continue;
      if (entry['active'] == true) {
        browsedType = entry;
        break;
      }
      browsedType ??= entry;
    }
    if (browsedType == null) return const [];

    final ownPrefix = '${browsedType['type']}.';
    final filters = <MediaFilter>[];
    for (final field in (browsedType['Field'] as List).whereType<Map<String, dynamic>>()) {
      final rawKey = field['key'];
      final fieldType = field['type'];
      final title = field['title'];
      if (rawKey is! String || rawKey.isEmpty || fieldType is! String || title is! String) continue;
      final wireField = rawKey.startsWith(ownPrefix) ? rawKey.substring(ownPrefix.length) : rawKey;
      final bareField = wireField.contains('.') ? wireField.split('.').last : wireField;
      filters.add(
        MediaFilter(
          filter: wireField,
          filterType: _plexFilterTypeFor(fieldType),
          key: _plexFilterValuesKey(fieldType, bareField, libraryId: libraryId, typeId: typeId),
          title: title,
          type: 'filter',
          operators: operatorsByFieldType[fieldType] ?? MediaFilter.defaultOperatorsFor(_plexFilterTypeFor(fieldType)),
          unit: MediaFilterUnit.fromPlexSubType(field['subType']),
        ),
      );
    }
    if (filters.isEmpty) return const [];

    if (typeId == PlexMetadataType.movie) {
      filters.add(
        MediaFilter(
          filter: MediaFilterField.file,
          filterType: MediaFilterType.string,
          key: '',
          title: t.libraries.filterCategories.filePath,
          type: 'filter',
          operators: const [LibraryFilterOperator.is_, LibraryFilterOperator.isNot],
        ),
      );
    }
    return filters;
  }

  static LibraryFilterOperator? _plexOperatorFor(Object? key) => switch (key) {
    '=' => LibraryFilterOperator.is_,
    '!=' => LibraryFilterOperator.isNot,
    '>>=' => LibraryFilterOperator.atLeast,
    '<<=' => LibraryFilterOperator.atMost,
    '==' => LibraryFilterOperator.matches,
    '!==' => LibraryFilterOperator.notMatches,
    '<=' => LibraryFilterOperator.beginsWith,
    '>=' => LibraryFilterOperator.endsWith,
    _ => null,
  };

  static String _plexFilterTypeFor(String plexFieldType) => switch (plexFieldType) {
    'boolean' => MediaFilterType.boolean,
    'integer' => MediaFilterType.integer,
    'date' => MediaFilterType.date,
    'string' => MediaFilterType.string,
    _ => MediaFilterType.tag,
  };

  static String _plexFilterValuesKey(String plexFieldType, String bareField, {required String libraryId, int? typeId}) {
    const listedIntegers = {'year', 'decade'};
    final listed = switch (plexFieldType) {
      'boolean' || 'string' || 'date' => false,
      'integer' => listedIntegers.contains(bareField),
      _ => true,
    };
    if (!listed) return '';
    final suffix = typeId == null ? '' : '?type=$typeId';
    return '/library/sections/$libraryId/$bareField$suffix';
  }

  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) => getPlaybackExtras(
    itemId,
    introPattern: introPattern,
    creditsPattern: creditsPattern,
    forceChapterFallback: forceChapterFallback,
    forceRefresh: forceRefresh,
  );

  @override
  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async {
    final cached = await cache.get(profileScopeId.cacheServerId, '/library/metadata/$itemId');
    if (cached == null) return null;
    final metadataJson = _getFirstMetadataJsonFromData(cached);
    if (metadataJson == null) return null;
    return _parsePlaybackExtrasFromMetadataJson(
      metadataJson,
      introPattern: introPattern,
      creditsPattern: creditsPattern,
      forceChapterFallback: forceChapterFallback,
    );
  }

  @override
  Future<MediaSourceInfo?> fetchCachedMediaSourceInfo(
    String itemId, {
    int mediaIndex = 0,
    String? mediaSourceId,
    String? preferredVersionSignature,
  }) async {
    final cached = await cache.get(profileScopeId.cacheServerId, '/library/metadata/$itemId');
    if (cached == null) return null;
    final metadataJson = _getFirstMetadataJsonFromData(cached);
    if (metadataJson == null) return null;
    return plexMediaSourceInfoFromCacheJson(
      metadataJson,
      mediaIndex: mediaIndex,
      mediaSourceId: mediaSourceId,
      preferredVersionSignature: preferredVersionSignature,
    );
  }

  @override
  Future<ScrubPreviewSource?> createScrubPreviewSource({
    required MediaItem item,
    required MediaSourceInfo mediaSource,
  }) async {
    if (!capabilities.scrubThumbnails) return null;
    final timeline = mediaSource.partTimeline;
    if (timeline != null) {
      final sources = await Future.wait([
        for (final part in timeline.parts)
          _loadBifPreview(int.tryParse(part.partId), aspectRatio: mediaSource.videoAspectRatio),
      ]);
      if (sources.every((source) => source == null)) return null;
      return StackedScrubPreviewSource(timeline: timeline, sources: sources);
    }
    return _loadBifPreview(mediaSource.partId, aspectRatio: mediaSource.videoAspectRatio);
  }

  Future<ScrubPreviewSource?> _loadBifPreview(int? partId, {double? aspectRatio}) async {
    if (partId == null) return null;
    final service = BifThumbnailService();
    try {
      await service.load((maxBytes) => downloadBifFile(partId, maxBytes: maxBytes), aspectRatio: aspectRatio);
      return service;
    } catch (e, st) {
      appLogger.w('BIF thumbnail load failed for part $partId', error: e, stackTrace: st);
      service.dispose();
      return null;
    }
  }

  @override
  Future<LibraryPage<MediaItem>> fetchLibraryPagedContent(
    String libraryId, {
    required LibraryQuery query,
    MediaKind? libraryKind,
    AbortController? abort,
  }) async {
    final filters = const PlexLibraryQueryTranslator().toQueryParameters(query);
    filters['includeCollections'] = '1';
    final result = await fetchLibraryPage(
      libraryId,
      start: query.offset,
      size: query.limit,
      filters: filters,
      abort: abort,
    );
    return LibraryPage<MediaItem>(items: result.items, totalCount: result.totalSize, offset: query.offset);
  }

  @override
  Future<List<MediaItem>> searchItems(
    String query, {
    int limit = 100,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    final results = await _search(query, limit: limit, abort: abort);
    return results.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  @override
  Future<List<MediaPerson>> searchPeople(
    String query, {
    int limit = defaultPeopleSearchLimit,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    const rowLimit = 100;
    final response = await _getWithFailover(
      '/library/search',
      queryParameters: {'query': query, 'limit': rowLimit, 'searchTypes': 'people', 'X-Plex-Container-Size': rowLimit},
      abort: abort,
    );
    final searchResults = _getMediaContainer(response)?['SearchResult'];
    if (searchResults is! List) return const [];

    final people = <String, MediaPerson>{};
    for (final result in searchResults) {
      if (people.length >= limit) break;
      try {
        if (result is! Map) continue;
        final directory = result['Directory'];
        if (directory is! Map<String, dynamic>) continue;

        final sectionId = _librarySectionIdFromJson(directory);
        if (sectionId != null && excludedLibraryIds.contains(sectionId.toString())) continue;

        final person = PlexMappers.personFromSearchResultJson(directory, serverId: serverId, serverName: serverName);
        if (person != null) people.putIfAbsent(person.id, () => person);
      } catch (e) {
        appLogger.w('Failed to parse people search result', error: e);
      }
    }
    return people.values.toList();
  }

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async {
    final items = await _getContinueWatching(count: count);
    return items.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) async {
    final hubs = await _getGlobalHubs(limit: limit, diagnostics: diagnostics);
    return hubs.map((h) => PlexMappers.mediaHub(h)).toList();
  }

  @override
  Future<List<MediaHub>> fetchLibraryHubs(
    String libraryId, {
    required String libraryName,
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    MediaKind? libraryKind,
    HubFetchDiagnostics? diagnostics,
  }) async {
    final hubs = await _getLibraryHubs(libraryId, limit: limit, libraryName: libraryName, diagnostics: diagnostics);
    return hubs.map((h) => PlexMappers.mediaHub(h)).toList();
  }

  @override
  Future<List<MediaHub>> fetchRelatedHubs(String id, {int count = 10}) async {
    final hubs = await _getRelatedHubs(id, count: count);
    return hubs.map((h) => PlexMappers.mediaHub(h)).toList();
  }

  @override
  Future<void> markWatched(MediaItem item) => markAsWatched(item.id);

  @override
  Future<void> markUnwatched(MediaItem item) => markAsUnwatched(item.id);

  @override
  Future<void> removeFromContinueWatching(MediaItem item) async {
    await removeFromOnDeck(item.id);
  }

  @override
  Future<void> rate(MediaItem item, double rating) async {
    final response = await _http.put(
      '/:/rate',
      queryParameters: {'key': item.id, 'identifier': 'com.plexapp.plugins.library', 'rating': rating},
    );
    throwIfHttpError(response);
  }

  @override
  Future<void> setFavorite(MediaItem item, bool isFavorite) async {
    throw UnsupportedError('Plex does not support user favorites.');
  }

  Future<List<MediaItem>> fetchHubContent(String hubKey) async {
    final raw = await _getHubContent(hubKey);
    return raw.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  @override
  Future<List<MediaItem>> fetchMoreHubItems(String hubId, {int? limit}) => fetchHubContent(hubId);

  @override
  Future<LibraryPage<MediaItem>> fetchMoreHubItemsPage(
    String hubId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final result = await _getHubContentPage(hubId, start: start, size: size, abort: abort);
    return LibraryPage<MediaItem>(
      items: result.items.map((m) => PlexMappers.mediaItem(m)).toList(),
      totalCount: result.totalSize,
      offset: start ?? 0,
    );
  }

  MediaItem _classifyFolderRow(MediaItem item) {
    final key = item.raw?['key'] as String?;
    final isFolder =
        item.kind == MediaKind.folder || item.kind == MediaKind.unknown || (key?.contains('/folder') ?? false);
    if (!isFolder) return item;
    return item.copyWith(kind: MediaKind.folder, backendFolderKey: key);
  }

  @override
  Future<List<MediaItem>> fetchLibraryFolders(
    String libraryId, {
    void Function(List<MediaItem> itemsSoFar)? onPage,
  }) async {
    final raw = await _getLibraryFolders(libraryId);
    return raw.map((m) => _classifyFolderRow(PlexMappers.mediaItem(m))).toList();
  }

  @override
  Future<List<MediaItem>> fetchFolderChildren(
    MediaItem folder, {
    String? libraryId,
    String? libraryTitle,
    void Function(List<MediaItem> itemsSoFar)? onPage,
  }) async {
    final folderKey = folder.backendFolderKey;
    if (folderKey == null) return const [];
    final raw = await _getFolderChildren(
      folderKey,
      librarySectionID: libraryId ?? folder.libraryId,
      librarySectionTitle: libraryTitle ?? folder.libraryTitle,
    );
    return raw.map((m) => _classifyFolderRow(PlexMappers.mediaItem(m))).toList();
  }

  @override
  Future<List<MediaItem>> fetchExtras(String ratingKey) async {
    final raw = await _getExtras(ratingKey);
    return raw.map((m) => PlexMappers.mediaItem(m)).toList();
  }

  Future<({List<MediaItem> items, int totalSize})> fetchLibraryPage(
    String sectionId, {
    int? start,
    int? size,
    Map<String, dynamic>? filters,
    AbortController? abort,
  }) async {
    final result = await _getLibraryContent(sectionId, start: start, size: size, filters: filters, abort: abort);
    return (items: result.items.map((m) => PlexMappers.mediaItem(m)).toList(), totalSize: result.totalSize);
  }

  @override
  Future<({MediaItem? item, MediaItem? onDeckEpisode})> fetchItemWithOnDeck(
    String id, {
    void Function(MediaItem item)? onItemReady,
  }) async {
    try {
      final (metadata: itemDto, onDeckEpisode: onDeckDto) = await _getMetadataWithImages(
        id,
        includeOnDeck: true,
        shouldFallback: _shouldFallbackPlexItemLookup,
      );
      return (
        item: itemDto == null ? null : PlexMappers.mediaItem(itemDto),
        onDeckEpisode: onDeckDto == null ? null : PlexMappers.mediaItem(onDeckDto),
      );
    } on MediaServerHttpException catch (error) {
      if (error.statusCode == 404) {
        return (item: null, onDeckEpisode: null);
      }
      rethrow;
    }
  }

  List<String> _transcodeSizeParams({int? width, int? height, required bool cover}) => [
    if (width != null) 'width=$width',
    if (height != null) 'height=$height',
    'minSize=${cover ? 1 : 0}',
    'upscale=0',
  ];

  @override
  String thumbnailUrl(String? path, {int? width, int? height, bool cover = true}) {
    if (path == null || path.isEmpty) return '';
    if (width == null && height == null) return getThumbnailUrl(path);
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return getThumbnailUrl(path);
    }
    final token = config.token;
    if (token == null) return getThumbnailUrl(path);
    final encoded = Uri.encodeComponent(path.withPlexToken(token));
    final parts = <String>[
      ..._transcodeSizeParams(width: width, height: height, cover: cover),
      'url=$encoded',
      'X-Plex-Token=$token',
    ];
    return '${config.baseUrl}/photo/:/transcode?${parts.join('&')}';
  }

  @override
  String externalImageUrl(String url, {int? width, int? height, bool cover = true}) {
    final token = config.token;
    if (token == null || (width == null && height == null)) return url;
    final encoded = Uri.encodeComponent(url);
    final parts = <String>[
      ..._transcodeSizeParams(width: width, height: height, cover: cover),
      'url=$encoded',
      'X-Plex-Token=$token',
    ];
    return '${config.baseUrl}/photo/:/transcode?${parts.join('&')}';
  }

  @override
  double get watchedThreshold => watchedThresholdPercent / 100.0;

  @override
  bool get marksWatchedOnPlaybackStopped => false;

  @override
  Map<String, String> get streamHeaders => Map.unmodifiable(config.headers);

  @override
  Future<ExternalIds> fetchExternalIds(String itemId) async {
    final MediaServerResponse response;
    try {
      response = await _getWithFailover('/library/metadata/$itemId', queryParameters: {'includeGuids': 1});
    } on MediaServerHttpException catch (e) {
      if (e.statusCode == 404) return const ExternalIds();
      rethrow;
    }
    final data = response.data;
    final container = data is Map ? data['MediaContainer'] : null;
    final metadata = container is Map ? container['Metadata'] : null;
    if (metadata is! List || metadata.isEmpty) return const ExternalIds();
    final first = metadata.first;
    if (first is! Map) return const ExternalIds();
    final guids = first['Guid'];
    final modern = guids is List ? ExternalIds.fromGuids(guids) : const ExternalIds();
    return modern.fillFrom(ExternalIds.fromLegacyPlexGuid(first['guid']));
  }

  Future<List<MediaItem>> _gateExternalIdMatches(
    Iterable<Map<String, dynamic>> candidates, {
    required MediaKind kind,
    required ExternalSeasonRef? season,
  }) async {
    final entries = [
      for (final metadata in candidates)
        (
          ratingKey: metadata['ratingKey']?.toString(),
          item: PlexMappers.mediaItem(_createTaggedMetadataWithLibrary(metadata)),
        ),
    ];
    final seasonIndex = season?.agreedSeason;
    if (kind != MediaKind.show || seasonIndex == null || seasonIndex <= 1) {
      return [for (final entry in entries) entry.item];
    }

    final ratingKeys = [
      for (final entry in entries)
        if (entry.ratingKey case final key? when key.isNotEmpty) key,
    ];
    if (ratingKeys.isEmpty) return [for (final entry in entries) entry.item];
    final response = await _lookupRequest('/library/all', {
      'type': 3,
      'show.id': ratingKeys.join(','),
      'season.index': seasonIndex,
    }, operation: 'Plex season lookup');
    final withSeason = {
      for (final row in _getMetadataJsonList(response))
        if (row['parentRatingKey']?.toString() case final parent? when parent.isNotEmpty) parent,
    };
    return [
      for (final entry in entries)
        if (entry.ratingKey == null || entry.ratingKey!.isEmpty || withSeason.contains(entry.ratingKey)) entry.item,
    ];
  }

  @override
  Future<List<MediaItem>?> findByExternalIds(
    ExternalIds ids, {
    required MediaKind kind,
    List<String> titles = const [],
    int? year,
    String? plexGuid,
    ExternalSeasonRef? season,
  }) async {
    final plexType = switch (kind) {
      MediaKind.movie => 1,
      MediaKind.show => 2,
      _ => null,
    };
    if (plexType == null) return null;
    final guids = [?plexGuid, ...ids.legacyPlexGuidPrefixes];
    final searchTitles = ids.hasAny ? titles : const <String>[];
    if (guids.isEmpty && searchTitles.isEmpty) return null;

    final pages = await Future.wait([
      if (guids.isNotEmpty) _lookupByGuids(guids, plexType: plexType),
      for (final title in searchTitles) _searchTitleForLookup(title, plexType: plexType),
    ]);

    final exact = <String, Map<String, dynamic>>{};
    final modern = <String, Map<String, dynamic>>{};
    final legacy = <String, Map<String, dynamic>>{};

    void collect(Map<String, Map<String, dynamic>> into, Map<String, dynamic> item) {
      final ratingKey = item['ratingKey']?.toString();
      if (ratingKey == null || ratingKey.isEmpty) return;
      into.putIfAbsent(ratingKey, () => item);
    }

    for (final page in pages) {
      for (final item in page) {
        final guid = item['Guid'];
        if (plexGuid != null && item['guid'] == plexGuid) {
          collect(exact, item);
        } else if (guid is List && ids.intersects(ExternalIds.fromGuids(guid))) {
          collect(modern, item);
        } else if (ids.intersects(ExternalIds.fromLegacyPlexGuid(item['guid']))) {
          collect(legacy, item);
        }
      }
    }

    final ordered = <String, Map<String, dynamic>>{...exact};
    for (final bucket in [modern, legacy]) {
      for (final entry in bucket.entries) {
        ordered.putIfAbsent(entry.key, () => entry.value);
      }
    }
    if (ordered.isEmpty) return const [];
    return _gateExternalIdMatches(ordered.values, kind: kind, season: season);
  }

  Future<MediaServerResponse> _lookupRequest(
    String path,
    Map<String, dynamic> queryParameters, {
    required String operation,
  }) => retryTransientMediaServerCall(
    operation: operation,
    deadline: MediaServerTimeouts.libraryLookup,
    call: (timeout, abort) => _getWithFailover(
      path,
      queryParameters: queryParameters,
      timeout: timeout,
      abort: abort,
      allowEndpointFailover: false,
    ),
  );

  Future<List<Map<String, dynamic>>> _lookupByGuids(List<String> guids, {required int plexType}) async {
    final response = await _lookupRequest('/library/all', {
      'guid': guids.join(','),
      'type': plexType,
      'includeGuids': 1,
    }, operation: 'Plex guid lookup');
    return _getMetadataJsonList(response);
  }

  Future<List<Map<String, dynamic>>> _searchTitleForLookup(String title, {required int plexType}) async {
    final isMovie = plexType == 1;
    final response = await _lookupRequest('/hubs/search', {
      'query': title,
      'searchTypes': isMovie ? 'movies' : 'tv',
      'includeGuids': 1,
      'limit': 50,
    }, operation: 'Plex title lookup');
    final hubs = _getMediaContainer(response)?['Hub'];
    if (hubs is! List) return const [];
    final hubType = isMovie ? 'movie' : 'show';
    return [
      for (final hub in hubs)
        if (hub is Map && hub['type'] == hubType)
          for (final item in hub['Metadata'] as List? ?? const [])
            if (item is Map<String, dynamic>) item,
    ];
  }

  @override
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
  }) => updateProgress(
    itemId,
    time: position.inMilliseconds,
    state: 'playing',
    duration: duration?.inMilliseconds,
    sessionIdentifier: playSessionId,
  );

  @override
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
  }) => updateProgress(
    itemId,
    time: position.inMilliseconds,
    state: isPaused ? 'paused' : 'playing',
    duration: duration.inMilliseconds,
    sessionIdentifier: playSessionId,
  );

  @override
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
  }) => updateProgress(
    itemId,
    time: position.inMilliseconds,
    state: 'stopped',
    duration: duration?.inMilliseconds,
    sessionIdentifier: playSessionId,
    report: report,
  );


  @override
  Future<ExternalPlaybackTarget?> resolveExternalPlayback(
    MediaItem item, {
    int mediaIndex = 0,
    String? mediaSourceId,
    Duration? position,
  }) async {
    final playbackData = await getVideoPlaybackData(item.id, mediaIndex: mediaIndex, position: position);
    if (!playbackData.hasValidVideoUrl) return null;
    return ExternalPlaybackTarget(
      url: playbackData.videoUrl!,
      subtitles: [for (final sidecar in _buildExternalSubtitles(playbackData.mediaInfo)) sidecar.track],
      partTimeline: playbackData.mediaInfo?.partTimeline,
    );
  }

  @override
  Future<DownloadResolution> resolveDownload(MediaItem item, {int mediaIndex = 0, String? mediaSourceId}) async {
    final playbackData = await getVideoPlaybackData(
      item.id,
      mediaIndex: mediaIndex,
      selectedMediaSourceId: mediaSourceId,
    );
    final mediaInfo = playbackData.mediaInfo;
    final requestedSourceId = mediaSourceId?.trim();
    if (requestedSourceId != null && requestedSourceId.isNotEmpty && mediaInfo?.mediaSourceId != requestedSourceId) {
      throw StateError('Requested Plex download source is no longer available');
    }
    final timeline = mediaInfo?.partTimeline;
    if (timeline != null && timeline.currentIndex != 0) {
      throw StateError('Part 1 of the Plex download source is unavailable');
    }
    final additionalParts = <DownloadPartResolution>[];
    if (timeline != null) {
      for (var index = 1; index < timeline.parts.length; index++) {
        final partData = await getVideoPlaybackData(
          item.id,
          mediaIndex: playbackData.selectedMediaIndex,
          selectedMediaSourceId: mediaInfo?.mediaSourceId,
          position: timeline.parts[index].start,
        );
        final partUrl = partData.videoUrl;
        if (partUrl == null || partData.mediaInfo?.partTimeline?.currentIndex != index) {
          throw StateError('Part ${index + 1} of the Plex download source is unavailable');
        }
        additionalParts.add(
          DownloadPartResolution(url: partUrl, externalSubtitles: _downloadSubtitleSpecs(partData.mediaInfo)),
        );
      }
    }
    return DownloadResolution(
      videoUrl: playbackData.videoUrl,
      mediaSourceId: mediaInfo?.mediaSourceId,
      externalSubtitles: _downloadSubtitleSpecs(mediaInfo),
      additionalParts: additionalParts,
    );
  }

  List<DownloadSubtitleSpec> _downloadSubtitleSpecs(MediaSourceInfo? mediaInfo) {
    if (mediaInfo == null) return const [];
    final subtitles = <DownloadSubtitleSpec>[];
    for (final subtitle in mediaInfo.subtitleTracks) {
      if (!subtitle.isExternal || subtitle.key == null) continue;
      final url = buildExternalSubtitleUrl(subtitle);
      if (url == null) continue;
      subtitles.add(
        DownloadSubtitleSpec(
          id: subtitle.id,
          url: url,
          codec: subtitle.codec,
          language: subtitle.language,
          languageCode: subtitle.languageCode,
          forced: subtitle.forced,
          displayTitle: subtitle.displayTitle,
        ),
      );
    }
    return subtitles;
  }

  @override
  Future<MediaItem> stampLibrary(MediaItem item) => Future.value(item);

  @override
  List<DownloadArtworkSpec> resolveDownloadArtwork(MediaItem item) {
    return buildArtworkSpecs(item, getThumbnailUrl);
  }
}
