
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:video_player_avplay/video_player.dart' as avplay show AudioTrack, TextTrack, VideoTrack;
import 'package:video_player_avplay/video_player_platform_interface.dart' as avplay;

import '../../models.dart';
import '../../../core/platform/tizen_tv.dart';
import '../../../core/platform/tv_converter.dart';
import '../../../core/platform/tv_memory.dart';
import '../../../data/app_settings.dart';
import '../../../data/subtitles/subtitles.dart' show exactLanguage;
import '../../support/app_logger.dart';
import '../../support/header_relay.dart';
import '../../support/subtitle_cues.dart';
import '../player_base.dart';
import '../video_rect_support.dart';
import '../vesper_extras.dart';
import 'tizen_film_plan.dart';

class PlayerTizen extends PlayerBase with VideoRectSupport {
  PlayerTizen() : this._(slot: 0, audioOnly: false);

  PlayerTizen.audio({bool secondary = false}) : this._(slot: secondary ? 2 : 1, audioOnly: true);

  PlayerTizen._({required this.slot, required this.audioOnly})
    : methodChannel = MethodChannel('vyse/tizen_media/$slot'),
      eventChannel = EventChannel('vyse/tizen_media/$slot/events') {
    if (!audioOnly) TvMemory.filmOpened();
  }

  final int slot;
  final bool audioOnly;

  @override
  final MethodChannel methodChannel;

  @override
  final EventChannel eventChannel;

  @visibleForTesting
  static avplay.VideoPlayerPlatform? debugTv;

  static avplay.VideoPlayerPlatform get _tv => debugTv ?? avplay.VideoPlayerPlatform.instance;

  static Future<void>? _tvReady;

  @visibleForTesting
  static void debugForgetTv() => _tvReady = null;

  @override
  bool get usesNativeChannels => false;

  @override
  Future<T?> invoke<T>(String method, [dynamic args]) async => null;

  @override
  String get logPrefix => 'Tizen';

  @override
  String get playerType => 'tizen';

  @override
  bool get mpvCore => false;

  @override
  bool get supportsSecondarySubtitles => false;

  @override
  bool get providesNativeStats => true;


  int? _id;
  StreamSubscription<avplay.VideoEvent>? _events;
  int _sources = 0;
  bool _loaded = false;
  bool _wantPlay = true;
  bool _started = false;
  bool _ended = false;
  bool _suspended = false;
  int _faultReopens = 0;
  bool _reopening = false;

  static const readyWait = Duration(seconds: 20);

  Duration get _readyWaitNow {
    if (_conv != null) return Duration(seconds: _basicNow ? 75 : 60);
    if (_basicNow) return const Duration(seconds: 60);
    final host = Uri.tryParse(_media?.uri ?? '')?.host ?? '';
    return host == '127.0.0.1' || host == 'localhost' ? const Duration(seconds: 45) : readyWait;
  }
  static const _basicKey = 'device.tv.basicPlayer';
  static const _rescuesKey = 'device.tv.basicRescues';
  static bool? _basicFirst;
  static int _rescues = 0;
  bool _basicNow = false;
  bool _triedBasic = false;
  Timer? _readyTimer;

