import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show listEquals, protected, visibleForTesting;
import 'package:flutter/services.dart';

import '../support/audio_channel_limit.dart';
import '../support/app_logger.dart';
import '../support/track_metadata.dart';
import '../font_loader.dart';
import '../models.dart';
import 'mpv_node_decoder.dart';
import 'audio_rendering_mode.dart';
import 'player.dart';
import 'player_state.dart';
import 'player_stream_controllers.dart';
import 'player_streams.dart';
import 'vesper_extras.dart';

abstract class PlayerBase with PlayerStreamControllersMixin, VesperExtrasMixin implements Player {
  PlayerState _state = const PlayerState();

  @override
  PlayerState get state => _state;

  @override
  Duration get currentPosition => Duration(milliseconds: _positionMs);

  @override
  bool get audioPassthroughActive => false;

  @override
  Future<void> setNext(Media? media) async {}

  late final PlayerStreams _streams;

  @override
  PlayerStreams get streams => _streams;

  StreamSubscription? _eventSubscription;
  StreamSubscription? _logSubscription;
  bool _disposed = false;
  late final Future<void>? _nativeOwnershipReady;
  final Completer<void> _nativeRelease = Completer<void>();
  final _throttleSw = Stopwatch()..start();
  int _lastEmitMs = 0;
  int _lastCacheStateMs = 0;
  int _positionMs = 0;

  int _playheadOperations = 0;

  int _acceptedOperation = 0;

  ({int token, Duration? position})? _deferredRelocation;

  int _lastPositionWriter = 0;

  static const int _backendReportedWriter = -1;

  _SeekGroup? _activeSeekGroup;

  @override
  Duration? get outgoingSourcePosition => _outgoingSourcePosition;
  Duration? _outgoingSourcePosition;

  int _lastReportedPositionMs = 0;

  int? _frozenOutgoingPositionMs;

  static const _landedProgressSlack = Duration(milliseconds: 250);

  @protected
  int beginPlayheadRelocation() => ++_playheadOperations;

  @protected
  void commitPlayheadRelocation(int token) {
    if (_disposed || token < _acceptedOperation) return;
    _takeOperationOwnership(token);
    if (_hasUnresolvedSeekNewerThan(token)) {
      _deferredRelocation = (token: token, position: null);
      return;
    }
    _activeSeekGroup = null;
  }

  Duration? _timelineDuration;
  int _timelineOffsetMs = 0;
  int _nextPropId = 0;
  final Map<int, String> _propIdToName = {};
  Map<String, List<SubtitleTrack>> _externalSubtitleMetadataByUri = const {};
  bool _primaryMediaLoadStarted = false;
  bool _primaryMediaReadyEmitted = false;

  bool _primaryFileLoaded = false;
  String? _lastErrorLogText;
  int? _activeSourceId;
  bool _activeSourceReadyEmitted = false;

  ({double? readerPts, int? totalBytes})? _lastDemuxerReaderSample;

  bool _deferringTrackList = false;

  @visibleForTesting
  static Duration debugNativeOwnershipDisposeTimeout = const Duration(seconds: 3);

  @visibleForTesting
  static Duration debugNativeOwnershipInvokeTimeout = const Duration(seconds: 8);

  static int _nativeInstanceCounter = 0;
  final int nativeInstanceId = ++_nativeInstanceCounter;

  static const _maximumDurationMilliseconds = 9223372036854775;

  static double? _finiteDouble(Object? value) {
    if (value is! num) return null;
    final result = value.toDouble();
    return result.isFinite ? result : null;
  }

  static int? _millisecondsFromSeconds(Object? value, {bool round = false}) {
    final seconds = _finiteDouble(value);
    if (seconds == null) return null;
    final milliseconds = seconds * Duration.millisecondsPerSecond;
    if (!milliseconds.isFinite ||
        milliseconds < -_maximumDurationMilliseconds ||
        milliseconds > _maximumDurationMilliseconds) {
      return null;
    }
    return round ? milliseconds.round() : milliseconds.toInt();
  }

  int? _timelineMsFromSourceSeconds(Object? value, {bool round = false}) {
    final sourceMs = _millisecondsFromSeconds(value, round: round);
    return sourceMs == null ? null : sourceMs + _timelineOffsetMs;
  }

  @protected
  Duration sourcePositionFor(Duration timelinePosition) {
    final source = timelinePosition - Duration(milliseconds: _timelineOffsetMs);
    return source.isNegative ? Duration.zero : source;
  }

  static int? _finiteInt(Object? value) {
    if (value is int) return value;
    final result = _finiteDouble(value);
    if (result == null || result < -9007199254740991 || result > 9007199254740991) return null;
    return result.toInt();
  }

  @protected
  bool initialized = false;

  @override
  bool get disposed => _disposed;

  MethodChannel get methodChannel;

  EventChannel get eventChannel;

  String get logPrefix;

  PlayerBase() {
    _nativeOwnershipReady = usesNativeChannels ? _eventChannelOwners[eventChannel.name]?._nativeRelease.future : null;
    _streams = createStreams();
    if (usesNativeChannels) _setupEventListener();
    _logSubscription = logController.stream.listen(_forwardToAppLogger);
  }

  @protected
  bool get usesNativeChannels => true;

  void _forwardToAppLogger(PlayerLog log) {
    final message = '[$logPrefix:${log.prefix}] ${log.text}'.trimRight();
    switch (log.level) {
      case PlayerLogLevel.fatal:
      case PlayerLogLevel.error:
        appLogger.e(message);
      case PlayerLogLevel.warn:
        appLogger.w(message);
      case PlayerLogLevel.info:
      case PlayerLogLevel.verbose:
        appLogger.i(message);
      case PlayerLogLevel.debug:
      case PlayerLogLevel.trace:
        appLogger.d(message);
    }
  }

