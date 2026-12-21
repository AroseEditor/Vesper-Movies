import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;
import 'package:flutter/services.dart';

import '../support/audio_channel_limit.dart';
import '../support/player_settings.dart';
import '../support/app_logger.dart';
import '../models.dart';
import 'audio_rendering_mode.dart';
import 'player_base.dart';
import 'video_decoder_hold.dart';

typedef _AudioStateRequest = ({
  bool passthrough,
  bool normalization,
  AudioChannelLimit channelLimit,
  int downmixCenterBoostDb,
  bool downmixNormalize,
  double rate,
});

typedef _AudioStateGenerations = ({int passthrough, int normalization, int downmix, int rate});

class PlayerNative extends PlayerBase {
  PlayerNative({bool hardwareDecoding = true})
    : _hardwareDecoding = hardwareDecoding,
      methodChannel = const MethodChannel('vyse/mpv_player'),
      eventChannel = const EventChannel('vyse/mpv_player/events'),
      audioOnly = false;

  PlayerNative.audio({bool secondary = false, bool listener = false, bool radio = false})
    : methodChannel = MethodChannel(
        listener
            ? 'vyse/mpv_audio_listener'
            : (radio
                ? 'vyse/mpv_audio_player_3'
                : (secondary ? 'vyse/mpv_audio_player_2' : 'vyse/mpv_audio_player')),
      ),
      eventChannel = EventChannel(
        listener
            ? 'vyse/mpv_audio_listener/events'
            : (radio
                ? 'vyse/mpv_audio_player_3/events'
                : (secondary ? 'vyse/mpv_audio_player_2/events' : 'vyse/mpv_audio_player/events')),
      ),
      audioOnly = true,
      _hardwareDecoding = true;

  final bool _hardwareDecoding;

  String _dvConversionMode = 'auto';
  String _dvConversionLog = 'no';

  bool _hasArmedNext = false;
  String? _armedNextUri;
  int? _armedNextFd;
  Map<String, String> _armedNextHeaders = const {};
  Map<String, String>? _prefetchHeaders;

  @visibleForTesting
  static bool debugForceContentFdConversion = false;

  @visibleForTesting
  static bool? debugUseLinuxVideoPlane;

  static bool get usesLinuxVideoPlane => debugUseLinuxVideoPlane ?? Platform.isLinux;

  @visibleForTesting
  static bool? debugUseAppleAudioOutput;

  static bool get usesAppleAudioOutput => debugUseAppleAudioOutput ?? (Platform.isIOS || Platform.isMacOS);

  static int? _cachedHeapSizeMB;

  static Future<int> getHeapSize() async {
    final cached = _cachedHeapSizeMB;
    if (cached != null) return cached;
    try {
      const channel = MethodChannel('vyse/mpv_player');
      final result = await channel.invokeMethod<int>('getHeapSize');
      if (result != null && result > 0) _cachedHeapSizeMB = result;
      return result ?? 0;
    } catch (e) {
      return 0;
    }
  }

  @visibleForTesting
  static void debugResetHeapSizeCache() => _cachedHeapSizeMB = null;

  bool _expectOpenFileLoad = false;

  final bool audioOnly;

  @override
  final MethodChannel methodChannel;

  @override
  final EventChannel eventChannel;

  @override
  String get logPrefix => audioOnly ? 'MPV-audio' : 'MPV';

  @override
  String get playerType => 'mpv';

  @override
  bool get providesNativeStats => Platform.isAndroid;

  @override
  bool get nativeDisposeIsStaleGuarded => Platform.isAndroid;

  static final String _nodeFormat = Platform.isAndroid ? 'string' : 'node';

  static String _normalizeDvConversionMode(String value) {
    return switch (value.toLowerCase()) {
      'disabled' || 'native' => 'disabled',
      'dv81' || 'p8' || 'p7_to_p8' || 'p7-to-p8' => 'dv81',
      'hevc' || 'hevc_strip' || 'p7_to_hevc' || 'p7-to-hevc' => 'hevc_strip',
      _ => 'auto',
    };
  }

  static String _normalizeBoolProperty(String value) {
    return switch (value.toLowerCase()) {
      '1' || 'true' || 'yes' || 'on' => 'yes',
      _ => 'no',
    };
  }

  static String _fixedLengthQuote(String value) {
    return '%${utf8.encode(value).length}%$value';
  }

  static String _uriTail(String uri) {
    final path = uri.split('?').first;
    return path.length <= 40 ? path : '…${path.substring(path.length - 40)}';
  }

  static String _escapePathListEntry(String value, String separator) => value.replaceAll(separator, '\\$separator');