  static Future<void>? _loadingPlayers;
  static Future<void> _loadPlayers() => _loadingPlayers ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _basicFirst ??= prefs.getBool(_basicKey) ?? false;
      _rescues = prefs.getInt(_rescuesKey) ?? _rescues;
    } catch (_) {}
  }();

  bool get onBasicPlayer => _basicNow;

  @visibleForTesting
  static void debugResetPlayers({bool? basicFirst}) {
    _basicFirst = basicFirst;
    _rescues = 0;
    _loadingPlayers = basicFirst == null ? null : Future.value();
  }
  _Converted? _conv;
  bool _convRefused = false;
  Timer? _convPoll;
  bool _convPolling = false;

  bool get converting => _conv != null;

  (int, String)? _wantSound;
  int? _activeSoundId;
  String? _soundRefused;
  bool _soundTried = false;
  Media? _media;
  bool _live = false;
  int _startMs = 0;
  int _durationMs = 0;
  int _videoW = 0, _videoH = 0;
  double _rate = 1.0;
  _Lifecycle? _lifecycle;

  ({int x, int y, int w, int h})? _rect;
  avplay.DisplayMode? _mode;


  var _audio = <avplay.AudioTrack>[];
  var _text = <avplay.TextTrack>[];
  avplay.VideoTrack? _video;
  final _files = <_SubFile>[];
  int _audioIndex = 0;
  String _subId = 'no';


  SubtitleCues _cues = SubtitleCues.empty;
  _TvLine? _tvLine;
  double _subDelay = 0;
  bool _subVisible = true;
  int _clockMs = 0;
  final _clock = clock.stopwatch();
  Timer? _subTimer;
  Timer? _positionPoll;


  Future<void> _ensureInitialized() async {
    if (initialized) return;
    try {
      await (_tvReady ??= _tv.init());
      if (_basicFirst == null) unawaited(_loadPlayers());
      if (disposed) throw StateError('Player was disposed during initialization');
      initialized = true;
      _lifecycle ??= _Lifecycle(this)..attach();
    } catch (e) {
      _tvReady = null;
      if (!disposed) errorController.add(PlayerError(e.toString(), cause: PlayerError.playerInitFailed));
      rethrow;
    }
  }


  @override
  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  }) async {
    if (disposed) return;
    await _ensureInitialized();
    if (!_reopening) {
      _faultReopens = 0;
      _wantSound = null;
      _triedBasic = false;
      _basicNow = _basicFirst ?? false;
      _convRefused = false;
      _dropConversion();
    }
    final startPosition = media.start ?? timelineOffset;
    final previousState = state;
    final previousPosition = currentPosition;
    final previousTimelineDuration = configuredTimelineDuration;
    final previousTimelineOffset = this.timelineOffset;
    final previousExternalSubtitleMetadata = snapshotExternalSubtitleMetadata();
    configureTimeline(duration: timelineDuration, offset: timelineOffset);
    final sourceStart = sourcePositionFor(startPosition);
    clearTracks();
    setExternalSubtitleMetadata(externalSubtitles);
    resetPlaybackProgress(startPosition);
    setSeekable(false);
    await _close();
    _forget();
    _media = media;
    _live = isLive;
    _wantPlay = play;
    final source = ++_sources;

    try {
      final convert = _mayConvert(media);
      var (address, told) = convert ? (media.uri, const <avplay.StreamingPropertyType, String>{}) : await _addressFor(media);
      for (final s in externalSubtitles ?? const <SubtitleTrack>[]) {
        final uri = s.uri;
        if (uri != null && uri.isNotEmpty) await _readSubtitleFile(uri, title: s.title, language: s.language, select: s.isDefault);
      }
      if (disposed || source != _sources) return;
      handlePlayerEvent('start-file', {'sourceId': source});
      handlePropertyChange('pause', !play);
      handlePropertyChange('paused-for-cache', true);
      _startMs = isLive ? 0 : sourceStart.inMilliseconds;
      _clockMs = _startMs;
      if (convert) {
        final conv = await _converted(source, media);
        if (disposed || source != _sources) return;
        (address, told) = conv != null ? (conv.film.media, const <avplay.StreamingPropertyType, String>{}) : await _addressFor(media);
        if (disposed || source != _sources) return;
        if (conv != null) {
          _publishTracks();
          if (conv.film.duration > 0) handlePropertyChange('duration', conv.film.duration);
        }
      }
      final id = await _tv.create(dataSource(address, streaming: told, basic: _basicNow));
      if (id == null || id < 0) throw PlatformException(code: 'CREATE', message: "The TV's player did not take the video");
      if (disposed || source != _sources) {
        unawaited(_quiet(() => _tv.dispose(id)));
        return;
      }
      _id = id;
      _events = _tv.videoEventsFor(id).listen((e) => _onEvent(source, e), onError: (Object e) => _onError(source, e));
      unawaited(_placePicture());
      _readyTimer?.cancel();
      final wait = _readyWaitNow;
      _readyTimer = Timer(wait, () => _notReady(source, wait));
    } catch (_) {
      if (!disposed && source == _sources) {
        configureTimeline(duration: previousTimelineDuration, offset: previousTimelineOffset);
        restorePlaybackProgress(previousState, position: previousPosition);
        restoreTracks(previousState);
        restoreExternalSubtitleMetadata(previousExternalSubtitleMetadata);
        setSeekable(previousState.seekable);
      }
      rethrow;
    }
  }

  @visibleForTesting
  static avplay.DataSource dataSource(String address, {Map<avplay.StreamingPropertyType, String> streaming = const {}, bool basic = false}) {
    final path = (Uri.tryParse(address)?.path ?? address).toLowerCase();
    final web = address.startsWith('http://') || address.startsWith('https://');
    final options = <String, Object>{
      if (web && basic) 'vyseBasicPlayer': true,
      if (web && !basic && _onThisDevice(address)) 'vyseBufferConfig': const {'buffering_timeout_in_sec_for_play': 90},
    };
    return avplay.DataSource(
      playerOptions: options.isEmpty ? null : options,
      sourceType: web ? avplay.DataSourceType.network : avplay.DataSourceType.file,
      uri: address,
      formatHint: path.endsWith('.mpd') ? avplay.VideoFormat.dash : (path.endsWith('.m3u8') || path.endsWith('.m3u') ? avplay.VideoFormat.hls : null),
      streamingProperty: web && streaming.isNotEmpty ? streaming : null,
    );
  }

  static bool _onThisDevice(String address) {
    final host = Uri.tryParse(address)?.host ?? '';
    return host == '127.0.0.1' || host == 'localhost';
  }

  Future<(String, Map<avplay.StreamingPropertyType, String>)> _addressFor(Media media) async {
    final headers = media.headers;
    final uri = Uri.tryParse(media.uri);
    if (headers == null || headers.isEmpty || uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) return (media.uri, const <avplay.StreamingPropertyType, String>{});
    if (uri.host == '127.0.0.1' || uri.host == 'localhost') return (media.uri, const <avplay.StreamingPropertyType, String>{});
    final told = streamingHeaders(headers);
    if (told != null) return (media.uri, told);
    return (await HeaderRelay.instance.wrap(media.uri, headers), const <avplay.StreamingPropertyType, String>{});
  }

  @visibleForTesting
  static Map<avplay.StreamingPropertyType, String>? streamingHeaders(Map<String, String> headers) {
    final out = <avplay.StreamingPropertyType, String>{};
    for (final e in headers.entries) {
      switch (e.key.toLowerCase()) {
        case 'cookie':
          out[avplay.StreamingPropertyType.cookie] = e.value;
        case 'user-agent':
          out[avplay.StreamingPropertyType.userAgent] = e.value;
        default:
          return null;
      }
    }
    return out;
  }


  bool _mayConvert(Media media) => !audioOnly && !_live && !_convRefused && FilmPlans.convertible(media.uri) && TvConverter.forThisTv != null;

  Future<_Converted?> _converted(int source, Media media) async {
    final had = _conv;
    if (had != null && had.forUri == media.uri) return had;
    _dropConversion();
    final converter = TvConverter.forThisTv;
    if (converter == null) return null;
    final local = _onThisDevice(media.uri) && media.uri.startsWith('http://');
    final patience = local ? const Duration(seconds: 90) : const Duration(seconds: 30);
    final name = FilmPlans.nameOf(media.uri);
    final String readFrom;
    try {
      readFrom = local ? media.uri : await HeaderRelay.instance.wrap(media.uri, media.headers ?? const {});
    } catch (e) {
      _convSay('The TV converter could not reach the file (${_said(e)}): played as it is');
      return null;
    }
    final ProbedFilm film;
    try {
      film = ProbedFilm.fromJson(await converter.probe(readFrom, name: name, timeout: patience));
    } catch (e) {
      if (!disposed && source == _sources) _convSay("The TV converter couldn't read the file (${_said(e)}): played as it is");
      return null;
    }
    if (disposed || source != _sources) return null;
    final decision = FilmPlans.decide(
      film,
      subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : '',
      stereo: AppSettings.audioChannels.value == 'stereo',
      fullHdPanel: FilmPlans.fullHdModel(TizenTv.modelName) == true,
    );
    final plan = decision.plan;
    if (plan == null) {
      _convSay('${decision.why}: played as it is');
      return null;
    }
    final ConvertedFilm made;
    try {
      made = await converter.open(readFrom, plan.toJson(name: name, readTimeout: patience));
    } catch (e) {
      if (!disposed && source == _sources) _convSay("The TV converter couldn't open the file (${_said(e)}): played as it is");
      return null;
    }
    if (disposed || source != _sources) {
      unawaited(_quiet(() => converter.close(made.id)));
      return null;
    }
    final c = _Converted(converter: converter, film: made, probe: film, plan: plan, forUri: media.uri, readFrom: readFrom, name: name, patience: patience);
    _conv = c;
    appLogger.i('[Tizen] through the TV converter (${made.id}, ${made.segments} pieces${made.indexed ? '' : ', no index'}): ${c.describe}');
    _sayPlanWarnings(plan);
    return c;
  }

  void _sayPlanWarnings(FilmPlan plan) {
    for (final w in plan.warnings) {
      if (plan.audio == null && w.startsWith('No sound')) {
        logController.add(PlayerLog(level: PlayerLogLevel.error, prefix: 'tv-part', text: "The TV can't play this sound ($w)"));
      } else {
        _convSay(w);
      }
    }
  }

  void _convSay(String text) {
    appLogger.w('[Tizen] $text');
    logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv-conv', text: text));
  }

  static String _said(Object e) => e is TvConverterError ? e.message : (e is PlatformException ? (e.message ?? e.code) : '$e');

  void _dropConversion() {
    final c = _conv;
    _conv = null;
    _convPoll?.cancel();
    _convPoll = null;
    if (c != null) unawaited(_quiet(() => c.converter.close(c.film.id)));
  }

  Future<void> _withoutConverter(int source, String why) async {
    if (disposed || source != _sources || _loaded || _conv == null) return;
    _readyTimer?.cancel();
    _convRefused = true;
    unawaited(_sayConverterLog(_conv!.converter));
    _dropConversion();
    _triedBasic = false;
    _basicNow = _basicFirst ?? false;
    _convSay('$why · played as it is');
    if (!await _openAgain() && !disposed) _end(_sources, why);
  }

  Future<void> _sayConverterLog(TvConverter converter) async {
    final lines = await _quiet(converter.log) ?? const <String>[];
    for (final l in lines.length > 12 ? lines.sublist(lines.length - 12) : lines) {
      appLogger.i('[Tizen] converter: $l');
    }
  }

  Future<bool> _reconvert({int? audioStream, int? pictureSubtitle}) async {
    final c = _conv;
    if (c == null) return false;
    final source = _sources;
    final plan = FilmPlans.decide(
      c.probe,
      audioStream: audioStream ?? c.plan.audio?.index,
      pictureSubtitle: pictureSubtitle ?? c.pictureSubtitle,
      subtitleLanguage: AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : '',
      stereo: AppSettings.audioChannels.value == 'stereo',
      fullHdPanel: FilmPlans.fullHdModel(TizenTv.modelName) == true,
    ).plan;
    if (plan == null) return false;
    final ConvertedFilm made;
    try {
      made = await c.converter.open(c.readFrom, plan.toJson(name: c.name, readTimeout: c.patience));
    } catch (e) {
      _convSay("The TV converter couldn't switch (${_said(e)})");
      return false;
    }
    if (disposed || source != _sources || _conv != c) {
      unawaited(_quiet(() => c.converter.close(made.id)));
      return false;
    }
    final now = c.copyWith(film: made, plan: plan, pictureSubtitle: pictureSubtitle ?? c.pictureSubtitle);
    _conv = now;
    unawaited(_quiet(() => c.converter.close(c.film.id)));
    appLogger.i('[Tizen] converter switched (${made.id}): ${now.describe}');
    return _openAgain();
  }

  void _watchConvLines() {
    final on = _conv != null && _subId.startsWith('conv:');
    if (!on) {
      _convPoll?.cancel();
      _convPoll = null;
      return;
    }
    _convPoll ??= Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_pollConvLines()));
    unawaited(_pollConvLines());
  }

  Future<void> _pollConvLines() async {
    final c = _conv;
    final stream = _convStream(_subId);
    if (c == null || stream == null || disposed || _suspended || _convPolling) return;
    final lines = c.linesOf(stream);
    _convPolling = true;
    try {
      final j = await c.converter.subtitles(c.film.id, stream, sinceMs: lines.askFrom(_clockNowMs()), max: lines.bitmap ? 6 : 80);
      if (_conv != c || disposed || _convStream(_subId) != stream) return;
      if (lines.take(j, now: _clockNowMs())) _showLine();
    } catch (e) {
      appLogger.d('[Tizen] converter lines: $e');
    } finally {
      _convPolling = false;
    }
  }

  static int? _convStream(String id) => id.startsWith('conv:') ? int.tryParse(id.substring(5)) : null;

  void _forget() {
    _loaded = false;
    _started = false;
    _ended = false;
    _suspended = false;
    _durationMs = 0;
    _startMs = 0;
    _videoW = _videoH = 0;
    _mode = null;
    _audio = [];
    _text = [];
    _video = null;
    _files.clear();
    _audioIndex = 0;
    _subId = 'no';
    _cues = SubtitleCues.empty;
    _tvLine = null;
    _polledMs = null;
    _stillPolls = 0;
    _activeSoundId = null;
    _soundRefused = null;
    _soundTried = false;
    _stopClock();
    vyseResetForNewFile();
  }

  Future<void> _close() async {
    final id = _id;
    _id = null;
    final events = _events;
    _events = null;
    _loaded = false;
    _readyTimer?.cancel();
    _readyTimer = null;
    _stopClock();
    unawaited(events?.cancel());
    if (id != null) await _quiet(() => _tv.dispose(id));
  }


  void _onEvent(int source, avplay.VideoEvent e) {
    if (disposed || source != _sources) return;
    switch (e.eventType) {
      case avplay.VideoEventType.initialized:
        unawaited(_onLoaded(source, e));
      case avplay.VideoEventType.restored:
        _onRestored();
      case avplay.VideoEventType.isPlayingStateUpdate:
        if (e.isPlaying == true) {
          _onPlaying();
        } else {
          _clockPause();
          handlePropertyChange('pause', true);
        }
      case avplay.VideoEventType.bufferingStart:
        _clockPause();
        handlePropertyChange('paused-for-cache', true);
      case avplay.VideoEventType.bufferingEnd:
        if (state.playing) _clockRun();
        handlePropertyChange('paused-for-cache', false);
      case avplay.VideoEventType.completed:
        _onEnded();
      case avplay.VideoEventType.subtitleUpdate:
        _onTvSubtitle(e.subtitlesInfo);
      default:
        break;
    }
  }

  Future<void> _onLoaded(int source, avplay.VideoEvent e) async {
    final id = _id;
    if (_loaded || id == null) return;
    _loaded = true;
    _readyTimer?.cancel();
    _readyTimer = null;
    unawaited(_rememberPlayer());
    final range = e.duration;
    _durationMs = _live || range == null ? 0 : range.end.inMilliseconds;
    if (_durationMs > 0) handlePropertyChange('duration', _durationMs / 1000);
    setSeekable(!_live && _durationMs > 0);
    final size = e.size;
    if (size != null && size.width > 0 && size.height > 0) _videoSize(size.width.round(), size.height.round());
    await _readTracks(id);
    if (disposed || source != _sources) return;
    handlePlayerEvent('file-loaded', {'sourceId': source});
    unawaited(_placePicture());
    _watchPosition();
    if (_startMs > 0) await _quiet(() => _seekTv(id, _startMs));
    if (disposed || source != _sources) return;
    if (_rate != 1.0) await _quiet(() => _tv.setPlaybackSpeed(id, _rate));
    _applySubtitleChoice();
    if (_wantPlay) {
      await _quiet(() => _tv.play(id));
    } else {
      handlePropertyChange('pause', true);
      handlePropertyChange('paused-for-cache', false);
    }
  }

  Future<void> _readTracks(int id) async {
    _audio = await _quiet(() => _tv.getAudioTracks(id)) ?? [];
    _text = await _quiet(() => _tv.getTextTracks(id)) ?? [];
    final videos = await _quiet(() => _tv.getVideoTracks(id)) ?? const <avplay.VideoTrack>[];
    _video = videos.isEmpty ? null : videos.first;
    for (final t in await _quiet(() => _tv.getActiveTrackInfo(id)) ?? const []) {
      if (t is avplay.AudioTrack) {
        _activeSoundId = t.trackId;
        final i = _audio.indexWhere((a) => a.trackId == t.trackId);
        if (i >= 0) _audioIndex = i;
      } else if (t is avplay.VideoTrack) {
        _video = t;
      }
    }
    final v = _video;
    if (_videoW == 0 && v != null && v.width > 0 && v.height > 0) _videoSize(v.width, v.height);
    _publishTracks();
  }

  void _videoSize(int w, int h) {
    if (w == _videoW && h == _videoH) return;
    _videoW = w;
    _videoH = h;
    vyseHandleProperty('dwidth', w);
    vyseHandleProperty('dheight', h);
    unawaited(_placePicture());
  }

  void _onPlaying() {
    handlePropertyChange('pause', false);
    handlePropertyChange('paused-for-cache', false);
    _clockRun();
    _watchPosition();
    if (!_started) {
      _started = true;
      handlePlayerEvent('playback-restart', {'sourceId': _sources, 'positionSeconds': _clockNowMs() / 1000});
      unawaited(_soundOnFirstPlay(_sources));
    }
  }

  Future<void> _soundOnFirstPlay(int source) async {
    final want = _wantSound;
    _wantSound = null;
    final id = _id;
    if (want != null && id != null) {
      final i = _audio.indexWhere((a) => a.trackId == want.$1 && a.language == want.$2);
      if (i >= 0 && i != _audioIndex && await _quiet(() => _tv.setTrackSelection(id, _audio[i])) == true) {
        if (disposed || source != _sources) return;
        _audioIndex = i;
        _activeSoundId = _audio[i].trackId;
        _publishTracks();
      }
    }
    if (_soundRefused != null) await _otherSound(source);
  }

  Future<void> _otherSound(int source) async {
    final what = _soundRefused;
    final id = _id;
    if (what == null || disposed || source != _sources || id == null) return;
    _soundRefused = null;
    final pick = _soundTried ? null : soundInstead(_audio, _activeSoundId ?? (_audioIndex < _audio.length ? _audio[_audioIndex].trackId : null));
    _soundTried = true;
    if (pick != null && await _quiet(() => _tv.setTrackSelection(id, _audio[pick])) == true) {
      if (disposed || source != _sources) return;
      _audioIndex = pick;
      _activeSoundId = _audio[pick].trackId;
      _publishTracks();
      final a = _audio[pick];
      final lang = a.language.trim().isEmpty ? '' : '${a.language} ';
      appLogger.i('[Tizen] sound switched to track ${pick + 1} after: $what');
      logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv', text: '$what · playing the $lang${codecOf(a.mimetype).toUpperCase()} track instead'));
      return;
    }
    logController.add(PlayerLog(level: PlayerLogLevel.error, prefix: 'tv-part', text: what));
  }

  @visibleForTesting
  static int? soundInstead(List<avplay.AudioTrack> tracks, int? refusedId) {
    String? lang(String raw) {
      final l = raw.trim();
      if (l.isEmpty || l == 'und' || l == 'unknown') return null;
      return exactLanguage(l) ?? l.toLowerCase();
    }

    final refused = tracks.where((a) => a.trackId == refusedId).firstOrNull;
    final want = refused == null ? null : lang(refused.language);
    for (var i = 0; i < tracks.length; i++) {
      final a = tracks[i];
      if (refusedId != null && a.trackId == refusedId) continue;
      final codec = codecOf(a.mimetype);
      if (codec == 'dts' || codec == 'truehd') continue;
      final l = lang(a.language);
      if (want != null && l != null && l != want) continue;
      return i;
    }
    return null;
  }

  void _onEnded() {
    if (_ended) return;
    _ended = true;
    _clockPause();
    handlePropertyChange('pause', true);
    handlePropertyChange('eof-reached', true);
  }

  void _publishTracks() {
    final v = _video;
    final c = _conv;
    if (c != null) {
      final fv = c.plan.video;
      handlePropertyChange('track-list', [
        if (!audioOnly)
          {'type': 'video', 'id': '1', 'selected': true, 'codec': fv.codec, if (fv.width > 0) 'demux-w': fv.width, if (fv.height > 0) 'demux-h': fv.height},
        for (final (i, a) in c.probe.audio.indexed)
          {
            'type': 'audio',
            'id': '${i + 1}',
            'lang': a.language,
            if (a.title.isNotEmpty) 'title': a.title,
            'codec': a.codec,
            if (a.channels > 0) 'demux-channel-count': a.channels,
            if (a.isDefault) 'default': true,
            'selected': a.index == c.plan.audio?.index,
          },
        for (final t in c.probe.subtitles)
          {
            'type': 'sub',
            'id': 'conv:${t.index}',
            'lang': t.language,
            if (t.title.isNotEmpty) 'title': t.title,
            'codec': t.codec,
            if (t.isDefault) 'default': true,
            if (t.forced) 'forced': true,
            'selected': _subId == 'conv:${t.index}',
          },
        for (final f in _files)
          {
            'type': 'sub',
            'id': f.id,
            'title': f.title,
            'lang': f.language,
            'codec': f.codec,
            'external': true,
            'external-filename': f.uri,
            'selected': _subId == f.id,
          },
      ]);
      if (_subId == 'no') handlePropertyChange('sid', 'no');
      return;
    }
    handlePropertyChange('track-list', [
      if (!audioOnly)
        {
          'type': 'video',
          'id': '1',
          'selected': true,
          if (v != null) 'codec': codecOf(v.mimetype),
          if (v != null && v.width > 0) 'demux-w': v.width,
          if (v != null && v.height > 0) 'demux-h': v.height,
        },
      for (var i = 0; i < _audio.length; i++)
        {
          'type': 'audio',
          'id': '${i + 1}',
          'lang': _audio[i].language,
          'codec': codecOf(_audio[i].mimetype),
          if (_audio[i].channel > 0) 'demux-channel-count': _audio[i].channel,
          if (_audio[i].bitrate > 0) 'demux-bitrate': _audio[i].bitrate,
          'selected': i == _audioIndex,
        },
      for (var i = 0; i < _text.length; i++)
        {'type': 'sub', 'id': 'tv:$i', 'lang': _text[i].language, 'codec': codecOf(_text[i].mimetype), 'selected': _subId == 'tv:$i'},
      for (final f in _files)
        {
          'type': 'sub',
          'id': f.id,
          'title': f.title,
          'lang': f.language,
          'codec': f.codec,
          'external': true,
          'external-filename': f.uri,
          'selected': _subId == f.id,
        },
    ]);
    if (_subId == 'no') handlePropertyChange('sid', 'no');
  }

  @visibleForTesting
  static String codecOf(String mimetype) {
    var t = mimetype.toLowerCase().trim();
    final slash = t.indexOf('/');
    if (slash >= 0) t = t.substring(slash + 1);
    if (t.startsWith('x-')) t = t.substring(2);
    return switch (t) {
      'h265' || 'hevc' => 'hevc',
      'h264' || 'avc' => 'h264',
      'vp9' || 'vp8' || 'av1' => t,
      'eac3' || 'e-ac3' || 'ec3' => 'eac3',
      'ac3' => 'ac3',
      'aac' || 'mp4a' || 'mpeg-4' => 'aac',
      'dts' || 'dtshd' || 'dts-hd' => 'dts',
      'truehd' || 'true-hd' || 'mlp' => 'truehd',
      'subrip' || 'srt' => 'subrip',
      'ssa' || 'ass' => 'ass',
      'vtt' || 'webvtt' => 'webvtt',
      'pgs' || 'hdmv-pgs' || 'pgssub' => 'hdmv_pgs_subtitle',
      'vobsub' || 'dvdsub' || 'dvd' => 'dvd_subtitle',
      _ => t,
    };
  }

  void _onError(int source, Object error) {
    final message = error is PlatformException ? (error.message ?? '') : error.toString();
    if (!disposed && source == _sources && !_loaded && !_basicNow && _web && partGone(message) == null) {
      final code = error is PlatformException ? error.code : '';
      appLogger.w('[Tizen] the streaming player did not start the video: $code $message');
      unawaited(_toBasic(source, code == 'PrepareFailed' ? "The TV's streaming player could not prepare it" : "The TV's streaming player failed: ${errorNote(message)}"));
      return;
    }
    _onErrorNow(source, error);
  }

  bool get _web {
    final u = _media?.uri ?? '';
    return u.startsWith('http://') || u.startsWith('https://');
  }

  void _notReady(int source, Duration wait) {
    if (disposed || source != _sources || _loaded) return;
    appLogger.w('[Tizen] not ready after ${wait.inSeconds} s (${_basicNow ? 'basic' : 'streaming'} player)');
    if (!_basicNow && _web) {
      unawaited(_toBasic(source, "The TV's streaming player didn't start it in ${wait.inSeconds} s"));
      return;
    }
    if (_conv != null) {
      unawaited(_withoutConverter(source, "Neither of the TV's players started the converted film"));
      return;
    }
    _end(source, _triedBasic ? "The TV's player didn't start this video (neither of its two players did)" : "The TV's player didn't start this video in ${wait.inSeconds} s");
  }

  Future<void> _toBasic(int source, String why) async {
    if (disposed || source != _sources || _loaded || _basicNow) return;
    _readyTimer?.cancel();
    _triedBasic = true;
    _basicNow = true;
    logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv-basic', text: why));
    if (!await _openAgain() && !disposed) _end(_sources, why);
  }

  Future<void> _rememberPlayer() async {
    final before = (_basicFirst, _rescues);
    if (_triedBasic) {
      _rescues++;
      if (_rescues >= 2) _basicFirst = true;
      appLogger.i('[Tizen] the basic player started what the streaming one did not ($_rescues in a row)');
    } else if (!_basicNow) {
      _rescues = 0;
    }
    if ((_basicFirst, _rescues) == before) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_basicKey, _basicFirst ?? false);
      await prefs.setInt(_rescuesKey, _rescues);
    } catch (_) {}
  }

  void _onErrorNow(int source, Object error) {
    if (disposed || source != _sources) return;
    final code = error is PlatformException ? error.code : '';
    final message = error is PlatformException ? (error.message ?? '') : error.toString();
    appLogger.w('[Tizen] player error $code $message');
    final what = errorNote(message);
    switch (partGone(message)) {
      case 'subtitle':
        logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv', text: what));
        return;
      case 'audio':
        _soundRefused = what;
        if (_started) unawaited(_otherSound(source));
        return;
      case 'video':
        logController.add(PlayerLog(level: PlayerLogLevel.error, prefix: 'tv-part', text: what));
        return;
    }
    if (_loaded && _id != null) {
      unawaited(_endIfStopped(source, what));
      return;
    }
    if (_conv != null) {
      unawaited(_withoutConverter(source, what));
      return;
    }
    _end(source, what);
  }

  void _end(int source, String what) {
    if (disposed || source != _sources) return;
    final c = _conv;
    if (c != null) unawaited(_sayConverterLog(c.converter));
    _clockPause();
    logController.add(PlayerLog(level: PlayerLogLevel.error, prefix: 'tv', text: what));
    handlePlayerEvent('end-file', {'reason': 'error', 'message': what, 'sourceId': source});
  }

  Future<void> _endIfStopped(int source, String what) async {
    final id = _id;
    int? last;
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (disposed || source != _sources || id == null || id != _id) return;
      final at = (await _quiet(() => _tv.getPosition(id)))?.inMilliseconds ?? 0;
      if (disposed || source != _sources || id != _id) return;
      if (at <= 0) {
        if (_started) break;
        continue;
      }
      if (!_wantPlay || (last != null && at > last)) {
        appLogger.i('[Tizen] played on after: $what');
        logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv', text: '$what · it played on'));
        _tick(at);
        if (_wantPlay) _clockRun();
        handlePropertyChange('paused-for-cache', false);
        return;
      }
      last = at;
    }
    if (_started && _faultReopens < 2 && !_live) {
      await _reopenAfterFault(source, what);
      return;
    }
    _end(source, what);
  }

  Future<void> _reopenAfterFault(int source, String what) async {
    if (disposed || source != _sources) return;
    _faultReopens++;
    appLogger.w('[Tizen] stopped at a fault, opened again where it was ($_faultReopens): $what');
    logController.add(PlayerLog(level: PlayerLogLevel.warn, prefix: 'tv', text: '$what · opened again where it was'));
    if (!await _openAgain() && !disposed) _end(_sources, what);
  }

  @visibleForTesting
  static String? partGone(String message) {
    final m = message.toLowerCase();
    if (m.contains('not supported subtitle')) return 'subtitle';
    if (m.contains('not supported audio codec')) return 'audio';
    if (m.contains('not supported video codec')) return 'video';
    return null;
  }

  @visibleForTesting
  static String errorNote(String message) {
    var said = message.replaceFirst(RegExp(r'^Error:\s*'), '').trim();
    final framework = gstreamerLine(said);
    if (framework != null) said = framework;
    final m = said.toLowerCase();
    final kind = m.contains('not supported file') || m.contains('file format not supported')
        ? "The TV can't read this file"
        : m.contains('not supported audio')
        ? "The TV can't play this sound"
        : m.contains('not supported video')
        ? "The TV can't play this picture"
        : m.contains('subtitle')
        ? "The TV can't read this subtitle"
        : m.contains('not-negotiated') || m.contains('not-linked') || m.contains('not supported media format')
        ? "The TV can't read this stream"
        : m.contains('forbidden') || m.contains('403') || m.contains('not found') || m.contains('404') || (m.contains('reason error') && m.contains('httpsrc'))
        ? "The TV couldn't fetch the video"
        : m.contains('connection') || m.contains('network') || m.contains('timed out') || m.contains('timeout')
        ? "The TV couldn't reach the video"
        : m.contains('no such file')
        ? "The TV couldn't find the video"
        : "The TV couldn't play this";
    return said.isEmpty ? kind : '$kind ($said)';
  }

  @visibleForTesting
  static String? gstreamerLine(String said) {
    String? detail;
    if (said.startsWith('{')) {
      try {
        final j = jsonDecode(said);
        if (j is Map) {
          final d = j['detail_info'] ?? j['detail'] ?? j['message'];
          if (d is String && d.trim().isNotEmpty) detail = d;
        }
      } catch (_) {
        detail = RegExp(r'"detail_info"\s*:\s*"((?:[^"\\]|\\.)*)').firstMatch(said)?.group(1)?.replaceAll(r'\n', '\n');
      }
    } else if (said.contains('.c(') && said.contains('/Gst')) {
      detail = said;
    }
    if (detail == null) return null;
    final lines = detail.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return null;
    final element = RegExp(r'/Gst(\w+):[\w-]+(?::|$)').allMatches(detail).map((m) => 'Gst${m[1]}').lastOrNull;
    var what = lines.last;
    final path = RegExp(r'/Gst\w+:[\w-]+:\s*').allMatches(what).lastOrNull;
    if (path != null && path.end < what.length) {
      what = what.substring(path.end);
    } else if (what.contains('.c(')) {
      what = what.split('): ').last;
    }
    what = what.trim();
    if (what.isEmpty) return element;
    return element == null || what.contains(element) ? what : '$what, in $element';
  }


  Future<void> _appPaused() async {
    final id = _id;
    if (id == null || !_loaded || _suspended) return;
    _suspended = true;
    _clockPause();
    await _quiet(() => _tv.suspend(id));
  }

  Future<void> _appResumed() async {
    final id = _id;
    if (id == null || !_suspended) return;
    _suspended = false;
    _polledMs = null;
    try {
      await _tv.restore(id);
    } catch (e) {
      appLogger.w('[Tizen] not restored, opened again: $e');
      await _openAgain();
      return;
    }
    if (_wantPlay) await _quiet(() => _tv.play(id));
  }

  void _onRestored() {
    final id = _id;
    if (id != null && _wantPlay) unawaited(_quiet(() => _tv.play(id)));
  }

  Future<bool> _openAgain() async {
    final media = _media;
    if (media == null) return false;
    final at = currentPosition;
    final files = List<_SubFile>.of(_files);
    final sub = _subId;
    final sound = _audioIndex < _audio.length ? _audio[_audioIndex] : null;
    _reopening = true;
    try {
      await open(Media(media.uri, headers: media.headers, start: at), play: _wantPlay, isLive: _live, timelineDuration: configuredTimelineDuration, timelineOffset: timelineOffset);
    } catch (e) {
      appLogger.w('[Tizen] not opened again: $e');
      return false;
    } finally {
      _reopening = false;
    }
    if (disposed) return false;
    _files
      ..clear()
      ..addAll(files);
    _subId = sub;
    _wantSound = sound == null ? null : (sound.trackId, sound.language);
    _applySubtitleChoice();
    _publishTracks();
    return true;
  }


  void _tick(int ms) {
    _clockMs = ms;
    if (_clock.isRunning) {
      _clock
        ..reset()
        ..start();
    } else {
      _clock.reset();
    }
    handlePropertyChange('time-pos', ms / 1000);
    _showLine();
  }

  int _clockNowMs() => _clockMs + (_clock.elapsedMilliseconds * _rate).round();

  void _clockRun() {
    if (!_clock.isRunning) _clock.start();
    _armSubTimer();
  }

  void _clockPause() {
    if (_clock.isRunning) {
      _clockMs = _clockNowMs();
      _clock
        ..stop()
        ..reset();
    }
    _subTimer?.cancel();
    _subTimer = null;
  }

  void _stopClock() {
    _clock
      ..stop()
      ..reset();
    _subTimer?.cancel();
    _subTimer = null;
    _positionPoll?.cancel();
    _positionPoll = null;
  }

  int? _polledMs;
  int _stillPolls = 0;
  bool _polling = false;

  void _watchPosition() {
    _positionPoll ??= Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(_pollPosition()));
  }

  Future<void> _pollPosition() async {
    final id = _id;
    if (disposed || id == null || !_loaded || _suspended || _seeking > 0 || _polling) return;
    _polling = true;
    try {
      final at = await _quiet(() => _tv.getPosition(id));
      if (at == null || disposed || id != _id || _seeking > 0) return;
      final ms = at.inMilliseconds;
      if (ms <= 0) return;
      final last = _polledMs;
      _polledMs = ms;
      if (last != null && ms > last) {
        _stillPolls = 0;
        if (_wantPlay && !_ended) _clockRun();
        if (state.buffering) handlePropertyChange('paused-for-cache', false);
      } else if (last != null && ++_stillPolls >= 2) {
        _clockPause();
      }
      _tick(ms);
    } finally {
      _polling = false;
    }
  }


  void _showLine() {
    if (_subId.startsWith('file:')) {
      vyseShowSubPicture(null);
      if (!_subVisible || _cues.isEmpty) {
        _say('');
        return;
      }
      _say(_cues.textAt(_clockNowMs() / 1000 - _subDelay));
    } else if (_subId.startsWith('tv:')) {
      final line = _tvLine;
      final now = _clockNowMs();
      final on = _subVisible && line != null && now >= line.from && (line.until == null || now < line.until!);
      _say(on ? line.text : '');
      vyseShowSubPicture(on ? line.picture : null);
    } else if (_subId.startsWith('conv:')) {
      final lines = _convLinesNow;
      final now = _clockNowMs() - (_subDelay * 1000).round();
      if (!_subVisible || lines == null) {
        _say('');
        vyseShowSubPicture(null);
        return;
      }
      _say(lines.bitmap ? '' : lines.textAt(now));
      vyseShowSubPicture(lines.bitmap ? lines.pictureAt(now, _videoH) : null);
    } else {
      _say('');
      vyseShowSubPicture(null);
      return;
    }
    _armSubTimer();
  }

  void _armSubTimer() {
    _subTimer?.cancel();
    _subTimer = null;
    if (!_clock.isRunning || !_subVisible) return;
    final double wait;
    if (_subId.startsWith('file:') && !_cues.isEmpty) {
      final now = _clockNowMs() / 1000 - _subDelay;
      final next = _cues.nextChangeAfter(now);
      if (next == null) return;
      wait = next - now;
    } else if (_subId.startsWith('tv:') && _tvLine != null) {
      final line = _tvLine!, now = _clockNowMs();
      final next = now < line.from ? line.from : line.until;
      if (next == null || next <= now) return;
      wait = (next - now) / 1000;
    } else if (_subId.startsWith('conv:') && _convLinesNow != null) {
      final now = _clockNowMs() - (_subDelay * 1000).round();
      final next = _convLinesNow!.nextChangeAfter(now);
      if (next == null || next <= now) return;
      wait = (next - now) / 1000;
    } else {
      return;
    }
    final ms = (wait * 1000 / (_rate <= 0 ? 1 : _rate)).ceil().clamp(10, 60000).toInt();
    _subTimer = Timer(Duration(milliseconds: ms), _showLine);
  }

  void _say(String text) => vyseHandleProperty('sub-text', text);

  _ConvLines? get _convLinesNow {
    final c = _conv, stream = _convStream(_subId);
    return c == null || stream == null ? null : c.linesOf(stream);
  }

  void _onTvSubtitle(avplay.SubtitlesInfo? info) {
    if (info == null || !_subId.startsWith('tv:')) return;
    final now = _clockNowMs();
    final from = now + (_subDelay > 0 ? (_subDelay * 1000).round() : 0);
    final ms = info.textDuration ?? 0;
    final until = from + (ms > 0 ? ms : 8000);
    final picture = info.pictureInfo;
    final bytes = picture?['picture'];
    if (bytes is Uint8List && bytes.isNotEmpty) {
      final w = picture?['pictureWidth'], h = picture?['pictureHeight'];
      _tvLine = _TvLine(
        text: '',
        picture: SubPicture(bytes, width: w is num ? w.toDouble() : 0, height: h is num ? h.toDouble() : 0),
        from: from,
        until: until,
      );
    } else {
      _tvLine = _TvLine(text: tvSubtitleText(info.textsInfo), from: from, until: until);
    }
    _showLine();
  }

  @visibleForTesting
  static String tvSubtitleText(List<dynamic>? rows) {
    final out = <String>[];
    for (final r in rows ?? const []) {
      final said = r is Map ? r['text'] : r;
      if (said is! String) continue;
      final plain = said
          .replaceAll(RegExp(r'\{[^}]*\}'), '')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll(r'\N', '\n')
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\h', ' ')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>');
      for (final line in plain.split('\n')) {
        if (line.trim().isNotEmpty) out.add(line.trim());
      }
    }
    return out.join('\n');
  }

  Future<_SubFile?> _readSubtitleFile(String uri, {String? title, String? language, bool select = false}) async {
    final already = _files.where((f) => f.uri == uri).firstOrNull;
    if (already != null) {
      if (select) _subId = already.id;
      return already;
    }
    try {
      final parsed = Uri.tryParse(uri);
      final path = parsed != null && parsed.isScheme('file') ? parsed.toFilePath() : uri;
      final content = await File(path).readAsString();
      final cues = SubtitleCues.parse(content);
      final lower = path.toLowerCase();
      final file = _SubFile(
        id: 'file:${_files.length}',
        uri: uri,
        title: title ?? '',
        language: language ?? '',
        codec: lower.endsWith('.ass') || lower.endsWith('.ssa') ? 'ass' : (lower.endsWith('.vtt') ? 'webvtt' : 'subrip'),
        cues: cues,
      );
      _files.add(file);
      if (select) _subId = file.id;
      return file;
    } catch (e) {
      appLogger.w('[Tizen] subtitle file not read: $e');
      return null;
    }
  }

  @override
  Future<bool> addSubtitleFile(String uri, {String? title, String? language}) async {
    if (disposed) return false;
    final file = await _readSubtitleFile(uri, title: title, language: language, select: true);
    if (file == null || disposed) return true;
    _applySubtitleChoice();
    _publishTracks();
    handlePropertyChange('sid', _subId);
    return true;
  }

  void _applySubtitleChoice() {
    final id = _subId;
    final file = _files.where((f) => f.id == id).firstOrNull;
    _cues = file?.cues ?? SubtitleCues.empty;
    _tvLine = null;
    final player = _id;
    if (_loaded && player != null && id.startsWith('tv:')) {
      final index = int.tryParse(id.substring(3)) ?? -1;
      if (index >= 0 && index < _text.length) unawaited(_quiet(() => _tv.setTrackSelection(player, _text[index])));
    }
    _watchConvLines();
    _showLine();
  }

  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (disposed) return;
    final id = track.id;
    if (id == SubtitleTrack.off.id) {
      _subId = 'no';
    } else if (id.startsWith('conv:')) {
      final c = _conv, stream = _convStream(id);
      if (c == null || stream == null) return;
      if (!c.plan.subtitles.contains(stream)) {
        _subId = id;
        if (!await _reconvert(pictureSubtitle: stream)) {
          _subId = 'no';
          _publishTracks();
          return;
        }
      }
      _subId = id;
    } else if (id.startsWith('tv:') || id.startsWith('file:')) {
      _subId = id;
    } else if (track.uri != null) {
      final file = await _readSubtitleFile(track.uri!, title: track.title, language: track.language);
      if (file == null) return;
      _subId = file.id;
    } else {
      return;
    }
    _applySubtitleChoice();
    _publishTracks();
    handlePropertyChange('sid', _subId);
  }

  @override
  Future<void> selectAudioTrack(AudioTrack track) async {
    if (disposed) return;
    final c = _conv;
    if (c != null) {
      final i = (int.tryParse(track.id) ?? 0) - 1;
      final all = c.probe.audio.toList();
      if (i < 0 || i >= all.length || all[i].index == c.plan.audio?.index) return;
      if (!FilmPlans.playable(all[i])) {
        _convSay("The TV converter can't give the TV this sound (${all[i].codec})");
        return;
      }
      if (await _reconvert(audioStream: all[i].index)) _publishTracks();
      return;
    }
    final index = (int.tryParse(track.id) ?? 0) - 1;
    if (index < 0 || index >= _audio.length) return;
    final id = _id;
    if (_loaded && id != null) {
      final ok = await _quiet(() => _tv.setTrackSelection(id, _audio[index]));
      if (ok != true) {
        appLogger.w('[Tizen] the TV did not switch to audio track ${index + 1}');
        return;
      }
    }
    _audioIndex = index;
    _publishTracks();
  }


  @override
  Future<void> play() async {
    _wantPlay = true;
    final id = _id;
    if (id == null) return;
    if (_ended) {
      _ended = false;
      handlePropertyChange('eof-reached', false);
      await seek(timelineOffset);
    }
    if (!_loaded) return;
    try {
      await _tv.play(id);
    } catch (e) {
      appLogger.w('[Tizen] play refused, opened again: $e');
      await _openAgain();
    }
  }

  @override
  Future<void> pause() async {
    _wantPlay = false;
    final id = _id;
    if (_loaded && id != null) {
      await _quiet(() => _tv.pause(id));
    }
    _clockPause();
    handlePropertyChange('pause', true);
  }

  @override
  Future<void> stop() async {
    _sources++;
    _say('');
    vyseShowSubPicture(null);
    _dropConversion();
    await _close();
    setSeekable(false);
    handlePropertyChange('pause', true);
  }

  int _seeking = 0;

  Future<void> _seekTv(int id, int ms) async {
    _seeking++;
    try {
      final fast = _rate != 1.0;
      if (fast) await _quiet(() => _tv.setPlaybackSpeed(id, 1.0));
      await _tv.seekTo(id, Duration(milliseconds: ms)).timeout(const Duration(seconds: 30));
      if (fast) await _quiet(() => _tv.setPlaybackSpeed(id, _rate));
    } finally {
      _seeking--;
    }
  }

  @override
  Future<void> seek(Duration position) async {
    final id = _id;
    if (!_loaded || id == null) return;
    final target = sourcePositionFor(position).inMilliseconds;
    await runSeek(position, () async {
      _tvLine = null;
      _polledMs = null;
      for (final l in _conv?.lines.values ?? const <_ConvLines>[]) {
        l.restart();
      }
      try {
        await _seekTv(id, target);
      } catch (e) {
        appLogger.w('[Tizen] seek to $target ms: $e');
      }
      if (id != _id) return;
      _polledMs = null;
      _stillPolls = 0;
      _ended = false;
      _clockMs = target;
      _clock.reset();
      _showLine();
      if (_conv != null) unawaited(_pollConvLines());
      handlePlayerEvent('playback-restart', {'sourceId': _sources, 'positionSeconds': target / 1000});
    });
  }

  @override
  Future<void> setVolume(double volume) async {
    if (!disposed) setVolumeState(volume);
  }

  @override
  Future<void> setRate(double rate) async {
    if (disposed || rate <= 0) return;
    if (_clock.isRunning) {
      _clockMs = _clockNowMs();
      _clock.reset();
    }
    final id = _id;
    if (_loaded && id != null) {
      try {
        await _tv.setPlaybackSpeed(id, rate);
      } catch (e) {
        appLogger.w('[Tizen] speed $rate refused: $e');
        return;
      }
    }
    _rate = rate;
    if (!disposed) setRateState(rate);
    _armSubTimer();
  }

  @override
  Future<void> setProperty(String name, String value) async {
    if (disposed) return;
    switch (name) {
      case 'pause':
        await (value == 'yes' ? pause() : play());
      case 'volume':
        await setVolume(double.tryParse(value) ?? 100);
      case 'speed':
        await setRate(double.tryParse(value) ?? 1.0);
      case 'sub-delay':
        _subDelay = double.tryParse(value) ?? 0;
        _showLine();
      case 'sub-visibility':
        _subVisible = value != 'no';
        _showLine();
      case 'video-aspect-override':
        final forced = _aspectOf(value);
        if (forced != _forcedAspect) {
          _forcedAspect = forced;
          await _placePicture();
        }
      default:
        break;
    }
  }

  @override
  Future<String?> getProperty(String name) async {
    if (disposed) return null;
    return switch (name) {
      'pause' => state.playing ? 'no' : 'yes',
      'volume' => state.volume.toString(),
      'speed' => state.rate.toString(),
      'time-pos' => (state.position.inMilliseconds / 1000.0).toString(),
      'duration' => (state.duration.inMilliseconds / 1000.0).toString(),
      'seekable' => state.seekable ? 'yes' : 'no',
      'width' || 'dwidth' => _videoW > 0 ? '$_videoW' : null,
      'height' || 'dheight' => _videoH > 0 ? '$_videoH' : null,
      _ => null,
    };
  }

  @override
  // ignore: no-empty-block
  Future<void> command(List<String> args) async {}

  @override
  Future<Map<String, dynamic>> getStats() async {
    if (disposed) return {};
    final v = _video;
    final a = _audioIndex < _audio.length ? _audio[_audioIndex] : null;
    final c = _conv;
    String? convError;
    if (c != null) {
      final st = await _quiet(() => c.converter.status(c.film.id));
      final e = st?['error'];
      if (e is String && e.isNotEmpty) convError = 'Last trouble: $e';
    }
    return {
      'engine': 'tizen',
      if (_videoW > 0) 'videoWidth': _videoW,
      if (_videoH > 0) 'videoHeight': _videoH,
      if (v != null) 'videoCodec': codecOf(v.mimetype),
      if (v != null && v.bitrate > 0) 'videoBitrate': v.bitrate,
      if (a != null) 'audioCodec': codecOf(a.mimetype),
      if (a != null && a.channel > 0) 'audioChannels': a.channel,
      if (a != null && a.bitrate > 0) 'audioBitrate': a.bitrate,
      'durationMs': _durationMs,
      if (c != null) 'converter': [c.describe, ?convError].join(' · '),
    };
  }

  @override
  Future<bool> setVisible(bool visible, {bool restoreOnWindowVisible = false}) async => true;


  @override
  Future<void> setVideoRect({required int left, required int top, required int right, required int bottom, required double devicePixelRatio}) async {
    if (disposed || audioOnly) return;
    _rect = (x: left, y: top, w: right - left, h: bottom - top);
    await _placePicture();
  }

  int _fit = 0;
  double? _forcedAspect;
  double _zoom = 1.0;

  @override
  Future<void> setBoxFitMode(int mode) async {
    if (disposed || mode == _fit) return;
    _fit = mode;
    await _placePicture();
  }

  @override
  Future<void> setVideoZoom(double scale) async {
    if (disposed || scale <= 0 || scale == _zoom) return;
    _zoom = scale;
    await _placePicture();
  }

  static double? _aspectOf(String value) {
    final parts = value.split(':');
    if (parts.length == 2) {
      final a = double.tryParse(parts[0]), b = double.tryParse(parts[1]);
      return a != null && b != null && a > 0 && b > 0 ? a / b : null;
    }
    final n = double.tryParse(value);
    return n != null && n > 0 ? n : null;
  }

  @visibleForTesting
  static ({int x, int y, int w, int h, bool crop}) pictureRect({
    required ({int x, int y, int w, int h}) box,
    required int videoW,
    required int videoH,
    int fit = 0,
    double? forcedAspect,
    double zoom = 1,
    bool wholeScreen = true,
  }) {
    final z = zoom > 0 && zoom < 1 ? zoom : 1.0;
    ({int x, int y, int w, int h, bool crop}) centred(double w, double h) {
      final dw = w.round().clamp(1, box.w < 1 ? 1 : box.w).toInt(), dh = h.round().clamp(1, box.h < 1 ? 1 : box.h).toInt();
      return (x: box.x + (box.w - dw) ~/ 2, y: box.y + (box.h - dh) ~/ 2, w: dw, h: dh, crop: false);
    }

    if (fit == 2) return centred(box.w * z, box.h * z);
    if ((fit == 1 || zoom > 1) && wholeScreen) return (x: box.x, y: box.y, w: box.w, h: box.h, crop: true);
    final aspect = forcedAspect ?? (videoW > 0 && videoH > 0 ? videoW / videoH : null);
    if (aspect == null || box.w <= 0 || box.h <= 0) return (x: box.x, y: box.y, w: box.w, h: box.h, crop: false);
    final wider = box.w / box.h > aspect;
    final w = wider ? box.h * aspect : box.w.toDouble();
    final h = wider ? box.h.toDouble() : box.w / aspect;
    return centred(w * z, h * z);
  }

  Future<void> _placePicture() async {
    final id = _id, rect = _rect;
    if (id == null || rect == null || audioOnly || rect.w <= 0 || rect.h <= 0) return;
    var p = pictureRect(box: rect, videoW: _videoW, videoH: _videoH, fit: _fit, forcedAspect: _forcedAspect, zoom: _zoom, wholeScreen: _coversScreen(rect));
    if (p.crop) {
      if (await _setMode(id, avplay.DisplayMode.croppedFull)) {
        await _quiet(() => _tv.setDisplayGeometry(id, p.x, p.y, p.w, p.h));
        return;
      }
      p = pictureRect(box: rect, videoW: _videoW, videoH: _videoH, forcedAspect: _forcedAspect);
    }
    await _setMode(id, avplay.DisplayMode.dstRoi);
    if (id != _id) return;
    await _quiet(() => _tv.setDisplayGeometry(id, p.x, p.y, p.w, p.h));
  }

  Future<bool> _setMode(int id, avplay.DisplayMode mode) async {
    if (_mode == mode) return true;
    if (_mode == null && mode == avplay.DisplayMode.dstRoi) {
      _mode = mode;
      return true;
    }
    final ok = await _quiet(() => _tv.setDisplayMode(id, mode)) ?? false;
    if (ok && id == _id) _mode = mode;
    return ok;
  }

  static bool _coversScreen(({int x, int y, int w, int h}) r) {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isEmpty) return false;
      final size = views.first.physicalSize;
      return r.x <= 1 && r.y <= 1 && r.w >= size.width - 2 && r.h >= size.height - 2;
    } catch (_) {
      return false;
    }
  }

  static Future<T?> _quiet<T>(Future<T?> Function() call) async {
    try {
      return await call();
    } catch (e) {
      appLogger.d('[Tizen] $e');
      return null;
    }
  }

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) async {
    if (disposed) return;
    if (!audioOnly) TvMemory.filmClosed();
    _sources++;
    _lifecycle?.detach();
    _lifecycle = null;
    _dropConversion();
    await _close();
    await super.dispose(preserveDisplayMode: preserveDisplayMode);
  }
}

