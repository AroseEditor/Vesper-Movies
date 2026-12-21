part of '../../jellyfin_client.dart';

bool _canUseJellyfinStaticStreamFallback(Object error) {
  if (error is MediaServerAuthException) return false;
  if (error is MediaServerHttpException) {
    final status = error.statusCode;
    return !error.isCancellation && status != 401 && status != 403;
  }
  return true;
}

String _jellyfinDirectPlayVideoCodecs() {
  final hevc = VideoDecodeCapabilities.accepts(RankedVideoCodec.hevc);
  return [
    if (hevc) 'hevc',
    'h264',
    if (hevc) 'h265',
    'vp8',
    'vp9',
    if (VideoDecodeCapabilities.accepts(RankedVideoCodec.av1)) 'av1',
    'mpeg4',
    'mpeg2video',
  ].join(',');
}

String _jellyfinTranscodeVideoCodecs(MediaBrowserDialect dialect) => [
  for (final codec in VideoDecodeCapabilities.transcodeVideoCodecs)
    if (codec != RankedVideoCodec.av1 || dialect.rotatesDisabledTranscodeCodecs) codec.id,
].join(',');

String _jellyfinTranscodeVideoCodecsTs() => [
  for (final codec in VideoDecodeCapabilities.transcodeVideoCodecs)
    if (codec != RankedVideoCodec.av1) codec.id,
].join(',');