  static final Map<String, PlayerBase> _eventChannelOwners = {};

  void _setupEventListener() {
    _eventChannelOwners[eventChannel.name] = this;
    _eventSubscription = eventChannel.receiveBroadcastStream().listen(
      _handleEvent,
      onError: (error) {
        if (_disposed) return;
        errorController.add(PlayerError(error.toString()));
      },
    );
  }

  static const List<(String, String)> corePropertyObservations = [
    ('time-pos', 'double'),
    ('duration', 'double'),
    ('seekable', 'flag'),
    ('pause', 'flag'),
    ('paused-for-cache', 'flag'),
    ('eof-reached', 'flag'),
    ('volume', 'double'),
    ('speed', 'double'),
    ('aid', 'string'),
    ('sid', 'string'),
  ];

  @protected
  Future<void> observeCoreProperties({required String trackListFormat}) async {
    for (final (name, format) in corePropertyObservations) {
      await observeProperty(name, format);
    }
    await observeProperty('track-list', trackListFormat);
    for (final (name, format) in VesperExtrasMixin.vyseObservations) {
      await observeProperty(name, format);
    }
  }

  @protected
  Future<void> observeProperty(String name, String format) async {
    final propId = _nextPropId++;
    _propIdToName[propId] = name;
    await invoke('observeProperty', {'name': name, 'format': format, 'id': propId});
  }

  void _handleEvent(dynamic event) {
    if (_disposed) return;
    if (event is List && event.length >= 2) {
      final propertyId = event.first;
      if (propertyId is! int) return;
      final name = _propIdToName[propertyId];
      if (name != null) {
        final sourceId = event.length >= 3 ? _finiteInt(event[2]) : null;
        handlePropertyChange(name, event[1], sourceId: sourceId);
      }
    } else if (event is Map) {
      final type = event['type'];
      final name = event['name'];
      if (type == 'event' && name is String) {
        final rawData = event['data'];
        handlePlayerEvent(name, rawData is Map ? rawData : null);
      }
    }
  }

  void handlePropertyChange(String name, dynamic value, {int? sourceId}) {
    if (_disposed) return;
    if (vyseHandleProperty(name, value)) return;
    switch (name) {
      case 'pause':
        final playing = value == false;
        _state = _state.copyWith(playing: playing);
        playingController.add(playing);
        break;

      case 'eof-reached':
        final completed = value == true;
        if (completed) {
          appLogger.i(
            '[$logPrefix] eof-reached at ${_state.position.inMilliseconds}ms/${_state.duration.inMilliseconds}ms',
          );
        }
        _state = _state.copyWith(completed: completed);
        completedController.add(completed);
        break;

      case 'paused-for-cache':
        final buffering = value == true;
        _state = _state.copyWith(buffering: buffering);
        bufferingController.add(buffering);
        break;

      case 'time-pos':
        if (sourceId != null && sourceId != _activeSourceId) break;
        final positionMs = _timelineMsFromSourceSeconds(value, round: true);
        if (positionMs != null) {
          final pos = Duration(milliseconds: positionMs);
          _positionMs = positionMs;
          _lastPositionWriter = _backendReportedWriter;
          _lastReportedPositionMs = positionMs;
          final nowMs = _throttleSw.elapsedMilliseconds;
          if (nowMs - _lastEmitMs >= 250) {
            _lastEmitMs = nowMs;
            _state = _state.copyWith(position: pos);
            positionController.add(pos);
          }
        }
        break;

      case 'duration':
        final durationMs = _millisecondsFromSeconds(value);
        if (durationMs != null) {
          final duration = _timelineDuration ?? Duration(milliseconds: durationMs);
          _state = _state.copyWith(duration: duration);
          durationController.add(duration);
        }
        break;

      case 'seekable':
        if (value is bool) {
          setSeekable(value);
        }
        break;

      case 'demuxer-cache-time':
        final bufferMs = _timelineMsFromSourceSeconds(value);
        if (bufferMs != null) {
          final nowMs = _throttleSw.elapsedMilliseconds;
          if (nowMs - _lastCacheStateMs < 250) break;
          _lastCacheStateMs = nowMs;
          final buffer = Duration(milliseconds: bufferMs);
          final rangeStart = _state.position;
          final previousRanges = _state.bufferRanges;
          final rangesChanged =
              previousRanges.length != 1 ||
              previousRanges.first.start != rangeStart ||
              previousRanges.first.end != buffer;
          final ranges = rangesChanged ? [BufferRange(start: rangeStart, end: buffer)] : previousRanges;
          _state = _state.copyWith(buffer: buffer, bufferRanges: ranges);
          bufferController.add(buffer);
          if (rangesChanged) {
            bufferRangesController.add(ranges);
          }
        }
        break;

      case 'demuxer-cache-state':
        _handleDemuxerCacheState(value, sourceId: sourceId);
        break;

      case 'volume':
        final volume = _finiteDouble(value);
        if (volume != null) {
          setVolumeState(volume);
        }
        break;

      case 'speed':
        final rate = _finiteDouble(value);
        if (rate != null) {
          setRateState(rate);
        }
        break;

      case 'track-list':
        if (_deferringTrackList) break;
        final trackList = MpvNodeDecoder.decodeList(value);
        if (trackList != null) {
          if (_primaryMediaLoadStarted && !_primaryMediaReadyEmitted && _hasPrimaryMediaTrack(trackList)) {
            _primaryMediaReadyEmitted = true;
            primaryMediaReadyController.add(null);
          }
          final result = parseTrackList(trackList);
          _state = _state.copyWith(tracks: result.tracks);
          tracksController.add(result.tracks);
          if (result.selectedAudioId != null) {
            updateSelectedAudioTrack(result.selectedAudioId);
          }
          if (result.selectedSubtitleId != null) {
            updateSelectedSubtitleTrack(result.selectedSubtitleId);
          }
          if (result.selectedSecondarySubtitleId != null) {
            updateSelectedSecondarySubtitleTrack(result.selectedSecondarySubtitleId);
          }
        }
        break;

      case 'aid':
        updateSelectedAudioTrack(value);
        break;

      case 'sid':
        updateSelectedSubtitleTrack(value);
        break;

      case 'secondary-sid':
        updateSelectedSecondarySubtitleTrack(value);
        break;

      case 'audio-device-list':
        final deviceList = MpvNodeDecoder.decodeList(value);
        if (deviceList != null) {
          final devices = <AudioDevice>[];
          for (final entry in deviceList) {
            if (entry is! Map) continue;
            final name = entry['name'];
            final description = entry['description'];
            if (name is! String) continue;
            devices.add(AudioDevice(name: name, description: description is String ? description : ''));
          }
          _state = _state.copyWith(audioDevices: devices);
          audioDevicesController.add(devices);
        }
        break;

      case 'audio-device':
        if (value is String && value.isNotEmpty) {
          final device = _state.audioDevices.firstWhereOrNull((d) => d.name == value) ?? AudioDevice(name: value);
          _state = _state.copyWith(audioDevice: device);
          audioDeviceController.add(device);
        }
        break;
    }
  }

