part of '../../jellyfin_client.dart';

mixin _JellyfinLiveTvMethods on _JellyfinClientInternals {
  Future<bool> hasLiveTv() async {
    try {
      final response = await _http.get(
        '/LiveTv/Channels',
        queryParameters: {'limit': '1', 'userId': connection.userId},
      );
      if (response.statusCode != 200) return false;
      final data = response.data;
      if (data is Map<String, dynamic>) {
        final total = data['TotalRecordCount'];
        if (total is int) return total > 0;
        final items = data['Items'];
        if (items is List) return items.isNotEmpty;
      }
      return false;
    } catch (e) {
      appLogger.d('${dialect.productName} Live TV probe failed', error: e);
      return false;
    }
  }

  Future<List<LiveTvChannel>> fetchLiveTvChannels() async {
    final items = await _safeFetchItemsArray('/LiveTv/Channels', {
      'userId': connection.userId,
      'enableImages': 'true',
      'enableUserData': 'true',
      'sortBy': 'SortName',
      'sortOrder': 'Ascending',
    });
    return items.map(_channelFromJson).toList();
  }

  Future<List<LiveTvProgram>> fetchLiveTvPrograms({
    List<String> channelIds = const [],
    int? beginsAt,
    int? endsAt,
  }) async {
    DateTime? toDt(int? epoch) => epoch == null ? null : DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);
    final params = <String, dynamic>{
      'userId': connection.userId,
      'enableImages': 'true',
      'fields': 'Overview',
      'sortBy': 'StartDate',
      'sortOrder': 'Ascending',
      if (channelIds.isNotEmpty) 'channelIds': channelIds.join(','),
      if (beginsAt != null) 'minEndDate': toDt(beginsAt)!.toIso8601String(),
      if (endsAt != null) 'maxStartDate': toDt(endsAt)!.toIso8601String(),
    };
    final items = await _safeFetchItemsArray('/LiveTv/Programs', params);
    return items.map(_programFromJson).toList();
  }

  LiveTvProgram _programFromJson(Map<String, dynamic> json) {
    final id = json['Id'] as String?;

    final tags = json['ImageTags'];
    String? primaryTag;
    if (tags is Map<String, dynamic>) {
      primaryTag = tags['Primary'] as String?;
    }
    final thumbPath = (id != null && primaryTag != null)
        ? _absolutizeImagePath('/Items/${_segment(id)}/Images/Primary?tag=${Uri.encodeComponent(primaryTag)}')
        : null;
    final timerId = json['TimerId'] as String?;
    final seriesTimerId = json['SeriesTimerId'] as String?;
    final recording = timerId != null && timerId.isNotEmpty;
    return LiveTvProgram(
      key: id,
      ratingKey: id,
      guid: id,
      title: json['Name'] as String? ?? t.liveTv.unknownProgram,
      summary: json['Overview'] as String?,
      type: 'episode',
      year: (json['ProductionYear'] as num?)?.toInt(),
      beginsAt: jellyfinIsoToEpochSeconds(json['StartDate'] as String?),
      endsAt: jellyfinIsoToEpochSeconds(json['EndDate'] as String?),
      grandparentTitle: json['SeriesName'] as String?,
      parentTitle: json['SeasonName'] as String?,
      index: (json['IndexNumber'] as num?)?.toInt(),
      parentIndex: (json['ParentIndexNumber'] as num?)?.toInt(),
      thumb: thumbPath,
      art: null,
      channelIdentifier: json['ChannelId'] as String?,
      channelCallSign: json['ChannelCallSign'] as String? ?? json['ChannelName'] as String?,
      live: json['IsLive'] as bool?,
      premiere: json['IsPremiere'] as bool?,
      subscriptionId: recording ? '$_jfTimerRuleKeyPrefix$timerId' : null,
      grandparentSubscriptionId: recording && seriesTimerId != null && seriesTimerId.isNotEmpty
          ? '$_jfSeriesRuleKeyPrefix$seriesTimerId'
          : null,
      serverId: serverId,
      serverName: serverName,
    );
  }

  LiveTvChannel _channelFromJson(Map<String, dynamic> json) {
    final id = json['Id'] as String? ?? '';
    final name = json['Name'] as String?;
    final number = json['Number'] as String? ?? json['ChannelNumber'] as String?;
    final tags = json['ImageTags'];
    String? primaryTag;
    if (tags is Map<String, dynamic>) {
      primaryTag = tags['Primary'] as String?;
    }
    final thumbPath = primaryTag != null
        ? _absolutizeImagePath('/Items/${_segment(id)}/Images/Primary?tag=${Uri.encodeComponent(primaryTag)}')
        : null;
    return LiveTvChannel(
      key: id,
      identifier: id,
      callSign: json['CallSign'] as String?,
      title: name,
      thumb: thumbPath,
      art: null,
      number: number,
      hd: false,
      lineup: null,
      slug: null,
      drm: null,
      serverId: serverId,
      serverName: serverName,
    );
  }

  Future<void> _closeLiveStream(String liveStreamId) async {
    try {
      final response = await _http.post(
        '/LiveStreams/Close',
        queryParameters: {'liveStreamId': liveStreamId},
        timeout: MediaServerTimeouts.tuneTransport,
      );
      throwIfHttpError(response);
    } catch (error, stackTrace) {
      appLogger.w('Failed to close a ${dialect.productName} live stream', error: error, stackTrace: stackTrace);
    }
  }

  Future<void> _stopActiveEncodings(String playSessionId) async {
    try {
      final response = await _http.delete(
        '/Videos/ActiveEncodings',
        queryParameters: {'deviceId': connection.deviceId, 'playSessionId': playSessionId},
      );
      throwIfHttpError(response);
    } catch (error, stackTrace) {
      appLogger.w('Failed to stop a ${dialect.productName} live transcode', error: error, stackTrace: stackTrace);
    }
  }

  @override
  LiveTvSupport get liveTv => _JellyfinLiveTvSupport(this as JellyfinClient);
}