  static String? _externalSubtitlesLoadfileOption(List<SubtitleTrack>? externalSubtitles) {
    final separator = Platform.isWindows ? ';' : ':';
    final escapedUris = externalSubtitles
        ?.map((subtitle) => subtitle.uri)
        .whereType<String>()
        .where((uri) => uri.isNotEmpty)
        .toSet()
        .map((uri) => _escapePathListEntry(uri, separator))
        .toList();
    if (escapedUris == null || escapedUris.isEmpty) return null;

    return 'sub-files=${_fixedLengthQuote(escapedUris.join(separator))}';
  }

  static String _httpHeaderFieldsLoadfileOption(Map<String, String> headers) {
    if (headers.isEmpty) return 'http-header-fields-clr=';
    final items = headers.entries.map((e) {
      final item = '${e.key}: ${e.value}'.replaceAll(',', r'\,');
      return item.endsWith(r'\') ? '$item ' : item;
    });
    return 'http-header-fields=${_fixedLengthQuote(items.join(','))}';
  }

  static String get _hardwareDecoder => Platform.isAndroid
      ? 'mediacodec,mediacodec-copy'
      : (Platform.isIOS || Platform.isMacOS)
          ? 'videotoolbox'
          : 'auto';

  Future<void>? _initFuture;
  Future<void> _audioStateTail = Future<void>.value();
  String _requestedLogLevel = 'warn';
  Future<void> _logLevelTail = Future<void>.value();
  Future<void>? _disposeFuture;
  bool _disposing = false;

  bool get _nativeCoreUnavailable => disposed || _disposing;

  @override
  Future<T?> invoke<T>(String method, [dynamic args]) {
    if (_nativeCoreUnavailable) return Future<T?>.value();
    return super.invoke<T>(method, args);
  }

  double _requestedRate = 1.0;

  Future<void> _ensureInitialized() async {
    if (initialized) return;
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      final result = await invoke<Object>('initialize', {
        if (!audioOnly) 'hardwareDecoding': _hardwareDecoding,
        if (!audioOnly && Platform.isAndroid)
          'subtitleRenderScale': PlayerSettings.subtitleRenderResolution.androidRenderScale,
        if (Platform.isAndroid) 'logLevel': _requestedLogLevel,
        'instanceId': nativeInstanceId,
      });
      if (result != true) {
        throw const PlayerInitializationException();
      }
      if (_nativeCoreUnavailable) throw StateError('Player was disposed during initialization');

      if (audioOnly) {
        await observeProperty('time-pos', 'double');
        await observeProperty('duration', 'double');
        await observeProperty('pause', 'flag');
        await observeProperty('eof-reached', 'flag');
        await observeProperty('playlist-pos', _nodeFormat);
        if (Platform.isIOS) {
          await invoke('setProperty', {'name': 'audio-exclusive', 'value': 'yes'});
        }
      } else {
        await observeCoreProperties(trackListFormat: _nodeFormat);
        await observeProperty('secondary-sid', 'string');
        await observeProperty('demuxer-cache-state', _nodeFormat);
        await observeProperty('audio-device-list', _nodeFormat);
        await observeProperty('audio-device', 'string');
        if (_hardwareDecoding) {
          await invoke('setProperty', {'name': 'hwdec', 'value': _hardwareDecoder});
        }
        await invoke('setProperty', {'name': 'volume-max', 'value': maxVolume.round().toString()});
      }

      if (_nativeCoreUnavailable) throw StateError('Player was disposed during initialization');
      initialized = true;
    } catch (e) {
      _initFuture = null;
      if (!_nativeCoreUnavailable) {
        errorController.add(PlayerError(e.toString(), cause: PlayerError.playerInitFailed));
      }
      rethrow;
    }
  }

  Future<int?> _openContentFd(String contentUri) async {
    try {
      return await invoke<int>('openContentFd', {'uri': contentUri});
    } catch (e) {
      return null;
    }
  }

  Future<void> _closeContentFd(int fd, {bool duringDispose = false}) async {
    try {
      if (duringDispose) {
        await super.invoke('closeContentFd', {'fd': fd});
      } else {
        await invoke('closeContentFd', {'fd': fd});
      }
    } catch (e) {
      appLogger.d('$logPrefix: closeContentFd($fd) failed', error: e);
    }
  }

  Future<(String, int?)> _toPlayableUri(String uri, {bool strict = false}) async {
    final convert = (Platform.isAndroid || debugForceContentFdConversion) && uri.startsWith('content://');
    if (!convert) return (uri, null);
    final fd = await _openContentFd(uri);
    if (fd == null) {
      if (strict) throw StateError('openContentFd failed for ${_uriTail(uri)}');
      return (uri, null);
    }
    return ('fdclose://$fd', fd);
  }