  void _handleDemuxerCacheState(dynamic value, {int? sourceId}) {
    if (value is String && value.isNotEmpty) {
      final nowMs = _throttleSw.elapsedMilliseconds;
      if (nowMs - _lastCacheStateMs < 250) return;
      _lastCacheStateMs = nowMs;
    }
    final cacheState = MpvNodeDecoder.decodeMap(value);
    if (cacheState == null) return;
    if (sourceId == null || sourceId == _activeSourceId) _detectDemuxerProgress(cacheState);

    final cacheEndMs = _timelineMsFromSourceSeconds(cacheState['cache-end']);
    final buffer = cacheEndMs == null ? _state.buffer : Duration(milliseconds: cacheEndMs);

    List<BufferRange>? parsedRanges;
    final seekableRanges = cacheState['seekable-ranges'];
    if (seekableRanges is List) {
      parsedRanges = <BufferRange>[];
      for (final range in seekableRanges) {
        if (range is! Map) continue;
        final startMs = _timelineMsFromSourceSeconds(range['start']);
        final endMs = _timelineMsFromSourceSeconds(range['end']);
        if (startMs != null && endMs != null) {
          parsedRanges.add(
            BufferRange(
              start: Duration(milliseconds: startMs),
              end: Duration(milliseconds: endMs),
            ),
          );
        }
      }
    }

    var ranges = _state.bufferRanges;
    var rangesChanged = false;
    if (parsedRanges != null && !listEquals(ranges, parsedRanges)) {
      ranges = parsedRanges;
      rangesChanged = true;
    }
    if (cacheEndMs == null && !rangesChanged) return;

    _state = _state.copyWith(buffer: buffer, bufferRanges: ranges);
    if (cacheEndMs != null) {
      bufferController.add(buffer);
    }
    if (rangesChanged) {
      bufferRangesController.add(ranges);
    }
  }

  void _detectDemuxerProgress(Map<Object?, Object?> cacheState) {
    final sample = (
      readerPts: _finiteDouble(cacheState['reader-pts']),
      totalBytes: _finiteInt(cacheState['total-bytes']),
    );
    final previous = _lastDemuxerReaderSample;
    _lastDemuxerReaderSample = sample;
    if (previous == null) return;
    final decoded = sample.readerPts != previous.readerPts;
    final fed = cacheState['underrun'] == true && sample.totalBytes != previous.totalBytes;
    if (decoded || fed) demuxerProgressController.add(null);
  }