mixin _JellyfinPlaybackMethods on _JellyfinClientInternals {
  Future<MediaItem?> fetchItemFreshCacheFirst(String id);

  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async {
    final item = forceRefresh ? await fetchItem(itemId) : await fetchItemFreshCacheFirst(itemId);
    final markers = item == null ? const <MediaMarker>[] : await _fetchMediaSegmentMarkers(itemId);
    return jellyfinPlaybackExtrasFromRaw(
      item?.raw,
      itemId,
      classifier: await ChapterMarkerClassifier.bundled,
      introPattern: introPattern,
      creditsPattern: creditsPattern,
      forceChapterFallback: forceChapterFallback,
      markers: markers,
    );
  }

  @override
  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async {
    final item = await cache.getMetadata(ServerId(cacheServerId), itemId);
    if (item == null) return null;
    final markers = await _fetchCachedMediaSegmentMarkers(itemId);
    return jellyfinPlaybackExtrasFromRaw(
      item.raw,
      itemId,
      classifier: await ChapterMarkerClassifier.bundled,
      introPattern: introPattern,
      creditsPattern: creditsPattern,
      forceChapterFallback: forceChapterFallback,
      markers: markers,
    );
  }

  @override
  Future<MediaSourceInfo?> fetchCachedMediaSourceInfo(
    String itemId, {
    int mediaIndex = 0,
    String? mediaSourceId,
    String? preferredVersionSignature,
  }) async {
    final item = await cache.getMetadata(ServerId(cacheServerId), itemId);
    final raw = item?.raw;
    if (raw is! Map<String, dynamic>) return null;
    final bundle = _playbackBundleFromRaw(
      raw,
      sourceIndex: mediaIndex,
      sourceId: mediaSourceId,
      preferredSignature: preferredVersionSignature,
    );
    if (bundle == null) return null;
    return jellyfinMediaSourceToMediaSourceInfo(
      bundle.selectedSource,
      chapters: bundle.chapters,
      trickplay: bundle.trickplay,
      mediaIndex: bundle.selectedSourceIndex,
    );
  }

  @override
  Future<ScrubPreviewSource?> createScrubPreviewSource({
    required MediaItem item,
    required MediaSourceInfo mediaSource,
  }) async {
    if (!capabilities.scrubThumbnails) return null;

    if (dialect == MediaBrowserDialect.emby) {
      final service = BifThumbnailService();
      await service.load(
        (maxBytes) => _downloadEmbyBifFile(item.id, maxBytes: maxBytes),
        aspectRatio: mediaSource.videoAspectRatio,
      );
      return service;
    }

    final manifest = mediaSource.trickplayByWidth;
    if (manifest == null || manifest.isEmpty) return null;
    return JellyfinTrickplayService.create(
      client: this as JellyfinClient,
      itemId: item.id,
      mediaSourceId: mediaSource.mediaSourceId,
      manifest: manifest,
    );
  }

  Future<Uint8List?> _downloadEmbyBifFile(String itemId, {required int maxBytes}) async {
    final bytes = await _http.getBytes(
      '/Videos/${Uri.encodeComponent(itemId)}/index.bif?Width=320',
      timeout: const Duration(seconds: 30),
      maxBytes: maxBytes,
    );
    return bytes.isEmpty ? null : bytes;
  }

  Future<List<MediaMarker>> _fetchMediaSegmentMarkers(String itemId) async {
    if (!dialect.supportsMediaSegments) {
      return const [];
    }
    final endpoint = JellyfinApiCache.mediaSegmentsEndpoint(itemId);
    try {
      return await fetchWithCacheFallback<List<MediaMarker>>(
            cacheKey: endpoint,
            networkCall: () async {
              final response = await _http.get(endpoint);
              if (response.statusCode == 404) {
                return MediaServerResponse(statusCode: 200, headers: response.headers, requestUri: response.requestUri);
              }
              throwIfHttpError(response);
              return response;
            },
            parseCache: jellyfinMediaSegmentsToMarkers,
            parseResponse: (response) => jellyfinMediaSegmentsToMarkers(response.data),
          ) ??
          const [];
    } on MediaServerHttpException catch (e) {
      if (e.statusCode != 404) {
        appLogger.d('JellyfinClient.fetchPlaybackExtras media segments unavailable', error: e);
      }
      return const [];
    } catch (e) {
      appLogger.d('JellyfinClient.fetchPlaybackExtras media segments unavailable', error: e);
      return const [];
    }
  }

  Future<List<MediaMarker>> _fetchCachedMediaSegmentMarkers(String itemId) async {
    try {
      final data = await cache.get(ServerId(cacheServerId), JellyfinApiCache.mediaSegmentsEndpoint(itemId));
      return jellyfinMediaSegmentsToMarkers(data);
    } catch (e) {
      appLogger.d('JellyfinClient.fetchPlaybackExtras cached media segments unavailable', error: e);
      return const [];
    }
  }

  @override
  String _withApiKey(String urlOrPath) {
    final uri = JellyfinImageAbsolutizer.joinUri(baseUrl: connection.baseUrl, urlOrPath: urlOrPath);
    final base = Uri.tryParse(connection.baseUrl);
    if (base == null || uri.scheme != base.scheme || uri.host != base.host || uri.port != base.port) {
      return uri.toString();
    }
    final params = Map<String, String>.from(uri.queryParameters)
      ..[connection.dialect.tokenQueryParam] = connection.accessToken;
    return uri.replace(queryParameters: params).toString();
  }

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async {
    final metadata = options.metadata;
    final JellyfinPlaybackBundle? bundle;
    try {
      bundle = await retryTransientMediaServerCall(
        operation: 'Jellyfin playback item',
        deadline: MediaServerTimeouts.connect + MediaServerTimeouts.response + MediaServerTimeouts.receive,
        call: (_, _) => fetchPlaybackBundle(
          metadata.id,
          sourceIndex: options.selectedMediaIndex,
          sourceId: options.selectedMediaSourceId,
          preferredSignature: options.preferredVersionSignature,
        ),
      );
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(classifyPlaybackFailure(error), stackTrace);
    }
    if (bundle == null) {
      throw PlaybackException(t.messages.playbackNoMediaSources, reason: PlaybackFailureReason.noPlayableSource);
    }
    var mediaInfo = jellyfinMediaSourceToMediaSourceInfo(
      bundle.selectedSource,
      chapters: bundle.chapters,
      trickplay: bundle.trickplay,
      mediaIndex: bundle.selectedSourceIndex,
    );
    var effectiveSourceId = bundle.selectedSourceId;
    var effectiveContainer = bundle.container;

    String? videoUrl;
    String? playSessionId;
    var playMethod = 'DirectPlay';
    var isTranscoding = false;
    TranscodeFallbackReason? fallbackReason;

    final isTrack = metadata.kind == MediaKind.track;
    final preset = options.qualityPreset;
    final audioPreset = options.audioQualityPreset ?? AudioQualityPreset.original;
    final wantsOriginal = isTrack ? audioPreset.isOriginal : preset.isOriginal;
    final requestedAudioStreamId = options.selectedAudioStreamId == null
        ? options.preferredAudioTrack == null
              ? null
              : findSourceAudioTrackForIntent(options.preferredAudioTrack!, mediaInfo.audioTracks)?.id
        : _validJellyfinAudioStreamId(options.selectedAudioStreamId, mediaInfo);
    final requestedSubtitleStreamId = _validJellyfinSubtitleStreamId(options.preferredSubtitleTrack, mediaInfo);
    final effectiveSubtitleStreamId = requestedSubtitleStreamId == -1
        ? null
        : requestedSubtitleStreamId ?? mediaInfo.defaultSubtitleStreamIndex;
    final requestedSubtitleIsExternalFile =
        effectiveSubtitleStreamId != null &&
        mediaInfo.subtitleTracks.any(
          (track) =>
              track.id == effectiveSubtitleStreamId &&
              track.isExternalFile &&
              CodecUtils.isTextSubtitleCodec(track.codec),
        );
    final int? maxStreamingBitrate = wantsOriginal
        ? null
        : isTrack
        ? audioPreset.bitrateKbps! * 1000
        : (preset.videoBitrateKbps ?? 100_000) * 1000;
    final resumeOffsetMs = metadata.viewOffsetMs;
    final int? transcodeStartTimeTicks = !wantsOriginal && resumeOffsetMs != null && resumeOffsetMs > 0
        ? msToJellyfinTicks(resumeOffsetMs)
        : null;
    Map<String, dynamic>? negotiation;
    Map<String, dynamic>? chosenSource;
    try {
      negotiation = await getPlaybackInfo(
        metadata.id,
        maxStreamingBitrate: maxStreamingBitrate,
        mediaSourceId: bundle.selectedSourceId,
        startTimeTicks: transcodeStartTimeTicks,
        audioStreamIndex: requestedAudioStreamId,
        subtitleStreamIndex: requestedSubtitleStreamId,
        audioProfile: isTrack,
        burnSubtitles: !wantsOriginal && !requestedSubtitleIsExternalFile,
      );
      chosenSource = _selectNegotiatedMediaSource(negotiation['MediaSources'], bundle.selectedSourceId);
    } catch (error, stackTrace) {
      if (!_canUseJellyfinStaticStreamFallback(error)) {
        Error.throwWithStackTrace(classifyPlaybackFailure(error), stackTrace);
      }
      appLogger.w(
        'Jellyfin playback negotiation unavailable; using the static stream',
        error: error,
        stackTrace: stackTrace,
      );
    }

    if (chosenSource == null) {
      fallbackReason = TranscodeFallbackReason.decisionFailed;
      appLogger.w('Jellyfin playback negotiation returned no usable source; using the static stream');
    } else {
      final negotiatedSourceId = chosenSource['Id'];
      final negotiatedContainer = chosenSource['Container'];
      if (negotiatedSourceId is String) effectiveSourceId = negotiatedSourceId;
      if (negotiatedContainer is String) effectiveContainer = negotiatedContainer;
      if (chosenSource['MediaStreams'] is List) {
        mediaInfo = jellyfinMediaSourceToMediaSourceInfo(
          chosenSource,
          chapters: bundle.chapters,
          trickplay: bundle.trickplay,
          mediaIndex: bundle.selectedSourceIndex,
        );
      }

      final transcodingUrl = chosenSource['TranscodingUrl'];
      if (!wantsOriginal && transcodingUrl is String && transcodingUrl.isNotEmpty) {
        final urlSessionId = Uri.tryParse(transcodingUrl)?.queryParameters['PlaySessionId'];
        final negotiatedSessionId = negotiation!['PlaySessionId'];
        playSessionId = urlSessionId != null && urlSessionId.isNotEmpty
            ? urlSessionId
            : (negotiatedSessionId is String ? negotiatedSessionId : null);
        videoUrl = _withApiKey(transcodingUrl);
        playMethod = 'Transcode';
        isTranscoding = true;
      } else if (!wantsOriginal && chosenSource['SupportsDirectPlay'] != true) {
        fallbackReason = TranscodeFallbackReason.directPlayOnly;
      }
    }

    final effectiveAudioStreamId = _resolveJellyfinAudioStreamId(requestedAudioStreamId, mediaInfo);
    mediaInfo = _withSelectedJellyfinAudioStream(mediaInfo, effectiveAudioStreamId);
    final negotiatedSubtitleStreamId = requestedSubtitleStreamId == -1
        ? null
        : requestedSubtitleStreamId ?? mediaInfo.defaultSubtitleStreamIndex;
    final burnedSourceStreamId = isTranscoding && !requestedSubtitleIsExternalFile ? negotiatedSubtitleStreamId : null;
    final subtitleSidecars = isTrack
        ? const <PlaybackSubtitleSidecar>[]
        : _buildExternalSubtitles(
            metadata.id,
            effectiveSourceId,
            mediaInfo,
            isTranscoding: isTranscoding,
            burnedSourceStreamId: burnedSourceStreamId,
          );
    mediaInfo = _withSidecarBackedSubtitleIdentity(mediaInfo, subtitleSidecars);
    final pinnedSourceId = _normalizedSourceId(effectiveSourceId);
    videoUrl ??= isTrack
        ? buildAudioDirectStreamUrl(metadata.id, container: effectiveContainer, mediaSourceId: pinnedSourceId)
        : buildDirectStreamUrl(metadata.id, container: effectiveContainer, mediaSourceId: pinnedSourceId);

    return PlaybackInitializationResult(
      availableVersions: bundle.availableVersions,
      videoUrl: videoUrl,
      mediaInfo: mediaInfo,
      subtitleSidecars: subtitleSidecars,
      isOffline: false,
      isTranscoding: isTranscoding,
      fallbackReason: fallbackReason,
      activeAudioStreamId: requestedAudioStreamId,
      playSessionId: playSessionId,
      playMethod: playMethod,
      selectedMediaIndex: bundle.selectedSourceIndex,
    );
  }

  @override
  Future<ExternalPlaybackTarget?> resolveExternalPlayback(
    MediaItem item, {
    int mediaIndex = 0,
    String? mediaSourceId,
    Duration? position,
  }) async {
    final isTrack = item.kind == MediaKind.track;
    final bundle = await fetchPlaybackBundle(item.id, sourceIndex: mediaIndex, sourceId: mediaSourceId);
    if (bundle == null) {
      return ExternalPlaybackTarget(
        url: isTrack
            ? buildAudioDirectStreamUrl(item.id, containerExtension: true)
            : buildDirectStreamUrl(item.id, containerExtension: true),
      );
    }
    final container = bundle.container;
    final pinnedSourceId = bundle.pinnedSourceId;
    if (isTrack) {
      return ExternalPlaybackTarget(
        url: buildAudioDirectStreamUrl(
          item.id,
          container: container,
          mediaSourceId: pinnedSourceId,
          containerExtension: true,
        ),
      );
    }
    final mediaInfo = jellyfinMediaSourceToMediaSourceInfo(
      bundle.selectedSource,
      mediaIndex: bundle.selectedSourceIndex,
    );
    return ExternalPlaybackTarget(
      url: buildDirectStreamUrl(item.id, container: container, mediaSourceId: pinnedSourceId, containerExtension: true),
      subtitles: [
        for (final sidecar in _buildExternalSubtitles(item.id, bundle.selectedSourceId, mediaInfo)) sidecar.track,
      ],
    );
  }

  static String? _normalizedSourceId(String? sourceId) {
    final id = sourceId?.trim();
    return id == null || id.isEmpty ? null : id;
  }

  int? _validJellyfinAudioStreamId(int? explicit, MediaSourceInfo mediaInfo) {
    if (explicit == null) return null;
    return mediaInfo.audioTracks.any((track) => track.id == explicit) ? explicit : null;
  }

  int? _validJellyfinSubtitleStreamId(SubtitlePreference? preferred, MediaSourceInfo mediaInfo) {
    switch (preferred) {
      case null:
        return null;
      case SubtitleOffPreference():
        return -1;
      case SubtitleIntentPreference(:final intent):
        return findSourceTrackForIntent(intent, mediaInfo.subtitleTracks)?.id;
      case SubtitleTrackPreference(:final track):
        const sourcePrefix = 'source:';
        final intent = SubtitleIntent.fromTrack(track);
        if (track.id.startsWith(sourcePrefix)) {
          final explicit = int.tryParse(track.id.substring(sourcePrefix.length));
          if (explicit != null && mediaInfo.subtitleTracks.any((row) => row.id == explicit)) {
            final hasLanguage = intent?.language?.isNotEmpty ?? false;
            if (!hasLanguage) return explicit;
            final derived = findSourceTrackForIntent(intent!, mediaInfo.subtitleTracks)?.id;
            if (derived != null) return derived;
            final row = mediaInfo.subtitleTracks.firstWhere((row) => row.id == explicit);
            final outranked = mediaInfo.subtitleTracks.any(
              (other) => other.id != explicit && findSourceTrackForIntent(intent, [row, other])?.id == other.id,
            );
            return !outranked && findSourceTrackForIntent(intent, [row]) != null ? explicit : null;
          }
        }
        return intent == null ? null : findSourceTrackForIntent(intent, mediaInfo.subtitleTracks)?.id;
    }
  }

  Map<String, dynamic>? _selectNegotiatedMediaSource(Object? sources, String? selectedSourceId) {
    if (sources is! List || sources.isEmpty) return null;
    final requestedSourceId = selectedSourceId?.trim();
    if (requestedSourceId != null && requestedSourceId.isNotEmpty) {
      for (final source in sources) {
        if (source is! Map<String, dynamic>) {
          throw const FormatException('Malformed Jellyfin PlaybackInfo media source');
        }
        final sourceId = source['Id'];
        if (sourceId is String && sourceId.toLowerCase() == requestedSourceId.toLowerCase()) {
          return source;
        }
      }
      return null;
    }
    final first = sources.first;
    if (first is! Map<String, dynamic>) {
      throw const FormatException('Malformed Jellyfin PlaybackInfo media source');
    }
    final firstId = first['Id'];
    if (firstId != null && firstId is! String) {
      throw const FormatException('Malformed Jellyfin PlaybackInfo media source id');
    }
    return first;
  }

  int? _resolveJellyfinAudioStreamId(int? explicit, MediaSourceInfo mediaInfo) {
    final validExplicit = _validJellyfinAudioStreamId(explicit, mediaInfo);
    if (validExplicit != null) return validExplicit;
    final defaultStreamIndex = mediaInfo.defaultAudioStreamIndex;
    if (defaultStreamIndex != null) return defaultStreamIndex;
    for (final track in mediaInfo.audioTracks) {
      if (track.selected) return track.id;
    }
    return null;
  }

  MediaSourceInfo _withSelectedJellyfinAudioStream(MediaSourceInfo mediaInfo, int? selectedStreamId) {
    if (selectedStreamId == null || !mediaInfo.audioTracks.any((track) => track.id == selectedStreamId)) {
      return mediaInfo;
    }
    return mediaInfo.copyWith(
      audioTracks: [for (final track in mediaInfo.audioTracks) track.withSelected(track.id == selectedStreamId)],
    );
  }

  MediaSourceInfo _withSidecarBackedSubtitleIdentity(
    MediaSourceInfo mediaInfo,
    List<PlaybackSubtitleSidecar> sidecars,
  ) {
    if (mediaInfo.subtitleTracks.isEmpty) return mediaInfo;
    final sidecarSourceIds = {for (final sidecar in sidecars) ?sidecar.sourceStreamId};
    return mediaInfo.copyWith(
      subtitleTracks: [
        for (final track in mediaInfo.subtitleTracks)
          track.isExternalFile || sidecarSourceIds.contains(track.id) ? track : track.withoutSidecarIdentity(),
      ],
    );
  }

  String? _jellyfinSubtitleFallbackPath(String itemId, String? mediaSourceId, MediaSubtitleTrack track) {
    final sourceId = mediaSourceId;
    final streamIndex = track.index ?? track.id;
    final codec = track.codec;
    if (sourceId == null || codec == null || codec.isEmpty) return null;
    final extension = CodecUtils.getSubtitleExtension(codec);
    final path = Uri(
      pathSegments: ['Videos', itemId, sourceId, 'Subtitles', streamIndex.toString(), 'Stream.$extension'],
    ).path;
    return path.startsWith('/') ? path : '/$path';
  }

  List<PlaybackSubtitleSidecar> _buildExternalSubtitles(
    String itemId,
    String? mediaSourceId,
    MediaSourceInfo mediaInfo, {
    bool isTranscoding = false,
    int? burnedSourceStreamId,
  }) {
    final externalSubtitles = <PlaybackSubtitleSidecar>[];
    for (final track in mediaInfo.subtitleTracks) {
      if (burnedSourceStreamId != null && track.id == burnedSourceStreamId) continue;
      final isText = CodecUtils.isTextSubtitleCodec(track.codec);
      if (isTranscoding && !isText) continue;
      if (!track.isExternalFile && !isTranscoding) continue;
      final path = track.key ?? _jellyfinSubtitleFallbackPath(itemId, mediaSourceId, track);
      if (path == null) continue;
      final url = _withApiKey(path);
      externalSubtitles.add(
        PlaybackSubtitleSidecar(
          sourceStreamId: track.id,
          preload: track.isExternalFile,
          track: SubtitleTrack.uri(
            url,
            title:
                cleanSubtitleTitle(track.displayTitle ?? track.title, codec: track.codec) ??
                cleanTrackMetadataValue(track.language),
            language: cleanTrackMetadataValue(track.languageCode),
            codec: track.codec,
            isDefault: track.selected,
            isForced: track.forced,
          ),
        ),
      );
    }
    return externalSubtitles;
  }

  @override
  Future<JellyfinPlaybackBundle?> fetchPlaybackBundle(
    String itemId, {
    int sourceIndex = 0,
    String? sourceId,
    String? preferredSignature,
  }) async {
    final item = await fetchItemFreshCacheFirst(itemId);
    final raw = item?.raw;
    if (raw is! Map<String, dynamic>) return null;
    return _playbackBundleFromRaw(
      raw,
      sourceIndex: sourceIndex,
      sourceId: sourceId,
      preferredSignature: preferredSignature,
    );
  }

  JellyfinPlaybackBundle? _playbackBundleFromRaw(
    Map<String, dynamic> raw, {
    int sourceIndex = 0,
    String? sourceId,
    String? preferredSignature,
  }) {
    final sources = raw['MediaSources'];
    if (sources is! List || sources.isEmpty) return null;
    final availableVersions = jellyfinSourcesToVersions(sources);
    var index = sourceIndex;
    final requestedSourceId = sourceId?.trim();
    var resolvedBySourceId = false;
    if (requestedSourceId != null && requestedSourceId.isNotEmpty) {
      final byId = sources.indexWhere((source) => source is Map<String, dynamic> && source['Id'] == requestedSourceId);
      if (byId >= 0) {
        index = byId;
        resolvedBySourceId = true;
      }
    }
    if (!resolvedBySourceId && preferredSignature != null && preferredSignature.isNotEmpty) {
      final bySignature = MediaVersion.findMatchingIndex(availableVersions, {preferredSignature});
      if (bySignature != null) index = bySignature;
    }
    if (index < 0 || index >= sources.length) index = 0;
    final source = sources[index];
    if (source is! Map<String, dynamic>) return null;
    final chapters = raw['Chapters'];
    return JellyfinPlaybackBundle(
      availableVersions: availableVersions,
      selectedSource: source,
      chapters: chapters is List ? chapters : const [],
      container: source['Container'] as String?,
      selectedSourceId: source['Id'] as String?,
      selectedSourceIndex: index,
      trickplay: raw['Trickplay'],
    );
  }

  @override
  String buildDirectStreamUrl(
    String itemId, {
    String? container,
    String? mediaSourceId,
    String? playSessionId,
    String? liveStreamId,
    int? audioStreamIndex,
    bool containerExtension = false,
  }) {
    return buildJellyfinDirectStreamUrl(
      baseUrl: connection.baseUrl,
      accessToken: connection.accessToken,
      tokenQueryParam: connection.dialect.tokenQueryParam,
      deviceId: connection.deviceId,
      itemId: itemId,
      container: container,
      mediaSourceId: mediaSourceId,
      playSessionId: playSessionId,
      liveStreamId: liveStreamId,
      audioStreamIndex: audioStreamIndex,
      containerExtension: containerExtension,
    );
  }

  @override
  String buildAudioDirectStreamUrl(
    String itemId, {
    String? container,
    String? mediaSourceId,
    bool containerExtension = false,
  }) {
    return buildJellyfinDirectStreamUrl(
      baseUrl: connection.baseUrl,
      accessToken: connection.accessToken,
      tokenQueryParam: connection.dialect.tokenQueryParam,
      deviceId: connection.deviceId,
      itemId: itemId,
      mediaSegment: 'Audio',
      container: container,
      mediaSourceId: mediaSourceId,
      containerExtension: containerExtension,
    );
  }

  String buildTrickplayTileUrl(String itemId, int width, int sheetIndex, {String? mediaSourceId}) {
    return buildJellyfinTrickplayTileUrl(
      baseUrl: connection.baseUrl,
      accessToken: connection.accessToken,
      tokenQueryParam: connection.dialect.tokenQueryParam,
      deviceId: connection.deviceId,
      itemId: itemId,
      width: width,
      sheetIndex: sheetIndex,
      mediaSourceId: mediaSourceId,
    );
  }

  @override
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
    bool isLiveTv = false,
    bool audioProfile = false,

    bool burnSubtitles = false,
  }) async {
    final negotiation = <String, Object>{
      'MaxStreamingBitrate': ?maxStreamingBitrate,
      'MediaSourceId': ?mediaSourceId,
      'LiveStreamId': ?liveStreamId,
      'StartTimeTicks': ?startTimeTicks,
      'AudioStreamIndex': ?audioStreamIndex,
      'SubtitleStreamIndex': ?subtitleStreamIndex,
      'AutoOpenLiveStream': ?autoOpenLiveStream,
      'EnableDirectPlay': ?enableDirectPlay,
      'EnableDirectStream': ?enableDirectStream,
      'EnableTranscoding': ?enableTranscoding,
      'AllowVideoStreamCopy': ?allowVideoStreamCopy,
      'AllowAudioStreamCopy': ?allowAudioStreamCopy,
    };
    final response = await _http.post(
      '/Items/${_segment(itemId)}/PlaybackInfo',
      queryParameters: {
        'userId': connection.userId,
        for (final MapEntry(:key, :value) in negotiation.entries) key: value.toString(),
      },
      timeout: isLiveTv && autoOpenLiveStream == true ? MediaServerTimeouts.tuneTransport : null,
      body: {
        'UserId': connection.userId,
        ...negotiation,
        'DeviceProfile': <String, Object?>{
          'Name': 'Vesper Movies',
          'MaxStreamingBitrate': ?maxStreamingBitrate,
          'CodecProfiles': const <Map<String, Object?>>[],
          'TranscodingProfiles': <Map<String, Object?>>[
            if (!isLiveTv || !dialect.requiresMpegTsForLiveTv)
              {
                'Type': 'Video',
                'Container': 'mp4',
                'Protocol': 'hls',
                'VideoCodec': _jellyfinTranscodeVideoCodecs(dialect),
                'AudioCodec': 'aac,mp3,ac3,eac3,flac,opus,dts,truehd',
              },
            {
              'Type': 'Video',
              'Container': 'ts',
              'Protocol': 'hls',
              'VideoCodec': _jellyfinTranscodeVideoCodecsTs(),
              'AudioCodec': 'aac,mp3,ac3,eac3,opus,dts',
            },
            if (audioProfile)
              const {
                'Type': 'Audio',
                'Container': 'mp3',
                'AudioCodec': 'mp3',
                'Protocol': 'http',
                'Context': 'Streaming',
                'MaxAudioChannels': '2',
              },
          ],
          'DirectPlayProfiles': <Map<String, Object?>>[
            {
              'Type': 'Video',
              'Container': 'mp4,mkv,m4v,webm,mov,ts,mpegts',
              'VideoCodec': _jellyfinDirectPlayVideoCodecs(),
            },
            if (audioProfile)
              const {
                'Type': 'Audio',
                'Container': 'flac,mp3,ogg,oga,opus,m4a,m4b,aac,alac,wav,aiff,wma,webma',
                'AudioCodec': 'flac,mp3,aac,alac,opus,vorbis,wav,wma',
              },
          ],
          'SubtitleProfiles': <Map<String, Object?>>[
            const {'Format': 'srt', 'Method': 'Embed'},
            const {'Format': 'ass', 'Method': 'Embed'},
            const {'Format': 'ssa', 'Method': 'Embed'},
            const {'Format': 'vtt', 'Method': 'Embed'},
            const {'Format': 'pgssub', 'Method': 'Embed'},
            const {'Format': 'dvdsub', 'Method': 'Embed'},
            const {'Format': 'dvbsub', 'Method': 'Embed'},
            if (!burnSubtitles) ...const [
              {'Format': 'srt', 'Method': 'External'},
              {'Format': 'ass', 'Method': 'External'},
              {'Format': 'ssa', 'Method': 'External'},
              {'Format': 'vtt', 'Method': 'External'},
            ],
          ],
        },
      },
    );
    throwIfHttpError(response);
    final data = response.data;
    if (data is! Map<String, dynamic> || data['MediaSources'] is! List) {
      throw MediaServerHttpException(
        type: MediaServerHttpErrorType.unknown,
        statusCode: response.statusCode,
        message: 'Malformed Jellyfin PlaybackInfo response',
      );
    }
    return data;
  }

  @override
  Future<ExternalIds> fetchExternalIds(String itemId) async {
    final item = await fetchItem(itemId);
    final raw = item?.raw;
    final providerIds = raw is Map<String, dynamic> ? raw['ProviderIds'] : null;
    if (providerIds is Map<String, dynamic>) {
      return ExternalIds.fromJellyfinProviderIds(providerIds);
    }
    return const ExternalIds();
  }

  @override
  Map<String, String> get streamHeaders => const {};

  Future<void> _postPlayingState(
    String path, {
    required String itemId,
    required Duration position,
    required bool isPaused,
    String? playSessionId,
    String? playMethod,
    String? liveStreamId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    final response = await _http.post(
      path,
      body: {
        'ItemId': itemId,
        'MediaSourceId': ?mediaSourceId,
        'AudioStreamIndex': ?audioStreamIndex,
        'SubtitleStreamIndex': ?subtitleStreamIndex,
        'PositionTicks': msToJellyfinTicks(position.inMilliseconds),
        'CanSeek': true,
        'IsPaused': isPaused,
        'IsMuted': false,
        'PlayMethod': playMethod ?? 'DirectPlay',
        'RepeatMode': 'RepeatNone',
        'PlaybackOrder': 'Default',
        'PlaySessionId': ?_resolvePlaySessionId(playSessionId, itemId),
        'LiveStreamId': ?liveStreamId,
      },
    );
    throwIfHttpError(response);
  }

  String? _resolvePlaySessionId(String? playSessionId, String itemId) {
    if (playSessionId != null) return playSessionId;
    if (!dialect.requiresPlaySessionId) return null;
    return 'vyse-replay-$itemId';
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
  }) => _postPlayingState(
    '/Sessions/Playing',
    itemId: itemId,
    position: position,
    isPaused: false,
    playSessionId: playSessionId,
    playMethod: playMethod,
    liveStreamId: liveStreamId,
    mediaSourceId: mediaSourceId,
    audioStreamIndex: audioStreamIndex,
    subtitleStreamIndex: subtitleStreamIndex,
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
  }) => _postPlayingState(
    '/Sessions/Playing/Progress',
    itemId: itemId,
    position: position,
    isPaused: isPaused,
    playSessionId: playSessionId,
    playMethod: playMethod,
    liveStreamId: liveStreamId,
    mediaSourceId: mediaSourceId,
    audioStreamIndex: audioStreamIndex,
    subtitleStreamIndex: subtitleStreamIndex,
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
  }) async {
    final response = await _http.post(
      '/Sessions/Playing/Stopped',
      body: {
        'ItemId': itemId,
        'MediaSourceId': ?mediaSourceId,
        'AudioStreamIndex': ?audioStreamIndex,
        'SubtitleStreamIndex': ?subtitleStreamIndex,
        'PositionTicks': msToJellyfinTicks(position.inMilliseconds),
        'Failed': false,
        'PlaySessionId': ?_resolvePlaySessionId(playSessionId, itemId),
        'LiveStreamId': ?liveStreamId,
      },
    );
    throwIfHttpError(response);
  }
}
