part of '../../plex_client.dart';

const _favoriteChannelsUrl = 'https://epg.provider.plex.tv/settings/favoriteChannels';
const _providerVersionHeader = {'X-Plex-Provider-Version': '5.1'};

typedef _PlexTuneResult = ({
  PlexMetadataDto metadata,
  String sessionPath,
  String sessionIdentifier,
  CaptureBuffer? captureBuffer,
  int? beginsAt,
  int? partId,
  List<MediaSubtitleTrack> subtitleTracks,
});

mixin _PlexLiveTvClientMethods on _PlexClientInternals implements LiveTvSupport, LiveTvDvrSupport {
  PlexConfig get config;

  String? get plexAccountId;

  List<PlexEpgProvider> get _providerEpg;

  PlexMetadataDto _createTaggedMetadata(Map<String, dynamic> json);

  Future<MediaServerResponse> _postTuneWithRetry(String path, String sessionIdentifier) async {
    final query = {'X-Plex-Session-Identifier': sessionIdentifier};
    try {
      return await _http.post(path, queryParameters: query, timeout: MediaServerTimeouts.tuneTransport);
    } on MediaServerHttpException catch (e) {
      if (e.type != MediaServerHttpErrorType.connectionError) rethrow;
      appLogger.w('Tune channel: connection failed, retrying once', error: e);
      return await _http.post(path, queryParameters: query, timeout: MediaServerTimeouts.tuneTransport);
    }
  }

  List<T> _extractContainerList<T>(
    MediaServerResponse response,
    Iterable<String> keys,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    final container = _getMediaContainer(response);
    if (container == null) return const [];
    for (final key in keys) {
      final raw = container[key];
      final list = flexibleList(raw);
      if (list == null) continue;
      return [
        for (final item in list)
          if (item is Map<String, dynamic>) fromJson(item),
      ];
    }
    return const [];
  }

  T? _extractFirst<T>(MediaServerResponse response, Iterable<String> keys, T Function(Map<String, dynamic>) fromJson) {
    final list = _extractContainerList(response, keys, fromJson);
    return list.firstOrNull;
  }

  void _throwIfFailed(MediaServerResponse response) => throwIfHttpError(response);

  Future<void> _expectOk(Future<MediaServerResponse> Function() call) async {
    final response = await call();
    _throwIfFailed(response);
  }

  String _withQuery(String path, String query) => query.isEmpty ? path : '$path?$query';

  String _subscriptionCreateQuery(MediaSubscriptionCreateRequest request) {
    final parts = <String>[];
    final parameters = request.parameters;
    if (parameters != null && parameters.isNotEmpty) parts.add(parameters);

    final flat = <String, Object?>{
      'targetLibrarySectionID': request.targetLibrarySectionID,
      'targetSectionLocationID': request.targetSectionLocationID,
      'type': request.type,
      for (final entry in request.prefs.entries) 'prefs[${entry.key}]': entry.value,
    };
    final encoded = encodeQueryParameters(flat);
    if (encoded.isNotEmpty) parts.add(encoded);
    return parts.join('&');
  }

  Map<String, dynamic> _prefQuery(String prefix, Map<String, Object?> values) => {
    for (final entry in values.entries) '$prefix[${entry.key}]': entry.value,
  };

  Future<LiveTimelineUpdate?> _updateLiveTimeline({
    required String ratingKey,
    required String sessionPath,
    required String sessionIdentifier,
    required String state,
    required int time,
    required int duration,
    required int playbackTime,
  }) async {
    final response = await _getWithFailover(
      '/:/timeline',
      queryParameters: {
        'ratingKey': ratingKey,
        'key': sessionPath,
        'state': state,
        'hasMDE': '1',
        'time': time,
        'duration': duration,
        'playbackTime': playbackTime,
        'X-Plex-Session-Identifier': sessionIdentifier,
      },
      allowEndpointFailover: false,
    );
    if (response.statusCode != 200) {
      appLogger.e('Live timeline returned ${response.statusCode}: ${response.data}');
      return null;
    }

    try {
      final data = response.data;
      if (data is! Map<String, dynamic>) return null;
      final container = data['MediaContainer'] as Map<String, dynamic>? ?? data;

      CaptureBuffer? capture;
      final captureBufferWrapper = container['CaptureBuffer'];
      if (captureBufferWrapper != null) {
        final cbMap = captureBufferWrapper is List
            ? captureBufferWrapper.firstOrNull as Map<String, dynamic>?
            : captureBufferWrapper as Map<String, dynamic>?;
        if (cbMap != null) {
          final ts = cbMap['TranscodeSession'];
          final tsMap = ts is List ? ts.firstOrNull as Map<String, dynamic>? : ts as Map<String, dynamic>?;
          if (tsMap != null) capture = CaptureBuffer.fromTranscodeSession(tsMap);
        }
      }

      CaptureBuffer? topLevel;
      final transcodeSessions = container['TranscodeSession'];
      if (transcodeSessions is List && transcodeSessions.isNotEmpty) {
        topLevel = CaptureBuffer.fromTranscodeSession(transcodeSessions.first as Map<String, dynamic>);
      } else if (transcodeSessions is Map<String, dynamic>) {
        topLevel = CaptureBuffer.fromTranscodeSession(transcodeSessions);
      }

      final update = capture == null
          ? LiveTimelineUpdate(captureBuffer: topLevel)
          : LiveTimelineUpdate(captureBuffer: capture, playbackStream: topLevel);
      return update.isEmpty ? null : update;
    } catch (e) {
    }
    return null;
  }

  @override
  Future<List<LiveTvDvr>> fetchDvrs() async {
    return _wrapListApiCall<LiveTvDvr>(() => _http.get('/livetv/dvrs'), (response) {
      final container = _getMediaContainer(response);
      if (container != null && container['Dvr'] != null) {
        final rootMappings = container['ChannelMapping'];
        return (container['Dvr'] as List).map((json) {
          final map = Map<String, dynamic>.from(json as Map<String, dynamic>);
          map['ChannelMapping'] ??= rootMappings;
          return LiveTvDvr.fromJson(map);
        }).toList();
      }
      return [];
    }, 'Failed to get DVRs');
  }

  Future<bool> hasDvr() async {
    final dvrs = await fetchDvrs();
    return dvrs.isNotEmpty;
  }

  @override
  Future<void> reloadGuide(String dvrId) async {
    final response = await _http.post('/livetv/dvrs/$dvrId/reloadGuide', timeout: MediaServerTimeouts.receive);
    _throwIfFailed(response);
  }

  Future<List<LiveTvChannel>> getEpgChannels({String? lineup}) async {
    List<LiveTvChannel> parseChannels(MediaServerResponse response) {
      final container = _getMediaContainer(response);
      if (container == null || (container['Channel'] == null && container['Metadata'] == null)) {
        appLogger.d('EPG channels: container keys=${container?.keys.toList()}, size=${container?['size']}');
        return [];
      }
      final rawChannels = container['Channel'];
      if (rawChannels is List && rawChannels.isNotEmpty) {
        appLogger.d('EPG channel sample: ${rawChannels.first}');
      }
      return _extractContainerList(
        response,
        const ['Channel', 'Metadata'],
        (json) => LiveTvChannel.fromJson(json).copyWith(serverId: serverId, serverName: serverName),
      ).where((ch) => ch.key.isNotEmpty).toList();
    }

    final allChannels = <LiveTvChannel>[];
    for (final provider in _epgProvidersForLineup(lineup)) {
      final isCloudGuide = provider.identifier.startsWith('tv.plex.providers.epg');
      final legacyEndpoint = '/${provider.identifier}/lineups/dvr/channels';

      if (isCloudGuide) {
        try {
          final response = await _getWithFailover('/lineups/plex/channels');
          final parsed = parseChannels(response);
          if (parsed.isNotEmpty) {
            allChannels.addAll(parsed);
            continue;
          }
        } catch (e) {
          appLogger.d(
            'Cloud channel endpoint /lineups/plex/channels unavailable, falling back to $legacyEndpoint',
            error: e,
          );
        }
      }

      try {
        final response = await _getWithFailover(legacyEndpoint);
        allChannels.addAll(parseChannels(response));
      } catch (e) {
        appLogger.e('Failed to get EPG channels from ${provider.identifier} via $legacyEndpoint', error: e);
      }
    }
    return allChannels;
  }

  Future<List<PlexEpgProvider>> _discoverEpgProviders() async {
    return _providerEpg;
  }

  List<PlexEpgProvider> _epgProvidersForLineup(String? lineup) {
    if (lineup == null || lineup.isEmpty) return _providerEpg;
    final matching = _providerEpg.where((p) => p.identifier == lineup || p.gridEndpoint.contains(lineup)).toList();
    return matching.isNotEmpty ? matching : _providerEpg;
  }

  List<LiveTvProgram> _parseLiveTvPrograms(List items, {String? providerIdentifier, String? liveDvrKey}) {
    final programs = <LiveTvProgram>[];
    for (final item in items) {
      try {
        final map = item as Map<String, dynamic>;
        final mediaList = (map['Media'] as List?)?.whereType<Map<String, dynamic>>().toList();
        if (mediaList != null && mediaList.length > 1) {
          for (final media in mediaList) {
            programs.add(
              LiveTvProgram.fromJson(map, mediaOverride: media).copyWith(
                serverId: serverId,
                serverName: serverName,
                liveDvrKey: liveDvrKey,
                providerIdentifier: providerIdentifier,
              ),
            );
          }
        } else {
          programs.add(
            LiveTvProgram.fromJson(map).copyWith(
              serverId: serverId,
              serverName: serverName,
              liveDvrKey: liveDvrKey,
              providerIdentifier: providerIdentifier,
            ),
          );
        }
      } catch (e, st) {
        appLogger.w('LiveTvProgram parse failed', error: e, stackTrace: st);
      }
    }
    return programs;
  }

  Future<List<LiveTvProgram>> getEpgGrid({int? beginsAt, int? endsAt}) async {
    final providers = await _discoverEpgProviders();
    if (providers.isEmpty) return [];

    final queryParams = <String, dynamic>{};
    if (beginsAt != null) queryParams['endsAt>'] = beginsAt;
    if (endsAt != null) queryParams['beginsAt<'] = endsAt;

    final allPrograms = <LiveTvProgram>[];

    for (final provider in providers) {
      try {
        final programs = await _wrapListApiCall<LiveTvProgram>(
          () => _http.get(provider.gridEndpoint, queryParameters: queryParams),
          (response) => _parseEpgGridResponse(response, provider.identifier),
          'Failed to get EPG grid from ${provider.identifier}',
        );
        appLogger.d('EPG grid from ${provider.identifier}: ${programs.length} programs');
        allPrograms.addAll(programs);
      } catch (e) {
        appLogger.e('Failed to get EPG grid from provider ${provider.identifier}', error: e);
      }
    }

    return allPrograms;
  }

  List<LiveTvProgram> _parseEpgGridResponse(MediaServerResponse response, String providerIdentifier) {
    final container = _getMediaContainer(response);
    if (container != null && container['Metadata'] is List && (container['Metadata'] as List).isNotEmpty) {
      appLogger.d('EPG grid sample from $providerIdentifier: ${(container['Metadata'] as List).first}');
    }
    final programs = <LiveTvProgram>[];
    if (container != null && container['Metadata'] != null) {
      programs.addAll(_parseLiveTvPrograms(container['Metadata'] as List, providerIdentifier: providerIdentifier));
    }
    if (container != null && container['Hub'] != null) {
      for (final hub in container['Hub'] as List) {
        if (hub is Map && hub['Metadata'] != null) {
          programs.addAll(_parseLiveTvPrograms(hub['Metadata'] as List, providerIdentifier: providerIdentifier));
        }
      }
    }
    return programs;
  }

  Future<List<LiveTvHubResult>> getLiveTvHubs({int count = 12}) async {
    final providers = await _discoverEpgProviders();
    if (providers.isEmpty) return [];

    final allHubs = <LiveTvHubResult>[];

    for (final provider in providers) {
      try {
        final response = await _getWithFailover(
          '/${provider.identifier}/hubs/discover',
          queryParameters: {
            'count': count,
            'includeStations': 1,
            'includeRecentChannels': 1,
            'includeMeta': 1,
            'includeExternalMetadata': 1,
          },
        );

        final container = _getMediaContainer(response);
        if (container == null || container['Hub'] == null) continue;

        for (final hubJson in container['Hub'] as List) {
          final hub = _parseLiveTvHub(hubJson, provider.identifier);
          if (hub != null) allHubs.add(hub);
        }
      } catch (e) {
        appLogger.e('Failed to get live TV hubs from provider ${provider.identifier}', error: e);
      }
    }

    return allHubs;
  }

  LiveTvHubResult? _parseLiveTvHub(dynamic hubJson, String providerIdentifier) {
    try {
      final metadataList = hubJson['Metadata'] as List?;
      if (metadataList == null || metadataList.isEmpty) return null;

      final entries = <LiveTvHubEntry>[];
      for (final itemJson in metadataList) {
        if (itemJson is! Map<String, dynamic>) continue;
        _extractLiveTvImages(itemJson);
        final entry = _parseLiveTvHubEntry(itemJson, providerIdentifier);
        if (entry != null) entries.add(entry);
      }

      if (entries.isEmpty) return null;
      return LiveTvHubResult(
        title: hubJson['title'] as String? ?? t.liveTv.unknownHub,
        hubKey: hubJson['key'] as String? ?? '',
        entries: entries,
      );
    } catch (e) {
      appLogger.w('Failed to parse live TV hub', error: e);
      return null;
    }
  }

  LiveTvHubEntry? _parseLiveTvHubEntry(Map<String, dynamic> itemJson, String providerIdentifier) {
    try {
      final dto = PlexMetadataDto.fromJson(itemJson).copyWith(serverId: serverId, serverName: serverName);
      final metadata = PlexMappers.mediaItem(dto);
      final program = LiveTvProgram.fromJson(
        itemJson,
      ).copyWith(serverId: serverId, serverName: serverName, providerIdentifier: providerIdentifier);
      return LiveTvHubEntry(metadata: metadata, program: program);
    } catch (_) {
      return null;
    }
  }

  void _extractLiveTvImages(Map item) {
    final images = item['Image'] as List?;
    if (images == null) return;

    for (final img in images) {
      if (img is! Map) continue;
      final type = img['type'] as String?;
      final url = img['url'] as String?;
      if (url == null) continue;

      switch (type) {
        case 'coverPoster':
          item['thumb'] = url;
          break;
        case 'coverArt':
          item['art'] ??= url;
          break;
        case 'background':
          item['art'] ??= url;
          break;
      }
    }
  }

  @override
  Future<List<SubscriptionTemplate>> getSubscriptionTemplate(String guid) async {
    final response = await _getWithFailover('/media/subscriptions/template', queryParameters: {'guid': guid});
    return _extractContainerList(response, const ['SubscriptionTemplate'], SubscriptionTemplate.fromJson);
  }

  @override
  Future<List<MediaSubscription>> fetchRecordingRules({bool includeGrabs = true, bool includeStorage = true}) async {
    final response = await _getWithFailover(
      '/media/subscriptions',
      queryParameters: {'includeGrabs': includeGrabs ? 1 : 0, 'includeStorage': includeStorage ? 1 : 0},
    );
    return _extractContainerList(response, const ['MediaSubscription'], MediaSubscription.fromJson);
  }

  @override
  Future<MediaSubscription?> createRecordingRule(MediaSubscriptionCreateRequest request) async {
    final response = await _http.post(_withQuery('/media/subscriptions', _subscriptionCreateQuery(request)));
    _throwIfFailed(response);
    return _extractFirst(response, const ['MediaSubscription'], MediaSubscription.fromJson);
  }

  @override
  Future<MediaSubscription?> updateRecordingRule(
    String subscriptionId,
    Map<String, Object?> prefs, {
    void Function()? checkCurrent,
  }) async {
    checkCurrent?.call();
    final response = await _http.put(
      '/media/subscriptions/$subscriptionId',
      queryParameters: _prefQuery('prefs', prefs),
    );
    _throwIfFailed(response);
    return _extractFirst(response, const ['MediaSubscription'], MediaSubscription.fromJson);
  }

  @override
  Future<void> deleteRecordingRule(String subscriptionId) =>
      _expectOk(() => _http.delete('/media/subscriptions/$subscriptionId'));

  @override
  bool get supportsRuleProcessing => true;

  @override
  Future<void> processRecordingRules() => _expectOk(() => _http.post('/media/subscriptions/process'));

  @override
  Future<List<MediaGrabOperation>> fetchScheduledRecordings() async {
    final response = await _getWithFailover('/media/subscriptions/scheduled');
    return _extractContainerList(response, const ['MediaGrabOperation'], MediaGrabOperation.fromJson);
  }

  @override
  Future<void> cancelGrab(String operationId) {
    if (operationId.isEmpty) throw ArgumentError.value(operationId, 'operationId', 'must not be empty');
    final path = operationId.startsWith('/media/grabbers/operations/')
        ? operationId
        : operationId.startsWith('media/grabbers/operations/')
        ? '/$operationId'
        : '/media/grabbers/operations/$operationId';
    return _expectOk(() => _http.delete(path));
  }

  @override
  Future<List<MediaSubscription>> fetchSubscriptionMapping({
    required String providerId,
    required List<String> ratingKeys,
    bool includeStorage = true,
  }) async {
    if (ratingKeys.isEmpty) return const [];
    final numericId = _providerEpg.where((p) => p.identifier == providerId).firstOrNull?.id;
    if (numericId == null) {
      appLogger.d('No numeric provider id known for $providerId; using identifier in mapping path');
    }
    final response = await _getWithFailover(
      '/media/providers/${numericId ?? providerId}/media/subscriptions/mapping/${ratingKeys.join(',')}',
      queryParameters: {'includeStorage': includeStorage ? 1 : 0},
    );
    return _extractContainerList(response, const ['MediaSubscription'], MediaSubscription.fromJson);
  }

  Future<_PlexTuneResult?> _tuneChannel(String dvrKey, String channelIdentifier) async {
    try {
      final sessionIdentifier = PlexClient.generateSessionIdentifier();

      final response = await _postTuneWithRetry(
        '/livetv/dvrs/$dvrKey/channels/$channelIdentifier/tune',
        sessionIdentifier,
      );

      if (response.statusCode >= 400) {
        appLogger.w('Tune channel returned status ${response.statusCode}');
        return null;
      }

      final container = _getMediaContainer(response);
      if (container == null) return null;

      final containerStatus = container['status'];
      final statusInt = flexibleInt(containerStatus);
      if (statusInt != null && statusInt != 0 && statusInt != 200) {
        final msg = container['message'] ?? t.liveTv.unknownError;
        appLogger.w('Tune channel error: $msg (status: $containerStatus)');
        throw Exception(msg);
      }

      Map<String, dynamic>? metadataJson;
      int? beginsAt;
      final subscriptions = container['MediaSubscription'];
      final subList = subscriptions is List
          ? subscriptions
          : subscriptions is Map
          ? [subscriptions]
          : null;
      if (subList != null && subList.isNotEmpty) {
        final sub = subList.first as Map<String, dynamic>;

        final timeline = sub['Timeline'];

        final op = timeline is List
            ? (timeline.isNotEmpty ? timeline.first : null)
            : (timeline is Map ? timeline : null);

        if (op is Map) {
          if (op['Metadata'] case [final Map firstMetadata, ...]) {
            if (firstMetadata['Media'] case [final Map firstMedia, ...]) {
              beginsAt = flexibleInt(firstMedia['beginsAt']);
              appLogger.d('beginsAt=$beginsAt');
            }
          }
        }

        final ops = sub['MediaGrabOperation'];
        final opList = ops is List
            ? ops
            : ops is Map
            ? [ops]
            : null;
        if (opList != null && opList.isNotEmpty) {
          final op = opList.first as Map<String, dynamic>;
          final nested = op['Metadata'];
          if (nested is Map<String, dynamic>) {
            metadataJson = nested;
          } else if (nested is List && nested.isNotEmpty) {
            metadataJson = nested.first as Map<String, dynamic>;
          }
        }
      }
      if (metadataJson == null) {
        final fallback = container['Metadata'];
        if (fallback is List && fallback.isNotEmpty) {
          metadataJson = fallback.first as Map<String, dynamic>;
        } else if (fallback is Map<String, dynamic>) {
          metadataJson = fallback;
        }
      }

      if (metadataJson == null) {
        appLogger.w(
          'Tune channel failed: ${container['message'] ?? 'no metadata'} (status: ${container['status']}, keys: ${container.keys.toList()})',
        );
        return null;
      }

      PlexClient._coerceNumericFields(metadataJson);

      final metadata = _createTaggedMetadata(metadataJson);

      final sessionPath = metadataJson['key'] as String?;
      if (sessionPath == null) {
        appLogger.w('Tune channel: no session path in metadata key');
        return null;
      }

      CaptureBuffer? captureBuffer;
      final tsSource = container['TranscodeSession'] ?? metadataJson['TranscodeSession'];
      if (tsSource is List && tsSource.isNotEmpty) {
        captureBuffer = CaptureBuffer.fromTranscodeSession(tsSource.first as Map<String, dynamic>);
      } else if (tsSource is Map<String, dynamic>) {
        captureBuffer = CaptureBuffer.fromTranscodeSession(tsSource);
      }

      int? partId;
      var subtitleTracks = const <MediaSubtitleTrack>[];
      final media = flexibleList(metadataJson['Media'])?.firstOrNull;
      if (media is Map<String, dynamic>) {
        beginsAt ??= flexibleInt(media['beginsAt']);
        final part = flexibleList(media['Part'])?.firstOrNull;
        if (part is Map<String, dynamic>) {
          partId = flexibleInt(part['id']);
          subtitleTracks = _liveBurnableSubtitleTracks(part);
        }
      }

      return (
        metadata: metadata,
        sessionPath: sessionPath,
        sessionIdentifier: sessionIdentifier,
        captureBuffer: captureBuffer,
        beginsAt: beginsAt,
        partId: partId,
        subtitleTracks: subtitleTracks,
      );
    } catch (e, st) {
      appLogger.e('Failed to tune channel', error: e, stackTrace: st);
      return null;
    }
  }

  static List<MediaSubtitleTrack> _liveBurnableSubtitleTracks(Map<String, dynamic> part) {
    final streams = walkStreams(
      flexibleList(part['Stream']),
      const PlexFileInfoStreamReader(),
      onMalformed: (error, _, _) => appLogger.d('Skipping malformed live subtitle stream', error: error),
    );
    return streams.subtitleTracks
        .where((track) => !track.isExternal && CodecUtils.isImageSubtitleCodec(track.codec))
        .toList(growable: false);
  }

  Future<String?> _buildLiveStreamPath({
    required String sessionPath,
    required String sessionIdentifier,
    required String transcodeSessionId,
    required TranscodeQualityPreset preset,
    int? offsetSeconds,
    bool directStream = true,
    bool directStreamAudio = true,
    bool burnSubtitle = false,
  }) async {
    final isOriginal = preset.isOriginal;
    try {
      final allParams = <String, String>{
        'hasMDE': '1',
        'path': sessionPath,
        'mediaIndex': '0',
        'partIndex': '0',
        'protocol': _plexVideoHlsProtocol,
        'fastSeek': '1',
        'directPlay': '0',
        'directStream': directStream ? '1' : '0',
        'subtitleSize': '100',
        'audioBoost': '100',
        'location': 'lan',
        'addDebugOverlay': '0',
        'autoAdjustQuality': '0',
        if (preset.videoResolution != null) 'videoResolution': preset.videoResolution!,
        if (preset.videoQuality != null) 'videoQuality': preset.videoQuality!.toString(),
        'directStreamAudio': directStreamAudio ? '1' : '0',
        'mediaBufferSize': '157286',
        'session': transcodeSessionId,
        'subtitles': burnSubtitle ? 'burn' : 'none',
        'copyts': '0',
        'Accept-Language': 'en',
        'X-Plex-Session-Identifier': sessionIdentifier,
        'X-Plex-Client-Profile-Extra': _buildPlexHlsClientProfileExtra(
          videoTranscodeTarget: isOriginal ? _plexHlsLiveVideoTranscodeTarget() : _plexHlsVodTsVideoTranscodeTarget,
          maxVideoBitrateKbps: isOriginal ? null : preset.videoBitrateKbps,
        ),
        'X-Plex-Incomplete-Segments': '1',
        'X-Plex-Product': config.product,
        'X-Plex-Version': config.version,
        'X-Plex-Client-Identifier': config.clientIdentifier,
        'X-Plex-Platform': 'Generic',
        'X-Plex-Client-Profile-Name': 'Generic',
        if (offsetSeconds != null) 'offset': offsetSeconds.toString(),
        if (config.token != null) 'X-Plex-Token': config.token!,
      };

      final queryString = encodeQueryParameters(allParams);

      final decisionClient = MediaServerHttpClient(
        client: _http.inner,
        connectTimeout: MediaServerTimeouts.connect,
        receiveTimeout: MediaServerTimeouts.receive,
        defaultHeaders: {'Accept-Language': 'en'},
      );
      final decisionUrl = '${config.baseUrl}$_plexVideoTranscodeBaseEndpoint/decision?$queryString';
      final decisionResponse = await decisionClient.get(decisionUrl);

      if (decisionResponse.statusCode != 200) {
        appLogger.w('Decision returned ${decisionResponse.statusCode}');
        return null;
      }

      final decisionBody = decisionResponse.data?.toString() ?? '';
      if (decisionBody.isNotEmpty) {
        appLogger.d(
          'Decision response: ${decisionBody.length > 500 ? '${decisionBody.substring(0, 500)}...' : decisionBody}',
        );
      }

      final startParams = Map<String, String>.from(allParams)..remove('X-Plex-Token');
      final startQuery = encodeQueryParameters(startParams);

      return '$_plexVideoHlsStartEndpoint?$startQuery';
    } catch (e, st) {
      appLogger.e('Failed to build live stream path', error: e, stackTrace: st);
      return null;
    }
  }

  String _buildLiveStreamUrl(String streamPath) {
    return '${config.baseUrl}$streamPath'.withPlexToken(config.token);
  }

  @override
  Future<String> buildFavoriteChannelSource({String? lineup}) async {
    final providers = _epgProvidersForLineup(lineup);
    final providerIdentifier = providers.isNotEmpty ? providers.first.identifier : 'tv.plex.provider.epg';
    final machineId = config.machineIdentifier ?? serverId;
    return 'server://$machineId/$providerIdentifier';
  }

  @override
  Future<List<FavoriteChannel>> fetchFavoriteChannels({bool migrate = true, void Function()? checkCurrent}) async {
    final response = await _http.get(
      _favoriteChannelsUrl,
      headers: _providerVersionHeader,
      allowEndpointFailover: false,
    );
    _throwIfFailed(response);
    final container = _getMediaContainer(response);
    if (container == null) {
      throw const FormatException('Plex favorite-channel response is missing MediaContainer');
    }
    final rows = container['FavoriteChannel'];
    if (rows == null) return const [];
    if (rows is! List) {
      throw const FormatException('Plex FavoriteChannel must be a list');
    }
    return rows.map((json) => FavoriteChannel.fromJson(json as Map<String, dynamic>)).toList();
  }

  @override
  Future<void> setFavoriteChannels(List<FavoriteChannel> channels, {void Function()? checkCurrent}) async {
    checkCurrent?.call();
    try {
      await _expectOk(
        () => _http.put(
          _favoriteChannelsUrl,
          body: channels.map((c) => c.toJson()).toList(),
          headers: _providerVersionHeader,
        ),
      );
    } catch (e, stackTrace) {
      appLogger.e('Failed to update favorite channels', error: e, stackTrace: stackTrace);
      rethrow;
    }
  }

  @override
  LiveTvSupport get liveTv => this as LiveTvSupport;

  @override
  LiveTvDvrSupport get dvr => this as LiveTvDvrSupport;

  @override
  Future<bool> isAvailable() => hasDvr();

  @override
  Future<List<LiveTvChannel>> fetchChannels({String? lineup}) => getEpgChannels(lineup: lineup);

  @override
  Future<List<LiveTvProgram>> fetchSchedule({DateTime? from, DateTime? to}) {
    int? toEpoch(DateTime? dt) => dt == null ? null : dt.millisecondsSinceEpoch ~/ 1000;
    return getEpgGrid(beginsAt: toEpoch(from), endsAt: toEpoch(to));
  }

  @override
  Future<LiveTvPlaybackSession?> startPlayback(
    String channelKey, {
    String? dvrKey,
    TranscodeQualityPreset quality = TranscodeQualityPreset.original,
  }) {
    if (dvrKey == null) {
      appLogger.w('Plex live playback requires a dvrKey to tune $channelKey');
      return Future.value(null);
    }
    return _PlexLiveTvPlaybackSession.start(
      this as PlexClient,
      dvrKey: dvrKey,
      channelKey: channelKey,
      quality: quality,
    );
  }

  @override
  String get favoriteStoreKey => 'plex:${plexAccountId ?? config.clientIdentifier}';

  @override
  FavoriteChannelPersistenceMode get favoritePersistenceMode => FavoriteChannelPersistenceMode.sharedFullList;
}