  void handlePlayerEvent(String name, Map? data) {
    if (_disposed) return;
    final sourceId = _finiteInt(data?['sourceId']);
    switch (name) {
      case 'start-file':
        _deferringTrackList = false;
        _activeSourceId = sourceId;
        _activeSourceReadyEmitted = false;
        _primaryMediaLoadStarted = true;
        _primaryMediaReadyEmitted = false;
        _primaryFileLoaded = false;
        _lastDemuxerReaderSample = null;
        _lastErrorLogText = null;
        _state = _state.copyWith(hasRenderedFrame: false);
        fileStartedController.add(null);
        if (sourceId != null) {
          sourceStartedController.add(PlayerSourceStarted(sourceId));
        }
        break;

      case 'end-file':
        if (sourceId != null && _activeSourceId != null && sourceId != _activeSourceId) break;
        final loadAbandoned = _primaryMediaLoadStarted && !_primaryFileLoaded;
        _primaryMediaLoadStarted = false;
        setSeekable(false);
        final rawReason = data?['reason'];
        final reason = switch (rawReason) {
          0 => 'eof',
          2 => 'stop',
          3 => 'quit',
          4 => 'error',
          5 => 'redirect',
          final String s => s,
          _ => null,
        };
        final rawCause = data?['cause'];
        appLogger.i(
          '[$logPrefix] end-file reason=${reason ?? rawReason} source=$sourceId'
          '${rawCause is String ? ' cause=$rawCause' : ''}',
        );
        if (reason == 'eof') {
          _state = _state.copyWith(completed: true);
          completedController.add(true);
        } else if (reason == 'error') {
          fileLoadFailedController.add(null);
          final rawMessage = data?['message'];
          final rawError = data?['error'];
          errorController.add(
            PlayerError(
              rawMessage is String && rawMessage.isNotEmpty
                  ? rawMessage
                  : (rawError is int ? _mpvErrorDescription(rawError) : null) ?? 'Playback error',
              cause: rawCause is String ? rawCause : null,
            ),
          );
          if (sourceId != null) {
            sourceFailedController.add(PlayerSourceFailed(sourceId));
          }
        } else if (reason == 'stop' && loadAbandoned) {
          appLogger.w(
            '[$logPrefix] load stopped before file-loaded source=$sourceId'
            '${_lastErrorLogText == null ? '' : ' lastError=$_lastErrorLogText'}',
          );
        }
        _activeSourceId = null;
        _activeSourceReadyEmitted = false;
        break;

      case 'file-loaded':
        if (sourceId != null && sourceId != _activeSourceId) break;
        _primaryFileLoaded = true;
        _state = _state.copyWith(completed: false, hasRenderedFrame: false);
        completedController.add(false);
        fileLoadedController.add(null);
        break;

      case 'playback-restart':
        if (sourceId != null && sourceId != _activeSourceId) break;
        _state = _state.copyWith(hasRenderedFrame: true);
        playbackRestartController.add(null);
        if (sourceId != null && !_activeSourceReadyEmitted) {
          final positionMs = _timelineMsFromSourceSeconds(data?['positionSeconds'], round: true);
          if (positionMs != null) {
            _positionMs = positionMs;
            _lastPositionWriter = _backendReportedWriter;
            _lastReportedPositionMs = positionMs;
            _lastEmitMs = _throttleSw.elapsedMilliseconds;
            final position = Duration(milliseconds: positionMs);
            _state = _state.copyWith(position: position);
            positionController.add(position);
            _activeSourceReadyEmitted = true;
            sourceReadyController.add(PlayerSourceReady(sourceId: sourceId, position: position));
          }
        }
        break;

      case 'hdr-output-changed':
        hdrOutputChangedController.add(null);
        break;

      case 'log-message':
        final rawPrefix = data?['prefix'];
        final rawLevel = data?['level'];
        final rawText = data?['text'];
        final prefix = rawPrefix is String ? rawPrefix : '';
        final level = parseLogLevel(rawLevel is String ? rawLevel : 'info');
        final text = rawText is String ? rawText : '';
        if (level == PlayerLogLevel.error || level == PlayerLogLevel.fatal) {
          final trimmed = text.trim();
          if (trimmed.isNotEmpty) _lastErrorLogText = trimmed;
        }
        logController.add(PlayerLog(level: level, prefix: prefix, text: text));
        break;
    }
  }

  static String? _mpvErrorDescription(int code) => switch (code) {
    -13 => 'loading failed',
    -14 => 'audio output initialization failed',
    -15 => 'video output initialization failed',
    -16 => 'no audio or video data played',
    -17 => 'unrecognized file format',
    -18 => 'not supported',
    -19 => 'operation not implemented',
    -20 => 'something happened',
    _ => null,
  };

  bool _hasPrimaryMediaTrack(List trackList) {
    for (final track in trackList) {
      if (track is! Map || track['external'] == true) continue;
      final type = track['type'];
      if (type == 'audio') return true;
      if (type == 'video' && track['albumart'] != true) return true;
    }
    return false;
  }

  PlayerLogLevel parseLogLevel(String level) {
    return switch (level) {
      'fatal' => PlayerLogLevel.fatal,
      'error' => PlayerLogLevel.error,
      'warn' => PlayerLogLevel.warn,
      'info' => PlayerLogLevel.info,
      'v' || 'verbose' => PlayerLogLevel.verbose,
      'debug' => PlayerLogLevel.debug,
      'trace' => PlayerLogLevel.trace,
      _ => PlayerLogLevel.info,
    };
  }

  ({Tracks tracks, String? selectedAudioId, String? selectedSubtitleId, String? selectedSecondarySubtitleId})
  parseTrackList(List trackList) {
    final audioTracks = <AudioTrack>[];
    final subtitleTracks = <SubtitleTrack>[];
    String? selectedAudioId;
    String? selectedSubtitleId;
    String? selectedSecondarySubtitleId;
    final containerMetadataIndexes = <String, int>{};

    for (final track in trackList) {
      if (track is! Map) continue;

      final rawType = track['type'];
      if (rawType is! String) continue;
      final type = rawType;
      final rawId = track['id'];
      final id = rawId is String || rawId is num ? rawId.toString() : '';
      final selected = track['selected'] == true;

      if (type == 'audio') {
        final rawExternalFilename = track['external-filename'];
        final externalFilename = rawExternalFilename is String ? rawExternalFilename : null;
        final externalMetadata = externalFilename == null ? null : _externalSubtitleMetadataByUri[externalFilename];
        if (externalMetadata?.any((metadata) => metadata.isContainer) == true) continue;

        if (selected) selectedAudioId = id;
        audioTracks.add(
          AudioTrack(
            id: id,
            title: cleanTrackMetadataValue(track['title'] is String ? track['title'] as String : null),
            language: cleanTrackMetadataValue(track['lang'] is String ? track['lang'] as String : null),
            codec: track['codec'] is String ? track['codec'] as String : null,
            codecProfile: track['codec-profile'] is String ? track['codec-profile'] as String : null,
            channels: _finiteInt(track['demux-channel-count']),
            sampleRate: _finiteInt(track['demux-samplerate']),
            isDefault: track['default'] == true,
          ),
        );
      } else if (type == 'sub') {
        if (selected) {
          final mainSelection = _finiteInt(track['main-selection']);
          if (mainSelection == null || mainSelection == 0) {
            selectedSubtitleId = id;
          } else if (mainSelection == 1) {
            selectedSecondarySubtitleId = id;
          }
        }
        final rawCodec = track['codec'];
        final codec = rawCodec is String ? rawCodec : null;
        final rawTitle = track['title'];
        final rawLanguage = track['lang'];
        final rawExternalFilename = track['external-filename'];
        final externalFilename = rawExternalFilename is String ? rawExternalFilename : null;
        final externalMetadata = externalFilename == null ? null : _externalSubtitleMetadataByUri[externalFilename];
        final isContainer =
            track['container'] == true || externalMetadata?.any((metadata) => metadata.isContainer) == true;
        SubtitleTrack? matchedMetadata;
        if (externalMetadata != null && externalMetadata.isNotEmpty) {
          if (isContainer && externalFilename != null) {
            final metadataIndex = containerMetadataIndexes[externalFilename] ?? 0;
            containerMetadataIndexes[externalFilename] = metadataIndex + 1;
            if (metadataIndex < externalMetadata.length && externalMetadata[metadataIndex].isContainer) {
              matchedMetadata = externalMetadata[metadataIndex];
            }
          } else {
            matchedMetadata = externalMetadata.first;
          }
        }
        subtitleTracks.add(
          SubtitleTrack(
            id: id,
            title: isContainer
                ? matchedMetadata?.title
                : matchedMetadata?.title ?? cleanSubtitleTitle(rawTitle is String ? rawTitle : null, codec: codec),
            language: isContainer
                ? matchedMetadata?.language
                : matchedMetadata?.language ?? cleanTrackMetadataValue(rawLanguage is String ? rawLanguage : null),
            codec: matchedMetadata?.codec ?? codec,
            isDefault: matchedMetadata?.isDefault ?? (track['default'] == true),
            isForced: matchedMetadata?.isForced ?? (track['forced'] == true),
            isExternal: track['external'] == true,
            isContainer: isContainer,
            uri: externalFilename,
          ),
        );
      }
    }

    return (
      tracks: Tracks(audio: audioTracks, subtitle: subtitleTracks),
      selectedAudioId: selectedAudioId,
      selectedSubtitleId: selectedSubtitleId,
      selectedSecondarySubtitleId: selectedSecondarySubtitleId,
    );
  }