  @override
  Future<int?> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
    bool startLivePlaylistFromBeginning = false,
  }) async {
    if (_nativeCoreUnavailable) return null;
    await _ensureInitialized();
    if (_nativeCoreUnavailable) return null;
    await _clearArmedNext(adoptIfRolledIn: false);
    final startPosition = media.start ?? timelineOffset;
    final previousState = state;
    final previousPosition = currentPosition;
    final previousTimelineDuration = configuredTimelineDuration;
    final previousTimelineOffset = this.timelineOffset;
    final previousExternalSubtitleMetadata = snapshotExternalSubtitleMetadata();
    configureTimeline(duration: timelineDuration, offset: timelineOffset);
    clearTracks();
    deferTrackListUntilLoadStarts();
    setExternalSubtitleMetadata(externalSubtitles);
    resetPlaybackProgress(startPosition);
    setSeekable(false);

    final int? playlistEntryId;
    try {
      playlistEntryId = await _loadReplacement(
        media,
        startPosition: sourcePositionFor(startPosition),
        play: play,
        isLive: isLive,
        externalSubtitles: externalSubtitles,
        startLivePlaylistFromBeginning: startLivePlaylistFromBeginning,
      );
    } catch (_) {
      if (!_nativeCoreUnavailable) {
        configureTimeline(duration: previousTimelineDuration, offset: previousTimelineOffset);
        restorePlaybackProgress(previousState, position: previousPosition);
        restoreTracks(previousState);
        restoreExternalSubtitleMetadata(previousExternalSubtitleMetadata);
        setSeekable(previousState.seekable);
        resumeTrackListAdoption();
        _expectOpenFileLoad = false;
      }
      rethrow;
    }

    if (play) {
      await setProperty('pause', 'no');
    }
    return playlistEntryId;
  }

  static bool _relayHls(String uri) {
    final u = Uri.tryParse(uri);
    return u != null && u.scheme == 'http' && u.host == '127.0.0.1' && u.path.contains('/hls/');
  }

  Future<int?> _loadReplacement(
    Media media, {
    required Duration startPosition,
    required bool play,
    required bool isLive,
    required List<SubtitleTrack>? externalSubtitles,
    required bool startLivePlaylistFromBeginning,
  }) async {
    if (!audioOnly) await setVisible(true);

    final headerCommands = <Future<void>>[
      command(['change-list', 'http-header-fields', 'clr', '']),
    ];
    if (media.headers != null && media.headers!.isNotEmpty) {
      for (final entry in media.headers!.entries) {
        headerCommands.add(command(['change-list', 'http-header-fields', 'append', '${entry.key}: ${entry.value}']));
      }
    }
    if (audioOnly) _prefetchHeaders = null;
    await Future.wait(headerCommands);

    try {
      if (startPosition.inSeconds > 0) {
        await setProperty('start', (startPosition.inMilliseconds / 1000.0).toString());
      } else {
        await setProperty('start', 'none');
      }

      if (!play) {
        await setProperty('pause', 'yes');
      }
    } catch (e) {
      appLogger.w('MPV: pre-open playback defaults not applied', error: e);
    }

    final (uri, _) = await _toPlayableUri(media.uri);

    final loadfileArgs = ['loadfile', uri, 'replace'];
    final loadfileOptions = <String>[
      ?_externalSubtitlesLoadfileOption(externalSubtitles),
      if (audioOnly) _httpHeaderFieldsLoadfileOption(media.headers ?? const {}),
      'sid=no',
      'secondary-sid=no',
      if (isLive && startLivePlaylistFromBeginning) 'demuxer-lavf-o-append=live_start_index=0',
      if (isLive) ...const ['cache-pause-initial=yes', 'cache-pause-wait=6'],
      if (!isLive && _relayHls(uri)) 'demuxer-lavf-o-append=seg_max_retry=3',
    ];
    loadfileArgs.addAll(['-1', loadfileOptions.join(',')]);
    if (audioOnly) _expectOpenFileLoad = true;
    if (_nativeCoreUnavailable) return null;
    final loadfileReply = await invoke<Map>('command', {'args': loadfileArgs});
    if (audioOnly) _prefetchHeaders = media.headers ?? const {};
    final playlistEntryId = loadfileReply?['playlistEntryId'];
    return playlistEntryId is int ? playlistEntryId : null;
  }

  @override
  Future<void> play() async {
    if (_nativeCoreUnavailable) return;
    await setProperty('pause', 'no');
  }

  @override
  Future<void> pause() async {
    if (_nativeCoreUnavailable) return;
    await setProperty('pause', 'yes');
  }

  @override
  Future<void> stop() async {
    if (_nativeCoreUnavailable) return;
    await _clearArmedNext(adoptIfRolledIn: false);
    await command(['stop']);
    setSeekable(false);
    if (!audioOnly) await invoke('setVisible', {'visible': false});
  }

  @override
  Future<void> seek(Duration position) async {
    if (_nativeCoreUnavailable) return;
    await runSeek(
      position,
      () => command(['seek', (sourcePositionFor(position).inMilliseconds / 1000.0).toString(), 'absolute']),
    );
  }

  @override
  Future<void> setNext(Media? media) async {
    if (_nativeCoreUnavailable || !audioOnly || !initialized) return;

    await _clearArmedNext();
    if (media == null) return;

    final headers = media.headers ?? const <String, String>{};
    final networkArm = media.uri.startsWith('http://') || media.uri.startsWith('https://');
    final prefetch = networkArm && mapEquals(headers, _prefetchHeaders);
    await setProperty('prefetch-playlist', prefetch ? 'yes' : 'no');

    final (loadUri, fd) = await _toPlayableUri(media.uri, strict: true);

    final args = ['loadfile', loadUri, 'append', '-1', _httpHeaderFieldsLoadfileOption(headers)];
    try {
      await command(args);
    } catch (e) {
      if (fd != null) unawaited(_closeContentFd(fd));
      rethrow;
    }
    _hasArmedNext = true;
    _armedNextUri = media.uri;
    _armedNextFd = fd;
    _armedNextHeaders = headers;
    appLogger.d('MPV-audio: armed next ${_uriTail(media.uri)}');
  }

  Future<void> _clearArmedNext({bool adoptIfRolledIn = true, bool duringDispose = false}) async {
    if (!_hasArmedNext) return;
    final uri = _armedNextUri;
    final fd = _armedNextFd;
    final headers = _armedNextHeaders;
    _hasArmedNext = false;
    _armedNextUri = null;
    _armedNextFd = null;
    _armedNextHeaders = const {};

    String? pos;
    try {
      pos = duringDispose
          ? await super.invoke<String>('getProperty', {'name': 'playlist-pos'})
          : await getProperty('playlist-pos');
    } catch (_) {
    }
    if (pos == '1') {
      appLogger.d('MPV-audio: clear requested but armed entry already playing');
      if (adoptIfRolledIn) _completeArmedAdvance(uri, headers);
      return;
    }

    discardFrozenOutgoingPosition();
    appLogger.d('MPV-audio: clearing armed entry (playlist-remove 1)');
    try {
      if (duringDispose) {
        await super.invoke('command', {
          'args': ['playlist-remove', '1'],
        });
      } else {
        await command(['playlist-remove', '1']);
      }
    } on PlatformException {
      return;
    }
    if (fd == null) return;
    String? postPos;
    try {
      postPos = duringDispose
          ? await super.invoke<String>('getProperty', {'name': 'playlist-pos'})
          : await getProperty('playlist-pos');
    } catch (_) {}
    if (pos == '0' && postPos == '0') {
      unawaited(_closeContentFd(fd, duringDispose: duringDispose));
    }
  }

  void _completeArmedAdvance(String? uri, Map<String, String> headers) {
    takeSourceOwnership();
    _hasArmedNext = false;
    _armedNextUri = null;
    _armedNextFd = null;
    _armedNextHeaders = const {};
    _prefetchHeaders = headers;
    appLogger.d('MPV-audio: armed entry advanced → playlist-remove 0, ${_uriTail(uri ?? '')}');
    unawaited(_removeSpentPlaylistEntry());
    if (uri != null) trackTransitionController.add(uri);
  }

  Future<void> _removeSpentPlaylistEntry() async {
    try {
      await command(['playlist-remove', '0']);
    } catch (error, stackTrace) {
      appLogger.w('MPV-audio: failed to remove spent playlist entry', error: error, stackTrace: stackTrace);
    }
  }

  @override
  void handlePropertyChange(String name, dynamic value, {int? sourceId}) {
    if (audioOnly && name == 'playlist-pos') {
      if (_hasArmedNext) freezeOutgoingSourcePosition();
      appLogger.d('MPV-audio: playlist-pos=$value (armed=$_hasArmedNext)');
      return;
    }
    super.handlePropertyChange(name, value, sourceId: sourceId);
  }

  @override
  void handlePlayerEvent(String name, Map? data) {
    if (audioOnly && name == 'file-loaded') _handleAudioFileLoaded();
    super.handlePlayerEvent(name, data);
  }

  void _handleAudioFileLoaded() {
    if (_expectOpenFileLoad) {
      _expectOpenFileLoad = false;
      appLogger.d('MPV-audio: file-loaded (open)');
      return;
    }
    if (!_hasArmedNext) {
      appLogger.d('MPV-audio: file-loaded (nothing armed, ignored)');
      return;
    }
    _completeArmedAdvance(_armedNextUri, _armedNextHeaders);
  }

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    _disposing = true;
    final disposal = _disposeNative(preserveDisplayMode: preserveDisplayMode);
    _disposeFuture = disposal;
    return disposal;
  }

  Future<void> _disposeNative({required bool preserveDisplayMode}) async {
    if (disposed) return;
    if (_hasArmedNext) {
      try {
        await _clearArmedNext(adoptIfRolledIn: false, duringDispose: true);
      } catch (_) {
      }
    }
    await _audioStateTail;
    await super.dispose(preserveDisplayMode: preserveDisplayMode);
  }

  @override
  Future<void> selectAudioTrack(AudioTrack track) async {
    if (_nativeCoreUnavailable) return;
    await setProperty('aid', track.id);
  }

  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (_nativeCoreUnavailable) return;
    await setProperty('sid', track.id);
  }

  @override
  Future<void> selectSecondarySubtitleTrack(SubtitleTrack track) async {
    if (_nativeCoreUnavailable) return;
    await setProperty('secondary-sid', track.id);
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_nativeCoreUnavailable) return;
    final level = volume.clamp(0.0, maxVolume);
    await setProperty('volume', level.toString());
    if (!_nativeCoreUnavailable) setVolumeState(level);
  }

  @override
  Future<void> setRate(double rate) {
    if (_nativeCoreUnavailable) return Future<void>.value();
    _requestedRate = rate;
    return _enqueueAudioStateReconciliation(_rateAudioField);
  }

  @override
  Future<void> setAudioDevice(AudioDevice device) async {
    if (_nativeCoreUnavailable) return;
    await setProperty('audio-device', device.name);
  }

  @override
  Future<AudioRenderingMode?> getAudioRenderingMode() async {
    if (!Platform.isIOS || _nativeCoreUnavailable) return null;
    try {
      final raw = await invoke<Map<Object?, Object?>>('getAudioRenderingMode', const {});
      if (raw == null) return null;
      return AudioRenderingMode(
        name: raw['name'] as String? ?? 'unknown',
        rawValue: (raw['rawValue'] as num?)?.toInt() ?? 0,
        route: raw['route'] as String? ?? 'none',
        outputChannels: (raw['outputChannels'] as num?)?.toInt() ?? 0,
        maxOutputChannels: (raw['maxOutputChannels'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> setProperty(String name, String value) => _setProperty(name, value, synchronizeRate: true);

  Future<void> _setProperty(String name, String value, {required bool synchronizeRate}) async {
    if (_nativeCoreUnavailable) return;
    final updatesDvMode = (Platform.isIOS || Platform.isMacOS) && name == 'dv-conversion-mode';
    final updatesDvLog = (Platform.isIOS || Platform.isMacOS) && name == 'dv-conversion-log';
    if (updatesDvMode) value = _normalizeDvConversionMode(value);
    if (updatesDvLog) value = _normalizeBoolProperty(value);

    await _ensureInitialized();
    try {
      await invoke('setProperty', {'name': name, 'value': value});
    } on PlatformException catch (e) {
      if (!_nativeCoreUnavailable) rethrow;
      appLogger.d('MPV: $name write ended by player teardown (${e.code})');
      return;
    }
    if (_nativeCoreUnavailable) return;
    if (updatesDvMode) _dvConversionMode = value;
    if (updatesDvLog) _dvConversionLog = value;
    if (synchronizeRate && name == 'speed') {
      final rate = double.tryParse(value);
      if (rate != null && rate.isFinite) {
        _currentRate = rate;
        _requestedRate = rate;
        final accepted = _acceptedAudioState;
        _acceptedAudioState = (
          passthrough: accepted.passthrough,
          normalization: accepted.normalization,
          channelLimit: accepted.channelLimit,
          downmixCenterBoostDb: accepted.downmixCenterBoostDb,
          downmixNormalize: accepted.downmixNormalize,
          rate: rate,
        );
      } else {
        _currentRate = double.nan;
      }
    }
  }

  @override
  Future<String?> getProperty(String name) async {
    if (_nativeCoreUnavailable) return null;
    if ((Platform.isIOS || Platform.isMacOS) && name == 'dv-conversion-mode') {
      return _dvConversionMode;
    }
    if ((Platform.isIOS || Platform.isMacOS) && name == 'dv-conversion-log') {
      return _dvConversionLog;
    }
    await _ensureInitialized();
    return await invoke<String>('getProperty', {'name': name});
  }

  @override
  Future<Map<String, dynamic>> getStats() async {
    if (_nativeCoreUnavailable || !Platform.isAndroid) return super.getStats();
    await _ensureInitialized();
    final result = await invoke<Map>('getStats');
    return Map<String, dynamic>.from(result ?? const {});
  }

  static const _playheadRelocatingCommands = {'sub-seek'};

  @override
  Future<void> command(List<String> args) async {
    if (_nativeCoreUnavailable) return;
    await _ensureInitialized();
    if (_nativeCoreUnavailable) return;
    if (args.isEmpty || !_playheadRelocatingCommands.contains(args.first)) {
      await invoke('command', {'args': args});
      return;
    }

    final token = beginPlayheadRelocation();
    announcePlayheadJump(null);
    await invoke('command', {'args': args});
    commitPlayheadRelocation(token);
    final seconds = double.tryParse(await invoke<String>('getProperty', {'name': 'time-pos'}) ?? '');
    if (seconds != null && seconds.isFinite && !seconds.isNegative) {
      publishPlayheadRelocation(Duration(milliseconds: (seconds * 1000).round()) + timelineOffset, token: token);
    }
  }

  @override
  bool get needsDecoderRefreshAfterDisplaySwitch => Platform.isAndroid;

  @override
  Future<void> awaitDisplayModeSwitch({int extraDelayMs = 0}) async {
    if (_nativeCoreUnavailable || audioOnly || !Platform.isIOS) return;
    await _ensureInitialized();
    await invoke('awaitDisplayModeSwitch', {'extraDelayMs': extraDelayMs});
  }

  int _decoderHoldTokens = 0;

  @override
  VideoDecoderHold? holdVideoDecoderAtPreload() {
    if (_nativeCoreUnavailable || audioOnly || !Platform.isAndroid || !initialized) return null;
    final token = ++_decoderHoldTokens;
    final format = invoke<Map<Object?, Object?>>('holdVideoDecoder', {'token': token}).then<DemuxedVideoFormat?>(
      (answer) => answer == null
          ? null
          : (
              fps: (answer['fps'] as num?)?.toDouble(),
              width: (answer['width'] as num?)?.toInt() ?? 0,
              height: (answer['height'] as num?)?.toInt() ?? 0,
            ),
      onError: (Object e, StackTrace stackTrace) {
        appLogger.w('Video decoder hold failed', error: e, stackTrace: stackTrace);
        return null;
      },
    );
    return VideoDecoderHold(
      format: format,
      release: () async {
        try {
          await invoke<void>('releaseVideoDecoderHold', {'token': token});
        } catch (e, stackTrace) {
          appLogger.w('Video decoder hold release failed', error: e, stackTrace: stackTrace);
        }
      },
    );
  }

  @override
  Future<void> setLogLevel(String level) async {
    if (_nativeCoreUnavailable) return;
    if (Platform.isAndroid) {
      _requestedLogLevel = level;
      final request = _logLevelTail.then((_) async {
        if (_nativeCoreUnavailable) return;
        await _ensureInitialized();
        await invoke('setLogLevel', {'level': level});
      });
      _logLevelTail = request.catchError((Object _) {});
      return request;
    }
    await _ensureInitialized();
    await invoke('setLogLevel', {'level': level});
  }

  @override
  Future<bool> setVisible(bool visible, {bool restoreOnWindowVisible = false}) async {
    if (_nativeCoreUnavailable) return false;
    final changed = await super.setVisible(visible, restoreOnWindowVisible: restoreOnWindowVisible);
    return changed && !_nativeCoreUnavailable;
  }

  static const int _passthroughAudioField = 1 << 0;
  static const int _normalizationAudioField = 1 << 1;
  static const int _downmixAudioField = 1 << 2;
  static const int _rateAudioField = 1 << 3;

  bool _passthroughRequested = false;
  bool _passthroughActive = false;
  bool _normalizationRequested = false;
  bool _normalizationActive = false;
  AudioChannelLimit _channelLimitRequested = AudioChannelLimit.original;
  AudioChannelLimit _activeChannelLimit = AudioChannelLimit.original;
  int _downmixCenterBoostDb = 0;
  int _activeDownmixCenterBoostDb = 0;
  bool _downmixNormalize = false;
  bool _activeDownmixNormalize = false;
  double _currentRate = 1.0;
  int _passthroughGeneration = 0;
  int _normalizationGeneration = 0;
  int _downmixGeneration = 0;
  int _rateGeneration = 0;
  _AudioStateRequest _acceptedAudioState = const (
    passthrough: false,
    normalization: false,
    channelLimit: AudioChannelLimit.original,
    downmixCenterBoostDb: 0,
    downmixNormalize: false,
    rate: 1.0,
  );

  @override
  bool get audioPassthroughActive => _passthroughActive;

  static String get _passthroughCodecs => usesAppleAudioOutput ? 'ac3,eac3' : 'ac3,eac3,dts,dts-hd,truehd';

  Future<String> _resolvePassthroughCodecs() async {
    if (!Platform.isAndroid && !Platform.isIOS) return _passthroughCodecs;
    try {
      return await invoke<String>('getAudioSpdifCodecs') ?? '';
    } catch (error, stackTrace) {
      appLogger.w('MPV: audio route inspection failed; decoding instead', error: error, stackTrace: stackTrace);
      return '';
    }
  }

  _AudioStateRequest get _requestedAudioState => (
    passthrough: _passthroughRequested,
    normalization: _normalizationRequested,
    channelLimit: _channelLimitRequested,
    downmixCenterBoostDb: _downmixCenterBoostDb,
    downmixNormalize: _downmixNormalize,
    rate: _requestedRate,
  );

  _AudioStateRequest _rebaseAudioState(_AudioStateRequest accepted, _AudioStateRequest requested, int fields) => (
    passthrough: fields & _passthroughAudioField != 0 ? requested.passthrough : accepted.passthrough,
    normalization: fields & _normalizationAudioField != 0 ? requested.normalization : accepted.normalization,
    channelLimit: fields & _downmixAudioField != 0 ? requested.channelLimit : accepted.channelLimit,
    downmixCenterBoostDb: fields & _downmixAudioField != 0
        ? requested.downmixCenterBoostDb
        : accepted.downmixCenterBoostDb,
    downmixNormalize: fields & _downmixAudioField != 0 ? requested.downmixNormalize : accepted.downmixNormalize,
    rate: fields & _rateAudioField != 0 ? requested.rate : accepted.rate,
  );

  void _restoreFailedRequestedFields(_AudioStateRequest previous, int fields, _AudioStateGenerations generations) {
    if (fields & _passthroughAudioField != 0 && generations.passthrough == _passthroughGeneration) {
      _passthroughRequested = previous.passthrough;
    }
    if (fields & _normalizationAudioField != 0 && generations.normalization == _normalizationGeneration) {
      _normalizationRequested = previous.normalization;
    }
    if (fields & _downmixAudioField != 0 && generations.downmix == _downmixGeneration) {
      _channelLimitRequested = previous.channelLimit;
      _downmixCenterBoostDb = previous.downmixCenterBoostDb;
      _downmixNormalize = previous.downmixNormalize;
    }
    if (fields & _rateAudioField != 0 && generations.rate == _rateGeneration) {
      _requestedRate = previous.rate;
    }
  }

  Future<void> _enqueueAudioStateReconciliation(int fields) {
    final requested = _requestedAudioState;
    if (fields & _passthroughAudioField != 0) ++_passthroughGeneration;
    if (fields & _normalizationAudioField != 0) ++_normalizationGeneration;
    if (fields & _downmixAudioField != 0) ++_downmixGeneration;
    if (fields & _rateAudioField != 0) ++_rateGeneration;
    final generations = (
      passthrough: _passthroughGeneration,
      normalization: _normalizationGeneration,
      downmix: _downmixGeneration,
      rate: _rateGeneration,
    );
    final operation = _audioStateTail.then((_) => _reconcileAudioState(requested, fields, generations));
    _audioStateTail = operation.catchError((Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _reconcileAudioState(
    _AudioStateRequest requested,
    int fields,
    _AudioStateGenerations generations,
  ) async {
    if (_nativeCoreUnavailable) return;
    final previous = _acceptedAudioState;
    final target = _rebaseAudioState(previous, requested, fields);
    try {
      await _applyAudioState(target);
      if (_nativeCoreUnavailable) return;
      _acceptedAudioState = target;
    } catch (error, stackTrace) {
      try {
        await _applyAudioState(
          previous,
          forceDownmix: fields & _downmixAudioField != 0,
          forceNormalization: fields & _downmixAudioField != 0,
        );
      } catch (rollbackError, rollbackStackTrace) {
        appLogger.e(
          'MPV: failed to restore accepted audio state',
          error: rollbackError,
          stackTrace: rollbackStackTrace,
        );
      }
      _restoreFailedRequestedFields(previous, fields, generations);
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _applyAudioState(
    _AudioStateRequest target, {
    bool forceDownmix = false,
    bool forceNormalization = false,
  }) async {
    if (_nativeCoreUnavailable) return;
    final passthroughShouldBeActive =
        target.passthrough &&
        target.rate == 1.0 &&
        target.channelLimit != AudioChannelLimit.stereo &&
        !target.normalization;
    final normalizationShouldBeActive = target.normalization;

    if (_passthroughActive && !passthroughShouldBeActive) {
      await _applyPassthrough(false);
    }
    if (_currentRate != target.rate) {
      await _setProperty('speed', target.rate.toString(), synchronizeRate: false);
      _currentRate = target.rate;
    }
    if (forceDownmix ||
        _activeChannelLimit != target.channelLimit ||
        (target.channelLimit != AudioChannelLimit.original &&
            (_activeDownmixCenterBoostDb != target.downmixCenterBoostDb ||
                _activeDownmixNormalize != target.downmixNormalize))) {
      await super.setAudioChannelLimit(
        target.channelLimit,
        centerBoostDb: target.downmixCenterBoostDb,
        normalize: target.downmixNormalize,
      );
      _activeChannelLimit = target.channelLimit;
      _activeDownmixCenterBoostDb = target.downmixCenterBoostDb;
      _activeDownmixNormalize = target.downmixNormalize;
    }
    if (forceNormalization || _normalizationActive != normalizationShouldBeActive) {
      await super.setAudioNormalization(normalizationShouldBeActive);
      _normalizationActive = normalizationShouldBeActive;
    }
    if (passthroughShouldBeActive && !_passthroughActive) {
      await _applyPassthrough(true);
    }
  }

  @override
  Future<void> setAudioPassthrough(bool enabled) {
    if (_nativeCoreUnavailable) return Future<void>.value();
    _passthroughRequested = enabled;
    return _enqueueAudioStateReconciliation(_passthroughAudioField);
  }

  Future<void> _applyPassthrough(bool enabled) async {
    await setProperty('audio-spdif', enabled ? await _resolvePassthroughCodecs() : '');
    if (_nativeCoreUnavailable) return;

    _passthroughActive = enabled;
    if (!usesAppleAudioOutput && !Platform.isAndroid) {
      try {
        await setProperty('audio-exclusive', enabled ? 'yes' : 'no');
      } catch (error, stackTrace) {
        appLogger.w('MPV: failed to update exclusive-audio hint', error: error, stackTrace: stackTrace);
      }
    }
  }

  @override
  Future<void> setAudioNormalization(bool enabled) {
    if (_nativeCoreUnavailable) return Future<void>.value();
    _normalizationRequested = enabled;
    return _enqueueAudioStateReconciliation(_normalizationAudioField);
  }

  @override
  Future<void> setAudioChannelLimit(AudioChannelLimit limit, {required int centerBoostDb, required bool normalize}) {
    if (_nativeCoreUnavailable) return Future<void>.value();
    _channelLimitRequested = limit;
    _downmixCenterBoostDb = centerBoostDb;
    _downmixNormalize = normalize;
    return _enqueueAudioStateReconciliation(_downmixAudioField);
  }

  @override
  Future<void> updateFrame() async {
    if (_nativeCoreUnavailable || !initialized) return;
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isLinux) {
      await invoke('updateFrame');
    }
  }

  @override
  Future<void> setVideoZoom(double scale) async {
    if (_nativeCoreUnavailable || audioOnly || !(Platform.isIOS || Platform.isMacOS) || !initialized) return;
    await invoke('setVideoZoom', {'scale': scale});
  }

  @override
  Future<bool> setVideoFrameRate(
    double fps,
    int durationMs, {
    int extraDelayMs = 0,
    int videoWidth = 0,
    int videoHeight = 0,
    bool matchResolution = false,
  }) async {
    if (_nativeCoreUnavailable || !Platform.isAndroid || !initialized) return false;
    final result = await invoke<bool>('setVideoFrameRate', {
      'fps': fps,
      'duration': durationMs,
      'extraDelayMs': extraDelayMs,
      'videoWidth': videoWidth,
      'videoHeight': videoHeight,
      'matchResolution': matchResolution,
    });
    return result ?? false;
  }

  @override
  Future<void> clearVideoFrameRate() async {
    if (_nativeCoreUnavailable || !Platform.isAndroid || !initialized) return;
    await invoke('clearVideoFrameRate');
  }

  @override
  Future<bool> requestAudioFocus() async {
    if (_nativeCoreUnavailable) return false;
    if (!Platform.isAndroid) return true;
    await _ensureInitialized();
    return await invoke<bool>('requestAudioFocus') ?? false;
  }

  @override
  Future<void> abandonAudioFocus() async {
    if (_nativeCoreUnavailable || !Platform.isAndroid || !initialized) return;
    await invoke('abandonAudioFocus');
  }

  @override
  Future<bool> isHdrOutputSupported() async {
    if (_nativeCoreUnavailable || audioOnly) return false;
    if (usesLinuxVideoPlane) return await invoke<bool>('isHDRSupported') ?? false;
    return Platform.isIOS || Platform.isMacOS || Platform.isWindows;
  }
}