class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.player);
  final PlayerTizen player;

  void attach() {
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
    }
  }

  void detach() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(player._appPaused());
    if (state == AppLifecycleState.resumed) unawaited(player._appResumed());
  }
}

class _TvLine {
  const _TvLine({required this.text, this.picture, required this.from, this.until});
  final String text;
  final SubPicture? picture;
  final int from;
  final int? until;
}

class _SubFile {
  const _SubFile({required this.id, required this.uri, required this.title, required this.language, required this.codec, required this.cues});
  final String id;
  final String uri;
  final String title;
  final String language;
  final String codec;
  final SubtitleCues cues;
}

class _Converted {
  _Converted({
    required this.converter,
    required this.film,
    required this.probe,
    required this.plan,
    required this.forUri,
    required this.readFrom,
    required this.name,
    required this.patience,
    this.pictureSubtitle,
    Map<int, _ConvLines>? lines,
  }) : lines = lines ?? {};

  final TvConverter converter;
  final ConvertedFilm film;
  final ProbedFilm probe;
  final FilmPlan plan;
  final String forUri;
  final String readFrom;
  final String name;
  final Duration patience;
  final int? pictureSubtitle;
  final Map<int, _ConvLines> lines;

  _ConvLines linesOf(int stream) => lines[stream] ??= _ConvLines(bitmap: probe.stream(stream)?.bitmap == true, codec: probe.stream(stream)?.codec ?? '');