  void updateSelectedAudioTrack(dynamic trackId) {
    final id = trackId?.toString();
    final selectedTrack = (id == null || id == 'no')
        ? null
        : _state.tracks.audio.firstWhereOrNull((track) => track.id == id);
    if (id != null && id != 'no' && selectedTrack == null) return;

    _state = _state.copyWith(track: _state.track.copyWith(audio: selectedTrack));
    trackController.add(_state.track);
  }

  void updateSelectedSubtitleTrack(dynamic trackId) {
    final id = trackId?.toString();
    final selectedTrack = (id == null || id == 'no')
        ? SubtitleTrack.off
        : _state.tracks.subtitle.firstWhereOrNull((track) => track.id == id);

    if (selectedTrack == null) return;
    _state = _state.copyWith(track: _state.track.copyWith(subtitle: selectedTrack));
    trackController.add(_state.track);
  }

  void updateSelectedSecondarySubtitleTrack(dynamic trackId) {
    final id = trackId?.toString();
    SubtitleTrack? selectedTrack;

    if (id == null || id == 'no') {
      selectedTrack = null;
    } else {
      selectedTrack = _state.tracks.subtitle.firstWhereOrNull((t) => t.id == id);
    }

    _state = _state.copyWith(track: _state.track.copyWith(secondarySubtitle: selectedTrack));
    trackController.add(_state.track);
  }

  @protected
  void clearTracks() {
    const empty = Tracks();
    _state = _state.copyWith(tracks: empty, track: const TrackSelection());
    tracksController.add(empty);
  }

  @protected
  void deferTrackListUntilLoadStarts() {
    _deferringTrackList = true;
  }

  @protected
  void resumeTrackListAdoption() {
    _deferringTrackList = false;
  }

  @protected
  void setExternalSubtitleMetadata(List<SubtitleTrack>? externalSubtitles) {
    final metadataByUri = <String, List<SubtitleTrack>>{};
    for (final subtitle in externalSubtitles ?? const <SubtitleTrack>[]) {
      final uri = subtitle.uri;
      if (uri != null && uri.isNotEmpty) {
        (metadataByUri[uri] ??= <SubtitleTrack>[]).add(subtitle);
      }
    }
    _externalSubtitleMetadataByUri = metadataByUri;
  }

  @protected
  Map<String, List<SubtitleTrack>> snapshotExternalSubtitleMetadata() =>
      Map<String, List<SubtitleTrack>>.of(_externalSubtitleMetadataByUri);

  @protected
  void restoreExternalSubtitleMetadata(Map<String, List<SubtitleTrack>> snapshot) {
    _externalSubtitleMetadataByUri = Map<String, List<SubtitleTrack>>.of(snapshot);
  }

  @protected
  void setVolumeState(double volume) {
    if (_state.volume == volume) return;
    _state = _state.copyWith(volume: volume);
    volumeController.add(volume);
  }

  @protected
  void setRateState(double rate) {
    if (_state.rate == rate) return;
    _state = _state.copyWith(rate: rate);
    rateController.add(rate);
  }

  @protected
  void setSeekable(bool seekable) {
    if (_state.seekable == seekable) return;
    _state = _state.copyWith(seekable: seekable);
    seekableController.add(seekable);
  }

  @protected
  void configureTimeline({Duration? duration, Duration offset = Duration.zero}) {
    _timelineDuration = duration;
    _timelineOffsetMs = offset.inMilliseconds;
  }

  @protected
  void announcePlayheadJump(Duration? target) {
    if (_disposed) return;
    playheadJumpController.add(target);
  }

  @protected
  void publishPlayheadRelocation(Duration position, {int? token}) {
    if (_disposed) return;
    if (token != null && token < _acceptedOperation) return;
    if (token != null && _hasUnresolvedSeekNewerThan(token)) {
      _deferredRelocation = (token: token, position: position);
      return;
    }
    final writer = token ?? ++_playheadOperations;
    _takeOperationOwnership(writer);
    _lastPositionWriter = writer;
    _activeSeekGroup = null;
    _setPlaybackPosition(position);
    announcePlayheadJump(position);
  }