class _JellyfinLiveTvSupport implements LiveTvSupport {
  final JellyfinClient _client;
  _JellyfinLiveTvSupport(this._client);

  @override
  LiveTvDvrSupport? get dvr => _JellyfinLiveTvDvrSupport(_client);

  @override
  Future<bool> isAvailable() => _client.hasLiveTv();

  @override
  Future<List<LiveTvChannel>> fetchChannels({String? lineup}) => _client.fetchLiveTvChannels();

  @override
  Future<List<LiveTvProgram>> fetchSchedule({DateTime? from, DateTime? to}) {
    int? toEpoch(DateTime? dt) => dt == null ? null : dt.millisecondsSinceEpoch ~/ 1000;
    return _client.fetchLiveTvPrograms(beginsAt: toEpoch(from), endsAt: toEpoch(to));
  }

  Future<LiveTvStreamResolution?> _resolveStreamUrl(
    String channelKey, {
    required TranscodeQualityPreset quality,
    bool forceTranscode = false,
  }) async {
    final wantsDirect = !forceTranscode;
    final Map<String, dynamic> info;
    try {
      info = await _client
          .getPlaybackInfo(
            channelKey,
            isLiveTv: true,
            maxStreamingBitrate: quality.isOriginal ? 100_000_000 : (quality.videoBitrateKbps ?? 100_000) * 1000,
            autoOpenLiveStream: true,
            enableDirectPlay: wantsDirect,
            enableDirectStream: wantsDirect,
            enableTranscoding: true,
            allowVideoStreamCopy: true,
            allowAudioStreamCopy: true,
          )
          .timeoutReleasingLate(
            MediaServerTimeouts.tune,
            operation: '${_client.dialect.productName} Live TV tune',
            releaseLate: _releaseLateNegotiation,
          );
    } on TimeoutException catch (error) {
      throw MediaServerHttpException.from(error);
    }
    final sources = info['MediaSources'] as List;
    if (sources.isEmpty) return null;
    final firstSource = sources.first;
    if (firstSource is! Map<String, dynamic>) {
      throw PlaybackException(
        t.liveTv.invalidPlaybackData(product: _client.dialect.productName),
        reason: PlaybackFailureReason.invalidPlaybackData,
      );
    }
    final source = firstSource;

    String? nonEmptyString(dynamic raw) => raw is String && raw.isNotEmpty ? raw : null;

    var playSessionId = nonEmptyString(info['PlaySessionId']);
    var mediaSourceId = nonEmptyString(source['Id']);
    final liveStreamId = _openedLiveStreamId(source);

    final container = nonEmptyString(source['Container']);
    LiveTvStreamResolution directResolution(String container, String playMethod) {
      final query = <String, String>{
        'Static': 'true',
        'MediaSourceId': ?mediaSourceId,
        'LiveStreamId': ?liveStreamId,
        'DeviceId': _client.connection.deviceId,
      };
      final directPath = Uri(
        path: '/Videos/${_segment(channelKey)}/stream.$container',
        queryParameters: query,
      ).toString();
      return LiveTvStreamResolution(
        url: _client._withApiKey(directPath),
        playSessionId: playSessionId,
        mediaSourceId: mediaSourceId,
        liveStreamId: liveStreamId,
        playMethod: playMethod,
      );
    }

    if (wantsDirect && container != null && source['SupportsDirectPlay'] == true) {
      return directResolution(container, 'DirectPlay');
    }

    final rawUrl = nonEmptyString(source['TranscodingUrl']);
    final rawUri = rawUrl == null ? null : Uri.tryParse(rawUrl);
    if (rawUrl != null && rawUri != null && rawUri.path.toLowerCase().endsWith('.m3u8')) {
      final url = _client._withApiKey(rawUrl);
      final query = Uri.tryParse(url)?.queryParameters;
      playSessionId ??= query?['PlaySessionId'];
      mediaSourceId ??= query?['MediaSourceId'];
      return LiveTvStreamResolution(
        url: url,
        playSessionId: playSessionId,
        mediaSourceId: mediaSourceId,
        liveStreamId: liveStreamId,
        playMethod: 'Transcode',
      );
    }

    if (wantsDirect && container != null && source['SupportsDirectStream'] == true) {
      return directResolution(container, 'DirectStream');
    }

    appLogger.w('${_client.dialect.productName} Live TV negotiation returned neither a direct nor an HLS stream');
    if (liveStreamId != null) {
      unawaited(_client._closeLiveStream(liveStreamId));
    }
    return null;
  }