  _Converted copyWith({required ConvertedFilm film, required FilmPlan plan, int? pictureSubtitle}) {
    for (final l in lines.values) {
      l.restart();
    }
    return _Converted(
      converter: converter,
      film: film,
      probe: probe,
      plan: plan,
      forUri: forUri,
      readFrom: readFrom,
      name: name,
      patience: patience,
      pictureSubtitle: pictureSubtitle,
      lines: lines,
    );
  }

  String get describe {
    final parts = [...plan.notes, ...plan.warnings];
    return parts.isEmpty ? "The film's own picture and sound, repackaged for the TV" : parts.join(' · ');
  }
}

class _ConvLines {
  _ConvLines({required this.bitmap, required this.codec});

  final bool bitmap;
  final String codec;
  final _text = <(int, String), (int, int)>{};
  SubtitleCues cues = SubtitleCues.empty;
  final pictures = <_ConvPicture>[];
  int? _anchor;

  void restart() => _anchor = null;

  int askFrom(int nowMs) {
    final a = _anchor;
    if (a == null || a < nowMs - 30000 || a > nowMs + 600000) return _anchor = nowMs > 3000 ? nowMs - 3000 : 0;
    return a;
  }

  bool take(Map<String, Object?> j, {required int now}) {
    final rows = j['lines'];
    if (rows is! List || rows.isEmpty) return false;
    var changed = false;
    var reached = _anchor ?? 0;
    for (final r in rows) {
      if (r is! Map) continue;
      final start = (((r['start'] as num?)?.toDouble() ?? -1) * 1000).round();
      final end = (((r['end'] as num?)?.toDouble() ?? -1) * 1000).round();
      if (start < 0 || end <= start) continue;
      if (start > reached) reached = start;
      if (bitmap) {
        final at = pictures.indexWhere((p) => p.start == start);
        if (at >= 0) {
          if (pictures[at].end != end) {
            pictures[at] = pictures[at].endingAt(end);
            changed = true;
          }
          continue;
        }
        final png = r['png'];
        if (png is! String || png.isEmpty) continue;
        try {
          pictures.add(_ConvPicture(
            start: start,
            end: end,
            bytes: base64Decode(png),
            width: (r['w'] as num?)?.toInt() ?? 0,
            height: (r['h'] as num?)?.toInt() ?? 0,
            frameH: (r['frame_h'] as num?)?.toInt() ?? 0,
          ));
          changed = true;
        } catch (_) {}
      } else {
        final text = FilmPlans.lineText(codec, r['text'] as String? ?? '');
        if (text.isEmpty) continue;
        final had = _text[(start, text)];
        if (had == null || had.$2 != end) {
          _text[(start, text)] = (start, end);
          changed = true;
        }
      }
    }
    _anchor = reached;
    if (!changed) return false;
    if (bitmap) {
      pictures.sort((a, b) => a.start.compareTo(b.start));
      pictures.removeWhere((p) => p.end < now - 60000);
      while (pictures.length > 60) {
        pictures.removeAt(0);
      }
    } else {
      cues = SubtitleCues([for (final e in _text.entries) SubtitleCue(e.value.$1 / 1000, e.value.$2 / 1000, e.key.$2)]);
    }
    return true;
  }