  Duration _progressedFrom(Duration target, Stopwatch? since) {
    if (_lastPositionWriter != _backendReportedWriter) return target;
    final observed = Duration(milliseconds: _positionMs);
    final drift = observed - target;
    if (drift.isNegative) return target;
    final rate = _state.rate.isFinite && _state.rate > 0 ? _state.rate : 1.0;
    final elapsed = since?.elapsedMicroseconds ?? 0;
    final covered = _state.playing
        ? Duration(microseconds: ((elapsed + _landedProgressSlack.inMicroseconds) * rate).round())
        : Duration.zero;
    return drift <= covered ? observed : target;
  }

  void _takeOperationOwnership(int operation) {
    _acceptedOperation = operation;
    if ((_deferredRelocation?.token ?? operation) < operation) _deferredRelocation = null;
  }

  bool _resolveDeferredRelocation(_SeekGroup group) {
    final deferred = _deferredRelocation;
    _deferredRelocation = null;
    if (deferred == null || _disposed || deferred.token <= group.landedRequest) return false;
    _takeOperationOwnership(deferred.token);
    final position = deferred.position;
    if (position != null) {
      _setPlaybackPosition(position);
      announcePlayheadJump(position);
      return true;
    }
    _repairRejectedWrite(group);
    announcePlayheadJump(null);
    return true;
  }

  @protected
  void freezeOutgoingSourcePosition() {
    if (_disposed) return;
    _frozenOutgoingPositionMs = _lastReportedPositionMs;
  }

  @protected
  void discardFrozenOutgoingPosition() => _frozenOutgoingPositionMs = null;

  @protected
  void takeSourceOwnership() {
    if (_disposed) return;
    _outgoingSourcePosition = Duration(milliseconds: _frozenOutgoingPositionMs ?? _lastReportedPositionMs);
    _frozenOutgoingPositionMs = null;
    _lastReportedPositionMs = 0;
    _takeOperationOwnership(++_playheadOperations);
    _activeSeekGroup = null;
    _lastPositionWriter = _playheadOperations;
    _setPlaybackPosition(Duration.zero);
    announcePlayheadJump(Duration.zero);
  }

  void _repairRejectedWrite(_SeekGroup group) {
    if (_disposed) return;
    if (_activeSeekGroup != null && !identical(_activeSeekGroup, group)) return;

    if (_lastPositionWriter == _backendReportedWriter) {
      final ticked = Duration(milliseconds: _positionMs);
      if (_state.position != ticked) _setPlaybackPosition(ticked);
      return;
    }

    if (group.landedRequest == group.newestRequest) return;
    if (_lastPositionWriter != group.newestRequest) return;
    _setPlaybackPosition(group.landedTarget ?? group.anchor);
  }

  bool _hasUnresolvedSeekNewerThan(int token) {
    final group = _activeSeekGroup;
    return group != null && group.unsettled.any((request) => request > token);
  }

  @protected
  Duration? get configuredTimelineDuration => _timelineDuration;

  @override
  Duration get timelineOffset => Duration(milliseconds: _timelineOffsetMs);

  @protected
  void resetPlaybackProgress(Duration position) {
    _positionMs = position.inMilliseconds;
    _lastReportedPositionMs = position.inMilliseconds;
    _state = _state.copyWith(
      completed: false,
      position: position,
      duration: _timelineDuration ?? Duration.zero,
      buffer: Duration.zero,
      bufferRanges: const [],
      hasRenderedFrame: false,
    );
    _takeOperationOwnership(++_playheadOperations);
    _lastPositionWriter = _playheadOperations;
    _activeSeekGroup = null;
    completedController.add(false);
    positionController.add(position);
    announcePlayheadJump(position);
    durationController.add(_timelineDuration ?? Duration.zero);
    bufferController.add(Duration.zero);
    bufferRangesController.add(const []);
  }

  @protected
  void restoreTracks(PlayerState snapshot) {
    _state = _state.copyWith(tracks: snapshot.tracks, track: snapshot.track);
    tracksController.add(snapshot.tracks);
    trackController.add(snapshot.track);
  }

  @protected
  void restorePlaybackProgress(PlayerState snapshot, {Duration? position}) {
    final restoredPosition = position ?? snapshot.position;
    _positionMs = restoredPosition.inMilliseconds;
    _state = _state.copyWith(
      completed: snapshot.completed,
      position: restoredPosition,
      duration: snapshot.duration,
      buffer: snapshot.buffer,
      bufferRanges: snapshot.bufferRanges,
      hasRenderedFrame: snapshot.hasRenderedFrame,
    );
    _takeOperationOwnership(++_playheadOperations);
    _lastPositionWriter = _playheadOperations;
    _activeSeekGroup = null;
    completedController.add(snapshot.completed);
    positionController.add(restoredPosition);
    announcePlayheadJump(restoredPosition);
    durationController.add(snapshot.duration);
    bufferController.add(snapshot.buffer);
    bufferRangesController.add(snapshot.bufferRanges);
  }

  @protected
  Future<T?> invoke<T>(String method, [dynamic args]) async {
    if (_disposed) return null;
    if (_nativeOwnershipReady case final ready?) {
      try {
        await ready.timeout(debugNativeOwnershipInvokeTimeout);
      } on TimeoutException {
        return null;
      }
    }
    if (_disposed) return null;
    return methodChannel.invokeMethod<T>(method, args);
  }