  static String? _openedLiveStreamId(Map<String, dynamic> source) {
    final named = source['LiveStreamId'];
    if (named is String && named.isNotEmpty) return named;
    final transcodingUrl = source['TranscodingUrl'];
    if (transcodingUrl is! String) return null;
    final fromUrl = Uri.tryParse(transcodingUrl)?.queryParameters['LiveStreamId'];
    return fromUrl == null || fromUrl.isEmpty ? null : fromUrl;
  }

  Future<void> _releaseLateNegotiation(Map<String, dynamic> info) async {
    final source = (info['MediaSources'] as List).firstOrNull;
    final liveStreamId = source is Map<String, dynamic> ? _openedLiveStreamId(source) : null;
    if (liveStreamId == null) return;
    appLogger.i('${_client.dialect.productName} Live TV tune answered after its caller gave up; closing its stream');
    await _client._closeLiveStream(liveStreamId);
  }

  @override
  Future<LiveTvPlaybackSession?> startPlayback(
    String channelKey, {
    String? dvrKey,
    TranscodeQualityPreset quality = TranscodeQualityPreset.original,
  }) async {
    final resolution = await _resolveStreamUrl(channelKey, quality: quality);
    if (resolution == null) return null;
    return _JellyfinLiveTvPlaybackSession(_client, channelKey, quality, resolution);
  }

  String get _favoritesPrefsKey => 'jellyfin_fav_channels:${_client.connection.id}';

  String get _legacyFavoritesPrefsKey => 'jellyfin_fav_channels:${_client.serverId}';

  @override
  Future<String> buildFavoriteChannelSource({String? lineup}) async => 'server://${_client.serverId}/jellyfin';

  @override
  String get favoriteStoreKey => 'jellyfin:${_client.connection.id}';

  @override
  FavoriteChannelPersistenceMode get favoritePersistenceMode => FavoriteChannelPersistenceMode.serverSlice;

  Future<List<FavoriteChannel>> _readPersistedFavoriteChannels({bool migrate = true, void Function()? checkCurrent}) =>
      _client._favoritesRepository.read(
        key: _favoritesPrefsKey,
        legacyKey: _legacyFavoritesPrefsKey,
        migrate: migrate,
        checkCurrent: checkCurrent,
      );