class _PlexLiveTvPlaybackSession implements LiveTvPlaybackSession {
  final PlexClient _client;
  final String _dvrKey;
  final String _channelKey;
  final String _sessionPath;
  final String _sessionIdentifier;
  final String _transcodeSessionId;
  final int? _partId;

  final bool _directStream;
  final bool _directStreamAudio;
  final TranscodeQualityPreset _quality;

  @override
  final LiveProgramInfo program;

  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.retainSession;

  @override
  final CaptureBuffer? captureBuffer;

  @override
  final List<MediaSubtitleTrack> subtitleTracks;

  int? _confirmedBurnStreamId;

  _PlexLiveTvPlaybackSession._(
    this._client,
    this._dvrKey,
    this._channelKey,
    this._sessionPath,
    this._sessionIdentifier,
    this._transcodeSessionId,
    this._partId,
    this._directStream,
    this._directStreamAudio,
    this._quality, {
    required this.program,
    required this.captureBuffer,
    required this.subtitleTracks,
  });

  static Future<_PlexLiveTvPlaybackSession?> start(
    PlexClient client, {
    required String dvrKey,
    required String channelKey,
    required TranscodeQualityPreset quality,
    bool directStream = true,
    bool directStreamAudio = true,
  }) async {
    _PlexLiveTvPlaybackSession? fromTune(_PlexTuneResult? tuneResult) => tuneResult == null
        ? null
        : _PlexLiveTvPlaybackSession._(
            client,
            dvrKey,
            channelKey,
            tuneResult.sessionPath,
            tuneResult.sessionIdentifier,
            PlexClient.generateSessionIdentifier(),
            tuneResult.partId,
            directStream,
            directStreamAudio,
            quality,
            program: LiveProgramInfo(
              id: tuneResult.metadata.ratingKey,
              durationMs: tuneResult.metadata.duration,
              beginsAt: tuneResult.beginsAt,
            ),
            captureBuffer: tuneResult.captureBuffer,
            subtitleTracks: tuneResult.subtitleTracks,
          );

    try {
      final tuneResult = await client
          ._tuneChannel(dvrKey, channelKey)
          .timeoutReleasingLate(
            MediaServerTimeouts.tune,
            operation: 'Plex tune',
            releaseLate: (lateTune) async {
              await fromTune(lateTune)?.discard();
            },
          );
      return fromTune(tuneResult);
    } on TimeoutException catch (e) {
      appLogger.w('Tune channel: no answer in time', error: e);
      return null;
    }
  }