  @override
  Future<void> playOrPause() async {
    if (_disposed) return;
    if (_state.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> awaitDisplayModeSwitch({int extraDelayMs = 0}) async {}

  @override
  VideoDecoderHold? holdVideoDecoderAtPreload() => null;

  @override
  Future<bool> setVisible(bool visible, {bool restoreOnWindowVisible = false}) async {
    if (_disposed) return false;
    try {
      await invoke('setVisible', {'visible': visible, 'restoreOnWindowVisible': restoreOnWindowVisible});
      return true;
    } catch (e) {
      errorController.add(PlayerError('Failed to set visibility: $e'));
      return false;
    }
  }

  @override
  // ignore: no-empty-block
  Future<void> updateFrame() async {}

  @override
  Future<bool> isHdrOutputSupported() async => false;

  @override
  Future<bool> setVideoFrameRate(
    double fps,
    int durationMs, {
    int extraDelayMs = 0,
    int videoWidth = 0,
    int videoHeight = 0,
    bool matchResolution = false,
  }) async => false;

  @override
  // ignore: no-empty-block
  Future<void> clearVideoFrameRate() async {}

  @override
  // ignore: no-empty-block
  Future<void> setSubtitleStyle({
    required double fontSize,
    required String textColor,
    required double borderSize,
    required String borderColor,
    required String bgColor,
    required int bgOpacity,
    int subtitlePosition = 100,
    bool bold = false,
    bool italic = false,
    bool anchorToScreen = false,
  }) async {}

  @override
  // ignore: no-empty-block
  Future<void> setBoxFitMode(int mode) async {}

  @override
  // ignore: no-empty-block
  Future<void> setAllowMpvFallback(bool allow) async {}

  @override
  // ignore: no-empty-block
  Future<void> setVideoZoom(double scale) async {}

  @override
  Future<Map<String, dynamic>> getStats() async => const {};

  @override
  Future<String> runtimePlayerType() async => playerType;

  @override
  bool get mpvCore => true;

  @override
  double get maxVolume => mpvCore ? 130 : 100;

  @override
  ({String kind, String reason})? get handOver => null;

  @override
  Map<String, Object?>? get handOverFacts => null;

  @override
  Future<bool> addSubtitleFile(String uri, {String? title, String? language}) async => false;

  @override
  Future<bool> requestAudioFocus() async {
    return true;
  }

  @override
  // ignore: no-empty-block
  Future<void> abandonAudioFocus() async {}

  @override
  // ignore: no-empty-block
  Future<void> setAudioDevice(AudioDevice device) async {}

  @override
  bool get supportsSecondarySubtitles => true;

  @override
  bool get detectsFpsAfterRender => false;

  @override
  bool get needsDecoderRefreshAfterDisplaySwitch => false;

  @override
  bool get providesNativeStats => false;

  @override
  // ignore: no-empty-block
  Future<void> selectSecondarySubtitleTrack(SubtitleTrack track) async {}

  @override
  // ignore: no-empty-block
  Future<void> setAudioPassthrough(bool enabled) async {}

  @override
  Future<AudioRenderingMode?> getAudioRenderingMode() async => null;

  static const String _loudnormFilter = 'loudnorm=I=-14:TP=-3:LRA=4,format=srate=48000:format=floatp';

  static const String _androidNormalizationFilter =
      'acompressor=threshold=-34dB:ratio=4:knee=6dB:attack=30:release=300:makeup=15dB:link=maximum,'
      'alimiter=limit=-3dB:attack=1:release=60:level=false';

  @override
  Future<void> setAudioNormalization(bool enabled) async {
    final filter = Platform.isAndroid ? _androidNormalizationFilter : _loudnormFilter;
    await setProperty('af', enabled ? filter : '');
  }

  static String _audioChannelsFor(AudioChannelLimit limit) => switch (limit) {
    AudioChannelLimit.original => 'auto-safe',
    AudioChannelLimit.surround51 => 'stereo,5.1',
    AudioChannelLimit.stereo => 'stereo',
  };

  @override
  Future<void> setAudioChannelLimit(
    AudioChannelLimit limit, {
    required int centerBoostDb,
    required bool normalize,
  }) async {
    if (limit == AudioChannelLimit.original) {
      await setProperty('audio-channels', 'auto-safe');
      await setProperty('audio-swresample-o', '');
      await setProperty('audio-normalize-downmix', 'no');
      return;
    }
    final centerMixLevel = limit == AudioChannelLimit.stereo
        ? 'center_mix_level=${math.pow(10, (-3 + centerBoostDb.clamp(0, 12)) / 20).toStringAsFixed(4)}'
        : '';
    await setProperty('audio-swresample-o', centerMixLevel);
    await setProperty('audio-normalize-downmix', normalize ? 'yes' : 'no');
    await setProperty('audio-channels', 'auto-safe');
    await setProperty('audio-channels', _audioChannelsFor(limit));
  }

  @override
  // ignore: no-empty-block
  Future<void> setLogLevel(String level) async {}

  @override
  Future<void> configureSubtitleFonts() async {
    try {
      final fontDir = await SubtitleFontLoader.loadSubtitleFont();
      if (fontDir != null) {
        await setProperty('sub-fonts-dir', fontDir);
        await setProperty('sub-font', SubtitleFontLoader.fontName);
      }
    } catch (e) {
      logController.add(
        PlayerLog(prefix: 'fonts', level: PlayerLogLevel.warn, text: 'Failed to configure subtitle fonts: $e'),
      );
    }
  }

  void _setPlaybackPosition(Duration position) {
    _positionMs = position.inMilliseconds;
    _state = _state.copyWith(position: position);
    positionController.add(position);
  }

  @protected
  Future<void> runSeek(Duration position, Future<void> Function() seekFn) async {
    if (_disposed) return;

    final request = ++_playheadOperations;
    final elapsedInFlight = Stopwatch()..start();
    final group = _activeSeekGroup ??= _SeekGroup(Duration(milliseconds: _positionMs));
    group.unsettled.add(request);
    group.newestRequest = request;
    _lastPositionWriter = request;
    _setPlaybackPosition(position);
    announcePlayheadJump(position);

    void settle({required bool landed}) {
      if (landed && request != group.newestRequest) {
        if (request > group.landedRequest) {
          group.landedRequest = request;
          group.landedTarget = position;
          group.landedSince = elapsedInFlight;
        }
        if (request > _acceptedOperation) _takeOperationOwnership(request);
      } else if (landed) {
        final authoritative = _progressedFrom(position, elapsedInFlight);

        if (request > group.landedRequest) {
          group.landedRequest = request;
          group.landedTarget = authoritative;
          group.landedSince = elapsedInFlight;
        }
        if (request > _acceptedOperation) {
          _takeOperationOwnership(request);
          if (_positionMs != authoritative.inMilliseconds || _state.position != authoritative) {
            _setPlaybackPosition(authoritative);
          }
        }
      }
      group.unsettled.remove(request);
      if (group.unsettled.isNotEmpty) return;
      if (!identical(_activeSeekGroup, group)) {
        _repairRejectedWrite(group);
        return;
      }
      _activeSeekGroup = null;
      if (_disposed) return;

      if (_resolveDeferredRelocation(group)) return;

      final anchor = group.anchor;
      final landedTarget = group.landedTarget;
      final newestRequestFailed = group.landedRequest != group.newestRequest;

      if (landedTarget != null) {
        if (newestRequestFailed) {
          final settled = _progressedFrom(landedTarget, group.landedSince);
          _setPlaybackPosition(settled);
          announcePlayheadJump(settled);
        }
        return;
      }

      if (_lastPositionWriter == _backendReportedWriter) {
        final ticked = Duration(milliseconds: _positionMs);
        _setPlaybackPosition(ticked);
        announcePlayheadJump(ticked);
        return;
      }
      _setPlaybackPosition(anchor);
      announcePlayheadJump(anchor);
    }

    try {
      await seekFn();
      settle(landed: true);
    } on PlatformException catch (e) {
      settle(landed: false);
      if (e.code == 'COMMAND_FAILED' || e.code == 'NOT_INITIALIZED') {
        appLogger.w('Seek failed (${e.code}), player not ready');
        return;
      }
      rethrow;
    } catch (_) {
      settle(landed: false);
      rethrow;
    }
  }

  void debugSimulateServerHttpError(int status) {
    if (_disposed) return;
    logController.add(
      PlayerLog(level: PlayerLogLevel.warn, prefix: 'ffmpeg', text: 'https: HTTP error $status Simulated'),
    );
    final cause = switch (status) {
      500 => PlayerError.serverHttp500,
      404 => PlayerError.serverHttp404,
      503 => PlayerError.serverHttp503,
      _ => null,
    };
    errorController.add(PlayerError('HTTP $status', cause: cause));
  }

  @protected
  bool get nativeDisposeIsStaleGuarded => false;

  Future<bool> _waitForNativeOwnershipForDispose() async {
    final ready = _nativeOwnershipReady;
    if (ready == null) return true;
    try {
      await ready.timeout(debugNativeOwnershipDisposeTimeout);
      return true;
    } on TimeoutException catch (error, stackTrace) {
      if (nativeDisposeIsStaleGuarded) {
        appLogger.w(
          'Timed out waiting for the previous player to release the native channel; '
          'force-disposing with a stale-guarded token',
          error: error,
          stackTrace: stackTrace,
        );
        return true;
      }
      appLogger.w(
        'Timed out waiting for the previous player to release the native channel; skipping native dispose',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_nativeRelease.isCompleted) _nativeRelease.complete(ready);
      return false;
    }
  }

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) async {
    if (_disposed) return;
    _disposed = true;

    if (!usesNativeChannels) {
      await _logSubscription?.cancel();
      if (!_nativeRelease.isCompleted) _nativeRelease.complete();
      await closeStreamControllers();
      await closeVyseExtras();
      return;
    }

    final channelName = eventChannel.name;
    if (identical(_eventChannelOwners[channelName], this)) {
      try {
        await _eventSubscription?.cancel();
      } on PlatformException catch (e, st) {
        appLogger.d('Player event stream already detached during dispose', error: e, stackTrace: st);
      } on MissingPluginException catch (e, st) {
        appLogger.d('Player event stream plugin missing during dispose', error: e, stackTrace: st);
      }
    } else {
      appLogger.d('Player event stream handed off to a newer instance, skipping cancel');
    }
    _eventSubscription = null;
    await _logSubscription?.cancel();
    final sendNativeDispose = await _waitForNativeOwnershipForDispose();
    try {
      if (sendNativeDispose) {
        await methodChannel.invokeMethod('dispose', {
          'preserveDisplayMode': preserveDisplayMode,
          'instanceId': nativeInstanceId,
        });
      }
    } on PlatformException catch (e, st) {
      appLogger.w('Player native dispose failed during teardown', error: e, stackTrace: st);
    } on MissingPluginException catch (e, st) {
      appLogger.w('Player native dispose plugin missing during teardown', error: e, stackTrace: st);
    } finally {
      if (sendNativeDispose && !_nativeRelease.isCompleted) _nativeRelease.complete();
    }

    if (_nativeRelease.isCompleted) {
      unawaited(
        _nativeRelease.future.whenComplete(() {
          if (identical(_eventChannelOwners[channelName], this)) {
            _eventChannelOwners.remove(channelName);
          }
        }),
      );
    }
    await closeStreamControllers();
    await closeVyseExtras();
  }
}

class _SeekGroup {
  _SeekGroup(this.anchor);

  final Duration anchor;

  final Set<int> unsettled = <int>{};
  int newestRequest = 0;
  int landedRequest = 0;
  Duration? landedTarget;

  Stopwatch? landedSince;
}