  SubPicture? pictureAt(int ms, int videoH) {
    _ConvPicture? on;
    for (final p in pictures) {
      if (p.start > ms) break;
      if (ms < p.end) on = p;
    }
    return on?.shown(videoH);
  }

  String textAt(int ms) => cues.textAt(ms / 1000);

  int? nextChangeAfter(int ms) {
    if (!bitmap) {
      final t = cues.nextChangeAfter(ms / 1000);
      return t == null ? null : (t * 1000).ceil();
    }
    int? next;
    for (final p in pictures) {
      for (final t in [p.start, p.end]) {
        if (t > ms && (next == null || t < next)) next = t;
      }
    }
    return next;
  }
}

class _ConvPicture {
  _ConvPicture({required this.start, required this.end, required this.bytes, required this.width, required this.height, required this.frameH});

  final int start, end;
  final Uint8List bytes;
  final int width, height;
  final int frameH;

  _ConvPicture endingAt(int newEnd) => _ConvPicture(start: start, end: newEnd, bytes: bytes, width: width, height: height, frameH: frameH)
    .._shown = _shown
    .._shownFor = _shownFor;

  SubPicture? _shown;
  int? _shownFor;

  SubPicture shown(int videoH) {
    if (_shown != null && _shownFor == videoH) return _shown!;
    final scale = videoH > 0 && frameH > 0 ? videoH / frameH : 1.0;
    _shownFor = videoH;
    return _shown = SubPicture(bytes, width: width * scale, height: height * scale);
  }
}