  @override
  bool get canTimeShift => captureBuffer != null;

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async {
    if (subtitleTrack != null && !await _confirmBurnSelection(subtitleTrack)) return null;
    final streamPath = await _client._buildLiveStreamPath(
      sessionPath: _sessionPath,
      sessionIdentifier: _sessionIdentifier,
      transcodeSessionId: _transcodeSessionId,
      preset: _quality,
      offsetSeconds: offsetSeconds,
      directStream: _directStream,
      directStreamAudio: _directStreamAudio,
      burnSubtitle: subtitleTrack != null,
    );
    return streamPath == null ? null : _client._buildLiveStreamUrl(streamPath);
  }

  Future<bool> _confirmBurnSelection(MediaSubtitleTrack track) async {
    if (_confirmedBurnStreamId == track.id) return true;
    final partId = _partId;
    if (partId == null) {
      appLogger.w('Live subtitle burn requested but the tune exposed no part id');
      return false;
    }
    try {
      if (!await _client.selectStreams(partId, subtitleStreamID: track.id)) {
        appLogger.w('Server refused to select live subtitle stream ${track.id} on part $partId for burn-in');
        return false;
      }
    } catch (e, st) {
      appLogger.w(
        'Failed to select live subtitle stream ${track.id} on part $partId for burn-in',
        error: e,
        stackTrace: st,
      );
      return false;
    }
    _confirmedBurnStreamId = track.id;
    return true;
  }

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) {
    final duration = durationMs >= positionMs ? durationMs : positionMs;
    return _client._updateLiveTimeline(
      ratingKey: program.id ?? _channelKey,
      sessionPath: _sessionPath,
      sessionIdentifier: _sessionIdentifier,
      state: state,
      time: positionMs,
      duration: duration,
      playbackTime: positionMs,
    );
  }

  @override
  Future<void> discard() async {
    try {
      await reportTimeline(state: 'stopped', positionMs: 0, durationMs: program.durationMs ?? 0);
    } catch (error, stackTrace) {
      appLogger.d('Failed to stop a discarded Plex live session', error: error, stackTrace: stackTrace);
    }
  }

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) {
    return start(
      _client,
      dvrKey: _dvrKey,
      channelKey: _channelKey,
      quality: _quality,
      directStream: directStream,
      directStreamAudio: directStreamAudio,
    );
  }
}