  @override
  Future<List<FavoriteChannel>> fetchFavoriteChannels({bool migrate = true, void Function()? checkCurrent}) =>
      _readPersistedFavoriteChannels(migrate: migrate, checkCurrent: checkCurrent);

  @override
  Future<void> setFavoriteChannels(List<FavoriteChannel> channels, {void Function()? checkCurrent}) async {
    checkCurrent?.call();
    final previous = await _readPersistedFavoriteChannels(checkCurrent: checkCurrent);
    final previousIds = previous.map((channel) => channel.id).toSet();
    final requestedIds = channels.map((channel) => channel.id).toSet();
    final confirmedIds = {...previousIds};
    Object? firstError;
    StackTrace? firstStackTrace;

    Future<void> applyMutation(String id, bool isFavorite) async {
      checkCurrent?.call();
      try {
        await _client._setItemFavorite(id, isFavorite);
        if (isFavorite) {
          confirmedIds.add(id);
        } else {
          confirmedIds.remove(id);
        }
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
        appLogger.w(
          'Failed to update a ${_client.dialect.productName} favorite channel',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    for (final id in requestedIds.difference(previousIds)) {
      await applyMutation(id, true);
    }
    for (final id in previousIds.difference(requestedIds)) {
      await applyMutation(id, false);
    }

    final confirmed = <FavoriteChannel>[
      for (final channel in channels)
        if (confirmedIds.contains(channel.id)) channel,
      for (final channel in previous)
        if (!requestedIds.contains(channel.id) && confirmedIds.contains(channel.id)) channel,
    ];
    checkCurrent?.call();
    await _client._favoritesRepository.write(_favoritesPrefsKey, confirmed, checkCurrent: checkCurrent);

    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStackTrace!);
    }
  }
}

class _JellyfinLiveTvPlaybackSession implements LiveTvPlaybackSession {
  final JellyfinClient _client;
  final String _channelKey;
  final TranscodeQualityPreset _quality;
  final String _url;
  final String? _playMethod;
  final String? _playSessionId;
  final String? _liveStreamId;
  final JellyfinLiveSessionTracker _tracker;

  _JellyfinLiveTvPlaybackSession(this._client, this._channelKey, this._quality, LiveTvStreamResolution resolution)
    : _url = resolution.url,
      _playMethod = resolution.playMethod,
      _playSessionId = resolution.playSessionId,
      _liveStreamId = resolution.liveStreamId,
      _tracker = JellyfinLiveSessionTracker(
        playSessionId: resolution.playSessionId,
        mediaSourceId: resolution.mediaSourceId,
        liveStreamId: resolution.liveStreamId,
        playMethod: resolution.playMethod,
      );

  @override
  LiveProgramInfo get program => LiveProgramInfo.none;

  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.stopAndExit;

  @override
  CaptureBuffer? get captureBuffer => null;

  @override
  List<MediaSubtitleTrack> get subtitleTracks => const [];

  @override
  bool get canTimeShift => false;

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async =>
      offsetSeconds == null && subtitleTrack == null ? _url : null;

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async {
    await _tracker.report(
      client: _client,
      itemId: _channelKey,
      state: state,
      position: Duration(milliseconds: positionMs),
      duration: Duration(milliseconds: durationMs),
    );
    return null;
  }

  @override
  Future<void> discard() async {
    final playSessionId = _playSessionId;
    if (_playMethod == 'Transcode' && playSessionId != null) {
      await _client._stopActiveEncodings(playSessionId);
    }
    final liveStreamId = _liveStreamId;
    if (liveStreamId != null) await _client._closeLiveStream(liveStreamId);
  }

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) async {
    if (_playMethod == 'Transcode' || directStream) return this;
    final replacement = await _JellyfinLiveTvSupport(
      _client,
    )._resolveStreamUrl(_channelKey, quality: _quality, forceTranscode: true);
    if (replacement == null) return null;
    final liveStreamId = _liveStreamId;
    if (liveStreamId != null) {
      unawaited(_client._closeLiveStream(liveStreamId));
    }
    return _JellyfinLiveTvPlaybackSession(_client, _channelKey, _quality, replacement);
  }
}
